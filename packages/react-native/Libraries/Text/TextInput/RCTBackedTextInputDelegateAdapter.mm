/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#import <React/RCTBackedTextInputDelegateAdapter.h>
// [macOS
#import "RCTBackedTextInputViewProtocol.h"
#import "RCTBackedTextInputDelegate.h"
#import <React/RCTTextUIKit.h>
// macOS]

#import <react/featureflags/ReactNativeFeatureFlags.h>

#import <optional>
#include <utility>

namespace {

#if !TARGET_OS_OSX // [macOS]
struct PendingTextInputEdit final {
  NSUInteger backingViewGeneration;
  NSUInteger nativeEditRevision;
  NSRange range;
  __strong NSString *baseText;
  __strong NSString *replacementText;

  BOOL apply(id<RCTBackedTextInputViewProtocol> backedTextInputView) const;
};

BOOL PendingTextInputEdit::apply(id<RCTBackedTextInputViewProtocol> backedTextInputView) const
{
  NSString *currentText = backedTextInputView.attributedText.string;
  if (![currentText isEqualToString:baseText]) {
    return NO;
  }

  if (range.location > currentText.length || range.length > currentText.length - range.location) {
    return NO;
  }

  NSUInteger rangeEnd = NSMaxRange(range);
  if (range.location > NSIntegerMax || rangeEnd > NSIntegerMax ||
      replacementText.length > NSIntegerMax - range.location) {
    return NO;
  }
  NSUInteger caretOffset = range.location + replacementText.length;

  NSMutableString *expectedText = [currentText mutableCopy];
  [expectedText replaceCharactersInRange:range withString:replacementText];

  UITextPosition *startPosition = [backedTextInputView positionFromPosition:backedTextInputView.beginningOfDocument
                                                                     offset:static_cast<NSInteger>(range.location)];
  UITextPosition *endPosition = [backedTextInputView positionFromPosition:backedTextInputView.beginningOfDocument
                                                                   offset:static_cast<NSInteger>(rangeEnd)];
  if (startPosition == nil || endPosition == nil) {
    return NO;
  }

  UITextRange *textRange = [backedTextInputView textRangeFromPosition:startPosition toPosition:endPosition];
  if (textRange == nil) {
    return NO;
  }
  [backedTextInputView replaceRange:textRange withText:replacementText];

  NSString *resultText = backedTextInputView.attributedText.string;
  if (![resultText isEqualToString:expectedText]) {
    return ![resultText isEqualToString:currentText];
  }

  UITextPosition *caretPosition = [backedTextInputView positionFromPosition:backedTextInputView.beginningOfDocument
                                                                     offset:static_cast<NSInteger>(caretOffset)];
  if (caretPosition != nil) {
    UITextRange *caretRange = [backedTextInputView textRangeFromPosition:caretPosition toPosition:caretPosition];
    if (caretRange != nil) {
      [backedTextInputView setSelectedTextRange:caretRange notifyDelegate:YES];
    }
  }
  return YES;
}

class PendingTextInputEditCoordinator final {
 public:
  void schedule(
      id<RCTBackedTextInputViewProtocol> backedTextInputView,
      NSRange range,
      NSString *replacementText,
      dispatch_block_t drainBlock)
  {
    _pendingEdit = PendingTextInputEdit{
        .backingViewGeneration = _backingViewGeneration,
        .nativeEditRevision = _nativeEditRevision,
        .range = range,
        .baseText = [backedTextInputView.attributedText.string copy],
        .replacementText = replacementText,
    };
    if (_drainScheduled) {
      return;
    }

    _drainScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), drainBlock);
  }

  BOOL drain(id<RCTBackedTextInputViewProtocol> backedTextInputView, BOOL isEditable)
  {
    _drainScheduled = NO;
    if (!_pendingEdit.has_value()) {
      return NO;
    }

    PendingTextInputEdit edit = std::move(*_pendingEdit);
    _pendingEdit.reset();
    if (backedTextInputView == nil || !isEditable || backedTextInputView.markedTextRange != nil ||
        edit.backingViewGeneration != _backingViewGeneration) {
      return NO;
    }
    if (edit.nativeEditRevision != _nativeEditRevision &&
        ![backedTextInputView.attributedText.string isEqualToString:edit.baseText]) {
      return NO;
    }

    _isApplying = YES;
    BOOL didApply = edit.apply(backedTextInputView);
    _isApplying = NO;
    return didApply;
  }

  void invalidate()
  {
    _pendingEdit.reset();
    _backingViewGeneration++;
    _nativeEditRevision++;
  }

  void nativeStateDidChange()
  {
    _nativeEditRevision++;
  }

  BOOL isApplying() const
  {
    return _isApplying;
  }

 private:
  std::optional<PendingTextInputEdit> _pendingEdit;
  NSUInteger _backingViewGeneration{1};
  NSUInteger _nativeEditRevision{0};
  BOOL _drainScheduled{NO};
  BOOL _isApplying{NO};
};
#else // [macOS
// Deferred edits need UITextInput. macOS applies transformed edits synchronously, so there is never a pending edit.
class PendingTextInputEditCoordinator final {
 public:
  void invalidate() {}
  void nativeStateDidChange() {}
  BOOL isApplying() const
  {
    return NO;
  }
};
#endif // macOS]

} // namespace

#pragma mark - RCTBackedTextFieldDelegateAdapter (for UITextField)

static void *TextFieldSelectionObservingContext = &TextFieldSelectionObservingContext;

#if !TARGET_OS_OSX // [macOS]
@interface RCTBackedTextFieldDelegateAdapter () <
    UITextFieldDelegate
#if !TARGET_OS_TV
    ,
    UITextDropDelegate
#endif
    >

- (void)schedulePendingTextInputEditWithRange:(NSRange)range replacementText:(NSString *)replacementText;
- (void)drainPendingTextInputEdit;
#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST && __IPHONE_OS_VERSION_MAX_ALLOWED >= 180400
@property (nonatomic, assign) BOOL handlesInputSuggestions;
#endif

@end
#else // [macOS
@interface RCTBackedTextFieldDelegateAdapter () <RCTUITextFieldDelegate>
@end
#endif // macOS]

@implementation RCTBackedTextFieldDelegateAdapter {
  __weak UITextField<RCTBackedTextInputViewProtocol> *_backedTextInputView;
  PendingTextInputEditCoordinator _pendingEditCoordinator;
  BOOL _textDidChangeIsComing;
#if !TARGET_OS_OSX // [macOS]
  UITextRange *_previousSelectedTextRange;
#else // [macOS
  NSRange _previousSelectedTextRange;
#endif // macOS]
}

- (instancetype)initWithTextField:(UITextField<RCTBackedTextInputViewProtocol> *)backedTextInputView
{
  if (self = [super init]) {
    _backedTextInputView = backedTextInputView;
    backedTextInputView.delegate = self;
#if !TARGET_OS_OSX && !TARGET_OS_TV // [macOS]
    backedTextInputView.textDropDelegate = self;
#endif // [macOS]

#if !TARGET_OS_OSX // [macOS]
    [_backedTextInputView addTarget:self
                             action:@selector(textFieldDidChange)
                   forControlEvents:UIControlEventEditingChanged];
    [_backedTextInputView addTarget:self
                             action:@selector(textFieldDidEndEditingOnExit)
                   forControlEvents:UIControlEventEditingDidEndOnExit];
#endif // [macOS]
  }

  return self;
}

- (void)dealloc
{
#if !TARGET_OS_OSX // [macOS]
  [_backedTextInputView removeTarget:self action:nil forControlEvents:UIControlEventEditingChanged];
  [_backedTextInputView removeTarget:self action:nil forControlEvents:UIControlEventEditingDidEndOnExit];
#endif // [macOS]
}

#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST && __IPHONE_OS_VERSION_MAX_ALLOWED >= 180400
- (BOOL)respondsToSelector:(SEL)selector
{
  if (selector == @selector(textField:insertInputSuggestion:)) {
    return _handlesInputSuggestions;
  }
  return [super respondsToSelector:selector];
}

- (void)textField:(__unused UITextField *)textField
    insertInputSuggestion:(UIInputSuggestion *)suggestion API_AVAILABLE(ios(18.4))
{
  id<RCTBackedTextInputDelegate> textInputDelegate = _backedTextInputView.textInputDelegate;
  if ([textInputDelegate respondsToSelector:@selector(textInputDidInsertInputSuggestion:)]) {
    [textInputDelegate textInputDidInsertInputSuggestion:suggestion];
  }
}
#endif

#pragma mark - UITextFieldDelegate

- (BOOL)textFieldShouldBeginEditing:(__unused UITextField *)textField
{
  return [_backedTextInputView.textInputDelegate textInputShouldBeginEditing];
}

- (void)textFieldDidBeginEditing:(__unused UITextField *)textField
{
  [_backedTextInputView.textInputDelegate textInputDidBeginEditing];
}

- (BOOL)textFieldShouldEndEditing:(__unused UITextField *)textField
{
  return [_backedTextInputView.textInputDelegate textInputShouldEndEditing];
}

- (void)textFieldDidEndEditing:(__unused UITextField *)textField
{
  [self invalidatePendingTextInputEdit];
  if (_textDidChangeIsComing) {
    // iOS does't call `textViewDidChange:` delegate method if the change was happened because of autocorrection
    // which was triggered by losing focus. So, we call it manually.
    _textDidChangeIsComing = NO;
    [_backedTextInputView.textInputDelegate textInputDidChange];
  }

  [_backedTextInputView.textInputDelegate textInputDidEndEditing];
}

- (BOOL)textField:(__unused UITextField *)textField
    shouldChangeCharactersInRange:(NSRange)range
                replacementString:(NSString *)string
{
  if (_pendingEditCoordinator.isApplying()) {
    return YES;
  }

  NSString *newText = [_backedTextInputView.textInputDelegate textInputShouldChangeText:string inRange:range];

  if (newText == nil) {
    return NO;
  }

  if ([newText isEqualToString:string]) {
    _textDidChangeIsComing = YES;
    return YES;
  }

  // Clamp the range to the current text length to avoid NSRangeException.
  NSUInteger textLength = _backedTextInputView.attributedText.length;
  if (range.location > textLength) {
    return NO;
  }
  if (range.length > textLength - range.location) {
    range.length = textLength - range.location;
  }

#if !TARGET_OS_OSX // [macOS]
  if (facebook::react::ReactNativeFeatureFlags::deferTextInputTruncationIOS()) {
    [self schedulePendingTextInputEditWithRange:range replacementText:newText];
    return NO;
  }
#endif // [macOS]

  // TODO: Remove this synchronous fallback once deferred TextInput truncation is fully rolled out.
  NSMutableAttributedString *attributedString = [_backedTextInputView.attributedText mutableCopy];
  [attributedString replaceCharactersInRange:range withString:newText];
  [_backedTextInputView setAttributedText:[attributedString copy]];

#if !TARGET_OS_OSX // [macOS]
  // Setting selection to the end of the replaced text.
  UITextPosition *position = [_backedTextInputView positionFromPosition:_backedTextInputView.beginningOfDocument
                                                                 offset:(range.location + newText.length)];
  [_backedTextInputView setSelectedTextRange:[_backedTextInputView textRangeFromPosition:position toPosition:position]
                              notifyDelegate:YES];

#endif // [macOS]
  [self textFieldDidChange];

  return NO;
}

#if !TARGET_OS_OSX // [macOS]
- (void)schedulePendingTextInputEditWithRange:(NSRange)range replacementText:(NSString *)replacementText
{
  __weak __typeof(self) weakSelf = self;
  _pendingEditCoordinator.schedule(_backedTextInputView, range, replacementText, ^{
    [weakSelf drainPendingTextInputEdit];
  });
}

- (void)drainPendingTextInputEdit
{
  UITextField<RCTBackedTextInputViewProtocol> *backedTextInputView = _backedTextInputView;
  if (_pendingEditCoordinator.drain(backedTextInputView, backedTextInputView.enabled)) {
    [self textFieldDidChange];
  }
}
#endif // [macOS]

- (BOOL)textFieldShouldReturn:(__unused UITextField *)textField
{
  // Ignore the value of whether we submitted; just make sure the submit event is called if necessary.
  [_backedTextInputView.textInputDelegate textInputShouldSubmitOnReturn];
  return [_backedTextInputView.textInputDelegate textInputShouldReturn];
}

#pragma mark - UIControlEventEditing* Family Events

- (void)textFieldDidChange
{
  if (_pendingEditCoordinator.isApplying()) {
    return;
  }

  _pendingEditCoordinator.nativeStateDidChange();
  _textDidChangeIsComing = NO;
  [_backedTextInputView.textInputDelegate textInputDidChange];

  // `selectedTextRangeWasSet` isn't triggered during typing.
  [self textFieldProbablyDidChangeSelection];
}

- (void)textFieldDidEndEditingOnExit
{
  [_backedTextInputView.textInputDelegate textInputDidReturn];
}

#pragma mark - UIKeyboardInput (private UIKit protocol)

// This method allows us to detect a [Backspace] `keyPress`
// even when there is no more text in the `UITextField`.
- (BOOL)keyboardInputShouldDelete:(__unused UITextField *)textField
{
  [_backedTextInputView.textInputDelegate textInputShouldChangeText:@"" inRange:NSMakeRange(0, 0)];
  return YES;
}

#pragma mark - Public Interface

- (void)invalidatePendingTextInputEdit
{
  _pendingEditCoordinator.invalidate();
}

#if !TARGET_OS_OSX // [macOS]
- (void)skipNextTextInputDidChangeSelectionEventWithTextRange:(UITextRange *)textRange
#else // [macOS
- (void)skipNextTextInputDidChangeSelectionEventWithTextRange:(NSRange)textRange
#endif // macOS]
{
  _previousSelectedTextRange = textRange;
}

- (void)selectedTextRangeWasSet
{
  [self textFieldProbablyDidChangeSelection];
}

#pragma mark - Generalization

- (void)textFieldProbablyDidChangeSelection
{
  if (_pendingEditCoordinator.isApplying() ||
      RCTTextSelectionEqual([_backedTextInputView selectedTextRange], _previousSelectedTextRange)) { // [macOS]
    return;
  }

  _pendingEditCoordinator.nativeStateDidChange();
  _previousSelectedTextRange = [_backedTextInputView selectedTextRange]; // [macOS] setter not defined for mac
  [_backedTextInputView.textInputDelegate textInputDidChangeSelection];
}

#if !TARGET_OS_OSX && !TARGET_OS_TV // [macOS]
#pragma mark - UITextDropDelegate

- (UITextDropEditability)textDroppableView:(UIView<UITextDroppable> *)textDroppableView
                 willBecomeEditableForDrop:(id<UITextDropRequest>)drop
{
  if (!_backedTextInputView.enabled) {
    return UITextDropEditabilityNo;
  }
  if ([self _shouldAcceptDrop:drop]) {
    return UITextDropEditabilityYes;
  } else {
    return UITextDropEditabilityNo;
  }
}

- (UITextDropProposal *)textDroppableView:(UIView<UITextDroppable> *)textDroppableView
                          proposalForDrop:(id<UITextDropRequest>)drop
{
  if ([self _shouldAcceptDrop:drop]) {
    return drop.suggestedProposal;
  } else {
    return [[UITextDropProposal alloc] initWithDropOperation:UIDropOperationCancel];
  }
}

- (bool)_shouldAcceptDrop:(id<UITextDropRequest>)drop
{
  if (_backedTextInputView.acceptDragAndDropTypes) {
    // If we have accepted types, we should only accept drops that match one of them
    return [drop.dropSession hasItemsConformingToTypeIdentifiers:_backedTextInputView.acceptDragAndDropTypes];
  } else {
    // If we don't have any accepted types, we should accept any drop
    return true;
  }
}
#endif // [macOS]

#if TARGET_OS_OSX // [macOS

#pragma mark - NSTextFieldDelegate

- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)fieldEditor
{
  return [self textFieldShouldEndEditing:_backedTextInputView];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)fieldEditor doCommandBySelector:(SEL)commandSelector
{
  id<RCTBackedTextInputDelegate> textInputDelegate = [_backedTextInputView textInputDelegate];
  BOOL commandHandled = NO;
  // enter/return
  if (commandSelector == @selector(insertNewline:) || commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
    [self textFieldDidEndEditingOnExit];
    if ([textInputDelegate textInputShouldSubmitOnReturn]) {
      [[_backedTextInputView window] makeFirstResponder:nil];
    }
    commandHandled = YES;
    //backspace
  } else if (commandSelector == @selector(deleteBackward:)) {
    if (textInputDelegate != nil && ![textInputDelegate textInputShouldHandleDeleteBackward:_backedTextInputView]) {
      commandHandled = YES;
    } else {
      [self keyboardInputShouldDelete:_backedTextInputView];
    }
    //deleteForward
  } else if (commandSelector == @selector(deleteForward:)) {
    id<RCTBackedTextInputDelegate> textInputDelegate = [_backedTextInputView textInputDelegate];
    if (textInputDelegate != nil && ![textInputDelegate textInputShouldHandleDeleteForward:_backedTextInputView]) {
      commandHandled = YES;
    } else {
      [self keyboardInputShouldDelete:_backedTextInputView];
    }
    //paste
  } else if (commandSelector == @selector(paste:)) {
    id<RCTBackedTextInputDelegate> textInputDelegate = [_backedTextInputView textInputDelegate];
    if (textInputDelegate != nil && ![textInputDelegate textInputShouldHandlePaste:_backedTextInputView]) {
      commandHandled = YES;
    } else {
      _backedTextInputView.textWasPasted = YES;
    }
    //escape
  } else if (commandSelector == @selector(cancelOperation:)) {
    [textInputDelegate textInputDidCancel];
    if (![textInputDelegate hasKeyDownEventOrKeyUpEvent:@"Escape"]) {
      [[_backedTextInputView window] makeFirstResponder:nil];
    }
    commandHandled = YES;
}

  return commandHandled;
}

- (void)textFieldBeginEditing:(NSTextField *)textField
{
  [self textFieldDidBeginEditing:_backedTextInputView];
}

- (void)textFieldDidChange:(NSTextField *)textField
{
  [self textFieldDidChange];
}

- (void)textFieldEndEditing:(NSTextField *)textField
{
  [self textFieldDidEndEditing:_backedTextInputView];
}

- (void)textFieldDidChangeSelection:(NSTextField *)textField
{
  [self selectedTextRangeWasSet];
}
#endif // macOS]


@end

#pragma mark - RCTBackedTextViewDelegateAdapter (for UITextView)

#if !TARGET_OS_OSX // [macOS]
@interface RCTBackedTextViewDelegateAdapter () <
    UITextViewDelegate
#if !TARGET_OS_TV
    ,
    UITextDropDelegate
#endif
    >

- (void)schedulePendingTextInputEditWithRange:(NSRange)range replacementText:(NSString *)replacementText;
- (void)drainPendingTextInputEdit;
#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST && __IPHONE_OS_VERSION_MAX_ALLOWED >= 180400
@property (nonatomic, assign) BOOL handlesInputSuggestions;
#endif

@end
#else // [macOS
@interface RCTBackedTextViewDelegateAdapter () <UITextViewDelegate>
@end
#endif // macOS]

@implementation RCTBackedTextViewDelegateAdapter {
#if !TARGET_OS_OSX // [macOS]
  __weak UITextView<RCTBackedTextInputViewProtocol> *_backedTextInputView;
#else // [macOS
  __unsafe_unretained UITextView<RCTBackedTextInputViewProtocol> *_backedTextInputView;
#endif // macOS]
  PendingTextInputEditCoordinator _pendingEditCoordinator;
  NSAttributedString *_lastStringStateWasUpdatedWith;
  BOOL _ignoreNextTextInputCall;
  BOOL _textDidChangeIsComing;
#if !TARGET_OS_OSX // [macOS]
  UITextRange *_previousSelectedTextRange;
#else // [macOS
  NSRange _previousSelectedTextRange;
  NSUndoManager *_undoManager;
#endif // macOS]
}

- (instancetype)initWithTextView:(UITextView<RCTBackedTextInputViewProtocol> *)backedTextInputView
{
  if (self = [super init]) {
    _backedTextInputView = backedTextInputView;
    backedTextInputView.delegate = self;
#if !TARGET_OS_OSX && !TARGET_OS_TV // [macOS]
    backedTextInputView.textDropDelegate = self;
#endif // [macOS]
  }

  return self;
}

#if TARGET_OS_IOS && !TARGET_OS_MACCATALYST && __IPHONE_OS_VERSION_MAX_ALLOWED >= 180400
- (BOOL)respondsToSelector:(SEL)selector
{
  if (selector == @selector(textView:insertInputSuggestion:)) {
    return _handlesInputSuggestions;
  }
  return [super respondsToSelector:selector];
}

- (void)textView:(__unused UITextView *)textView
    insertInputSuggestion:(UIInputSuggestion *)suggestion API_AVAILABLE(ios(18.4))
{
  id<RCTBackedTextInputDelegate> textInputDelegate = _backedTextInputView.textInputDelegate;
  if ([textInputDelegate respondsToSelector:@selector(textInputDidInsertInputSuggestion:)]) {
    [textInputDelegate textInputDidInsertInputSuggestion:suggestion];
  }
}
#endif

#pragma mark - UITextViewDelegate

- (BOOL)textViewShouldBeginEditing:(__unused UITextView *)textView
{
  return [_backedTextInputView.textInputDelegate textInputShouldBeginEditing];
}

- (void)textViewDidBeginEditing:(__unused UITextView *)textView
{
  [_backedTextInputView.textInputDelegate textInputDidBeginEditing];
}

- (BOOL)textViewShouldEndEditing:(__unused UITextView *)textView
{
  return [_backedTextInputView.textInputDelegate textInputShouldEndEditing];
}

- (void)textViewDidEndEditing:(__unused UITextView *)textView
{
  [self invalidatePendingTextInputEdit];
  if (_textDidChangeIsComing) {
    // iOS does't call `textViewDidChange:` delegate method if the change was happened because of autocorrection
    // which was triggered by losing focus. So, we call it manually.
    _textDidChangeIsComing = NO;
    [_backedTextInputView.textInputDelegate textInputDidChange];
  }

  [_backedTextInputView.textInputDelegate textInputDidEndEditing];
}

- (BOOL)textView:(__unused UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text
{
  if (_pendingEditCoordinator.isApplying()) {
    return YES;
  }

#if !TARGET_OS_OSX // [macOS]
  // Custom implementation of `textInputShouldReturn` and `textInputDidReturn` pair for `UITextView`.
  if (!_backedTextInputView.textWasPasted && [text isEqualToString:@"\n"]) {
    const BOOL shouldSubmit = [_backedTextInputView.textInputDelegate textInputShouldSubmitOnReturn];
    const BOOL shouldReturn = [_backedTextInputView.textInputDelegate textInputShouldReturn];
    if (shouldReturn) {
      [_backedTextInputView.textInputDelegate textInputDidReturn];
      [_backedTextInputView endEditing:NO];
      return NO;
    } else if (shouldSubmit) {
      return NO;
    }
  }
#endif // [macOS]

  NSString *newText = [_backedTextInputView.textInputDelegate textInputShouldChangeText:text inRange:range];

  if (newText == nil) {
    return NO;
  }

  // Clamp the range to the current text length to avoid NSRangeException.
  NSUInteger textLength = _backedTextInputView.attributedText.length;
  if (range.location > textLength) {
    return NO;
  }
  if (range.length > textLength - range.location) {
    range.length = textLength - range.location;
  } else if ([newText isEqualToString:text]) {
    _textDidChangeIsComing = YES;
    return YES;
  }

#if !TARGET_OS_OSX // [macOS]
  if (facebook::react::ReactNativeFeatureFlags::deferTextInputTruncationIOS()) {
    [self schedulePendingTextInputEditWithRange:range replacementText:newText];
    return NO;
  }
#endif // [macOS]

  // TODO: Remove this synchronous fallback once deferred TextInput truncation is fully rolled out.
  NSMutableAttributedString *attributedString = [_backedTextInputView.attributedText mutableCopy];
  [attributedString replaceCharactersInRange:range withString:newText];
  [_backedTextInputView setAttributedText:[attributedString copy]];

#if !TARGET_OS_OSX // [macOS]
  // Setting selection to the end of the replaced text.
  UITextPosition *position = [_backedTextInputView positionFromPosition:_backedTextInputView.beginningOfDocument
                                                                 offset:(range.location + newText.length)];
  [_backedTextInputView setSelectedTextRange:[_backedTextInputView textRangeFromPosition:position toPosition:position]
                              notifyDelegate:YES];
#endif // [macOS]

  [self textViewDidChange:_backedTextInputView];

  return NO;
}

#if !TARGET_OS_OSX // [macOS]
- (void)schedulePendingTextInputEditWithRange:(NSRange)range replacementText:(NSString *)replacementText
{
  __weak __typeof(self) weakSelf = self;
  _pendingEditCoordinator.schedule(_backedTextInputView, range, replacementText, ^{
    [weakSelf drainPendingTextInputEdit];
  });
}

- (void)drainPendingTextInputEdit
{
  UITextView<RCTBackedTextInputViewProtocol> *backedTextInputView = _backedTextInputView;
  BOOL isEditable = NO;
#if !TARGET_OS_TV
  isEditable = backedTextInputView.editable;
#endif
  if (_pendingEditCoordinator.drain(backedTextInputView, isEditable)) {
    [self textViewDidChange:backedTextInputView];
    _lastStringStateWasUpdatedWith = backedTextInputView.attributedText;
    [self textViewProbablyDidChangeSelection];
  }
}
#endif // [macOS]

- (void)textViewDidChange:(__unused UITextView *)textView
{
  if (_pendingEditCoordinator.isApplying()) {
    return;
  }

  _pendingEditCoordinator.nativeStateDidChange();
  if (_ignoreNextTextInputCall && [_lastStringStateWasUpdatedWith isEqual:_backedTextInputView.attributedText]) {
    _ignoreNextTextInputCall = NO;
    return;
  }
  _textDidChangeIsComing = NO;
  [_backedTextInputView.textInputDelegate textInputDidChange];
}

#if !TARGET_OS_OSX // [macOS]

- (void)textViewDidChangeSelection:(__unused UITextView *)textView
{
  if (_pendingEditCoordinator.isApplying()) {
    return;
  }

  if (_lastStringStateWasUpdatedWith && ![_lastStringStateWasUpdatedWith isEqual:_backedTextInputView.attributedText]) {
    [self textViewDidChange:_backedTextInputView];

    if (![_backedTextInputView isGhostTextChanging]) { // [macOS]
      _ignoreNextTextInputCall = YES;
    } // [macOS]
  }
  _lastStringStateWasUpdatedWith = _backedTextInputView.attributedText;
  [self textViewProbablyDidChangeSelection];
}

#endif // [macOS]

#pragma mark - UIScrollViewDelegate

- (void)scrollViewDidScroll:(RCTUIScrollView *)scrollView // [macOS]
{
  if ([_backedTextInputView.textInputDelegate respondsToSelector:@selector(scrollViewDidScroll:)]) {
    [_backedTextInputView.textInputDelegate scrollViewDidScroll:scrollView];
  }
}

#if TARGET_OS_OSX // [macOS

#pragma mark - NSTextViewDelegate

- (BOOL)textView:(NSTextView *)textView shouldChangeTextInRange:(NSRange)affectedCharRange replacementString:(nullable NSString *)replacementString
{
  return [self textView:textView shouldChangeTextInRange:affectedCharRange replacementText:replacementString];
}

- (void)textViewDidChangeSelection:(NSNotification *)notification
{
  [self textViewProbablyDidChangeSelection];
}

- (void)textDidBeginEditing:(NSNotification *)notification
{
  [self textViewDidBeginEditing:_backedTextInputView];
}

- (void)textDidChange:(NSNotification *)notification
{
  [self textViewDidChange:_backedTextInputView];
}

- (void)textDidEndEditing:(NSNotification *)notification
{
  [self textViewDidEndEditing:_backedTextInputView];
}

- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector
{
  BOOL commandHandled = NO;
  id<RCTBackedTextInputDelegate> textInputDelegate = [_backedTextInputView textInputDelegate];
  // enter/return
  if ((commandSelector == @selector(insertNewline:) || commandSelector == @selector(insertNewlineIgnoringFieldEditor:))) {
    if ([textInputDelegate textInputShouldSubmitOnReturn]) {
      [_backedTextInputView.window makeFirstResponder:nil];
      commandHandled = YES;
    }
    //backspace
  } else if (commandSelector == @selector(deleteBackward:)) {
    commandHandled = textInputDelegate != nil && ![textInputDelegate textInputShouldHandleDeleteBackward:_backedTextInputView];
    //deleteForward
  } else if (commandSelector == @selector(deleteForward:)) {
    commandHandled = textInputDelegate != nil && ![textInputDelegate textInputShouldHandleDeleteForward:_backedTextInputView];
    //escape
  } else if (commandSelector == @selector(cancelOperation:)) {
    [textInputDelegate textInputDidCancel];
    if (![textInputDelegate hasKeyDownEventOrKeyUpEvent:@"Escape"]) {
      [[_backedTextInputView window] makeFirstResponder:nil];
    }
    commandHandled = YES;
    
  }

  return commandHandled;
}

- (NSUndoManager *)undoManagerForTextView:(NSTextView *)textView {
  if (!_undoManager) {
    _undoManager = [NSUndoManager new];
  }
  return _undoManager;
}

#endif // macOS]

#pragma mark - Public Interface

- (void)invalidatePendingTextInputEdit
{
  _pendingEditCoordinator.invalidate();
}

#if !TARGET_OS_OSX // [macOS]
- (void)skipNextTextInputDidChangeSelectionEventWithTextRange:(UITextRange *)textRange
#else // [macOS
- (void)skipNextTextInputDidChangeSelectionEventWithTextRange:(NSRange)textRange
#endif // macOS]
{
  _previousSelectedTextRange = textRange;
}

#pragma mark - Generalization

- (void)textViewProbablyDidChangeSelection
{
  if (_pendingEditCoordinator.isApplying() ||
      RCTTextSelectionEqual([_backedTextInputView selectedTextRange], _previousSelectedTextRange)) { // [macOS]
    return;
  }

  _pendingEditCoordinator.nativeStateDidChange();
  _previousSelectedTextRange = [_backedTextInputView selectedTextRange]; // [macOS]
  [_backedTextInputView.textInputDelegate textInputDidChangeSelection];
}

#if !TARGET_OS_OSX && !TARGET_OS_TV // [macOS]
#pragma mark - UITextDropDelegate

- (UITextDropEditability)textDroppableView:(UIView<UITextDroppable> *)textDroppableView
                 willBecomeEditableForDrop:(id<UITextDropRequest>)drop
{
  if (!_backedTextInputView.isEditable) {
    return UITextDropEditabilityNo;
  }
  if ([self _shouldAcceptDrop:drop]) {
    return UITextDropEditabilityYes;
  } else {
    return UITextDropEditabilityNo;
  }
}

- (UITextDropProposal *)textDroppableView:(UIView<UITextDroppable> *)textDroppableView
                          proposalForDrop:(id<UITextDropRequest>)drop
{
  if ([self _shouldAcceptDrop:drop]) {
    return drop.suggestedProposal;
  } else {
    return [[UITextDropProposal alloc] initWithDropOperation:UIDropOperationCancel];
  }
}

- (bool)_shouldAcceptDrop:(id<UITextDropRequest>)drop
{
  if (_backedTextInputView.acceptDragAndDropTypes) {
    // If we have accepted types, we should only accept drops that match one of them
    return [drop.dropSession hasItemsConformingToTypeIdentifiers:(_backedTextInputView.acceptDragAndDropTypes)];
  } else {
    // If we don't have any accepted types, we should accept any drop
    return true;
  }
}
#endif // [macOS]


@end

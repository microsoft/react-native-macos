/*
 * Copyright (c) Facebook, Inc. and its affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

// [macOS]

#if TARGET_OS_OSX

#import <React/RCTUISecureTextField.h>
#import <React/RCTUIKit.h>

#pragma mark - RCTUISecureTextFieldCell

@interface RCTUISecureTextFieldCell : NSSecureTextFieldCell

@property (nonatomic, assign) UIEdgeInsets textContainerInset;
@property (nonatomic, getter=isAutomaticTextReplacementEnabled) BOOL automaticTextReplacementEnabled;
@property (nonatomic, getter=isAutomaticSpellingCorrectionEnabled) BOOL automaticSpellingCorrectionEnabled;
@property (nonatomic, getter=isContinuousSpellCheckingEnabled) BOOL continuousSpellCheckingEnabled;
@property (nonatomic, getter=isGrammarCheckingEnabled) BOOL grammarCheckingEnabled;
@property (nonatomic, strong, nullable) RCTPlatformColor *selectionColor;
@property (nonatomic, strong, nullable) RCTPlatformColor *insertionPointColor;

@end

// Defined in RCTUITextField.mm.
extern CGFloat RCTTextFieldCellHorizontalPadding(void);

@implementation RCTUISecureTextFieldCell

- (NSRect)titleRectForBounds:(NSRect)rect
{
  NSRect titleRect = UIEdgeInsetsInsetRect([super titleRectForBounds:rect], self.textContainerInset);
  // Center the intrinsic text height within the padded control bounds. Padding that leaves less
  // than a line would clip it, so the line then moves only as far as it must to stay in the field.
  CGFloat contentHeight = self.cellSize.height;
  if (contentHeight <= rect.size.height) {
    CGFloat centeredY = NSMinY(titleRect) + (NSHeight(titleRect) - contentHeight) / 2;
    titleRect.origin.y = MIN(MAX(centeredY, NSMinY(rect)), NSMaxY(rect) - contentHeight);
    titleRect.size.height = contentHeight;
  }
  return NSInsetRect(titleRect, -RCTTextFieldCellHorizontalPadding(), 0);
}

- (void)editWithFrame:(NSRect)rect inView:(NSView *)controlView editor:(NSText *)textObj delegate:(id)delegate event:(NSEvent *)event
{
  [super editWithFrame:[self titleRectForBounds:rect] inView:controlView editor:textObj delegate:delegate event:event];
}

- (void)selectWithFrame:(NSRect)rect inView:(NSView *)controlView editor:(NSText *)textObj delegate:(id)delegate start:(NSInteger)selStart length:(NSInteger)selLength
{
  [super selectWithFrame:[self titleRectForBounds:rect] inView:controlView editor:textObj delegate:delegate start:selStart length:selLength];
}

- (void)drawInteriorWithFrame:(NSRect)cellFrame inView:(NSView *)controlView
{
  if (self.drawsBackground && self.backgroundColor && self.backgroundColor.alphaComponent > 0) {
    [self.backgroundColor set];
    NSRectFill(cellFrame);
  }

  [super drawInteriorWithFrame:[self titleRectForBounds:cellFrame] inView:controlView];
}

- (NSText *)setUpFieldEditorAttributes:(NSText *)textObj
{
  NSTextView *fieldEditor = (NSTextView *)[super setUpFieldEditorAttributes:textObj];
  fieldEditor.automaticSpellingCorrectionEnabled = self.isAutomaticSpellingCorrectionEnabled;
  fieldEditor.automaticTextReplacementEnabled = self.isAutomaticTextReplacementEnabled;
  fieldEditor.continuousSpellCheckingEnabled = self.isContinuousSpellCheckingEnabled;
  fieldEditor.grammarCheckingEnabled = self.isGrammarCheckingEnabled;
  NSMutableDictionary *selectTextAttributes = fieldEditor.selectedTextAttributes.mutableCopy;
  selectTextAttributes[NSBackgroundColorAttributeName] = self.selectionColor ?: [NSColor selectedControlColor];
  fieldEditor.selectedTextAttributes = selectTextAttributes;
  fieldEditor.insertionPointColor = self.insertionPointColor ?: [NSColor textColor];
  return fieldEditor;
}

@end

#pragma mark - RCTUISecureTextField

@implementation RCTUISecureTextField

+ (Class)cellClass
{
  return RCTUISecureTextFieldCell.class;
}

// NSSecureTextView throws on focus unless its delegate answers as an NSSecureTextField.
- (BOOL)isKindOfClass:(Class)aClass
{
  return aClass == [NSSecureTextField class] || [super isKindOfClass:aClass];
}

// Required by NSSecureTextView when drawing a delegate that answers as NSSecureTextField.
- (BOOL)_shouldShowIndicators
{
  return NO;
}

@end

#endif // TARGET_OS_OSX

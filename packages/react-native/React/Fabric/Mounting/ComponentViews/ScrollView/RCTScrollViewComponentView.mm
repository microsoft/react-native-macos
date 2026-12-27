/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#import "RCTScrollViewComponentView.h"

#import <React/RCTAssert.h>
#import <React/RCTConstants.h>
#import <React/RCTScrollEvent.h>

#import <react/featureflags/ReactNativeFeatureFlags.h>
#import <react/renderer/components/scrollview/RCTComponentViewHelpers.h>
#import <react/renderer/components/scrollview/ScrollViewComponentDescriptor.h>
#import <react/renderer/components/scrollview/ScrollViewEventEmitter.h>
#import <react/renderer/components/scrollview/ScrollViewProps.h>
#import <react/renderer/components/scrollview/ScrollViewState.h>
#import <react/renderer/components/scrollview/conversions.h>

#import "RCTConversions.h"
#import "RCTCustomPullToRefreshViewProtocol.h"
#import "RCTEnhancedScrollView.h"
#import "RCTFabricComponentsPlugins.h"
#import "RCTVirtualViewContainerState.h"

using namespace facebook::react;

static NSString *kOnScrollEvent = @"onScroll";

static NSString *kOnScrollEndEvent = @"onScrollEnded";

static const CGFloat kClippingLeeway = 44.0;

#if TARGET_OS_IOS // [macOS] [visionOS]
static UIScrollViewKeyboardDismissMode RCTUIKeyboardDismissModeFromProps(const ScrollViewProps &props)
{
  switch (props.keyboardDismissMode) {
    case ScrollViewKeyboardDismissMode::None:
      return UIScrollViewKeyboardDismissModeNone;
    case ScrollViewKeyboardDismissMode::OnDrag:
      return UIScrollViewKeyboardDismissModeOnDrag;
    case ScrollViewKeyboardDismissMode::Interactive:
      return UIScrollViewKeyboardDismissModeInteractive;
  }
}
#endif // [macOS] [visionOS]

#if !TARGET_OS_OSX // [macOS]
static UIScrollViewIndicatorStyle RCTUIScrollViewIndicatorStyleFromProps(const ScrollViewProps &props)
{
  switch (props.indicatorStyle) {
    case ScrollViewIndicatorStyle::Default:
      return UIScrollViewIndicatorStyleDefault;
    case ScrollViewIndicatorStyle::Black:
      return UIScrollViewIndicatorStyleBlack;
    case ScrollViewIndicatorStyle::White:
      return UIScrollViewIndicatorStyleWhite;
  }
}
#endif // [macOS]

// Once Fabric implements proper NativeAnimationDriver, this should be removed.
// This is just a workaround to allow animations based on onScroll event.
// This is only used to animate sticky headers in ScrollViews, and only the contentOffset and tag is used.
// TODO: T116850910 [Fabric][iOS] Make Fabric not use legacy RCTEventDispatcher for native-driven AnimatedEvents
static void
RCTSendScrollEventForNativeAnimations_DEPRECATED(RCTUIScrollView *scrollView, NSInteger tag, NSString *eventName) // [macOS]
{
  if (ReactNativeFeatureFlags::cxxNativeAnimatedEnabled()) {
    return;
  }
  static uint16_t coalescingKey = 0;
  RCTScrollEvent *scrollEvent = [[RCTScrollEvent alloc] initWithEventName:eventName
                                                                 reactTag:[NSNumber numberWithInt:tag]
                                                  scrollViewContentOffset:scrollView.contentOffset
                                                   scrollViewContentInset:scrollView.contentInset
                                                    scrollViewContentSize:scrollView.contentSize
                                                          scrollViewFrame:scrollView.frame
                                                      scrollViewZoomScale:scrollView.zoomScale
                                                                 userData:nil
                                                            coalescingKey:coalescingKey];
  NSDictionary *userInfo = [NSDictionary dictionaryWithObjectsAndKeys:scrollEvent, @"event", nil];
  [[NSNotificationCenter defaultCenter] postNotificationName:RCTNotifyEventDispatcherObserversOfEvent_DEPRECATED
                                                      object:nil
                                                    userInfo:userInfo];
}

#if TARGET_OS_OSX // [macOS
// AppKit works out where a view's layer goes, flipped or not, when the view's frame is set.
static void RCTRelayoutLayer(RCTPlatformView *view)
{
  NSPoint origin = view.frame.origin;
  [view setFrameOrigin:NSMakePoint(origin.x + 1, origin.y)];
  [view setFrameOrigin:origin];
}

// The document view, which counts from the bottom while vertically inverted and mirrors its
// content horizontally while horizontally inverted.
@interface RCTScrollViewContainerView : RCTUIView
@property (nonatomic, assign) BOOL inverted;
@property (nonatomic, assign) BOOL invertsSubviewsHorizontally;
@end

@implementation RCTScrollViewContainerView

- (BOOL)isFlipped
{
  return !_inverted;
}

- (void)setInverted:(BOOL)inverted
{
  _inverted = inverted;
  RCTRelayoutLayer(self);
  for (RCTPlatformView *subview in self.subviews) {
    RCTRelayoutLayer(subview);
  }
}

- (void)setInvertsSubviewsHorizontally:(BOOL)invertsSubviewsHorizontally
{
  if (_invertsSubviewsHorizontally == invertsSubviewsHorizontally) {
    return;
  }
  _invertsSubviewsHorizontally = invertsSubviewsHorizontally;
  for (RCTPlatformView *subview in self.subviews) {
    if ([subview isKindOfClass:[RCTViewComponentView class]]) {
      [(RCTViewComponentView *)subview applyFrameForSuperview];
    }
  }
}

- (void)setFrame:(CGRect)frame
{
  BOOL widthChanged = self.frame.size.width != frame.size.width;
  [super setFrame:frame];
  if (widthChanged && _invertsSubviewsHorizontally) {
    for (RCTPlatformView *subview in self.subviews) {
      if ([subview isKindOfClass:[RCTViewComponentView class]]) {
        [(RCTViewComponentView *)subview applyFrameForSuperview];
      }
    }
  }
}

@end
#endif // macOS]

@interface RCTScrollViewComponentView () <
#if !TARGET_OS_OSX // [macOS]
    UIScrollViewDelegate,
#endif // [macOS]
    RCTScrollViewProtocol,
    RCTScrollableProtocol,
    RCTEnhancedScrollViewOverridingDelegate>

- (void)_preserveContentOffsetIfNeededWithBlock:(void (^)())block;
- (void)_remountChildrenIfNeeded;
- (void)_remountChildren;
- (void)_forceDispatchNextScrollEvent;
- (void)_handleScrollEndIfNeeded;
- (void)_handleFinishedScrolling:(RCTUIScrollView *)scrollView;
- (void)_prepareForMaintainVisibleScrollPosition;
- (void)_adjustForMaintainVisibleContentPosition;

@end

@implementation RCTScrollViewComponentView {
#if TARGET_OS_OSX // [macOS
  BOOL _isInverted;
  BOOL _isHorizontallyInverted;
#endif // macOS]
  ScrollViewShadowNode::ConcreteState::Shared _state;
  CGSize _contentSize;
  NSTimeInterval _lastScrollEventDispatchTime;
  NSTimeInterval _scrollEventThrottle;
  // Flag indicating whether the scrolling that is currently happening
  // is triggered by user or not.
  // This helps to only update state from `scrollViewDidScroll` in case
  // some other part of the system scrolls scroll view.
  BOOL _isUserTriggeredScrolling;
  BOOL _shouldUpdateContentInsetAdjustmentBehavior;
  BOOL _automaticallyAdjustKeyboardInsets;

  CGPoint _contentOffsetWhenClipped;

  __weak RCTUIView *_contentView; // [macOS]

  CGRect _prevFirstVisibleFrame;
  __weak RCTPlatformView *_firstVisibleView; // [macOS]
  NSInteger _firstVisibleViewTag;

  CGFloat _endDraggingSensitivityMultiplier;

  // A flag indicating that accessibility API is used.
  // It is not restored to the default value in prepareForRecycle.
  // Once an accessibility API is used, view culling will be disabled for the entire session.
  BOOL _isAccessibilityAPIUsed;

  // Flag to temporarily disable maintainVisibleContentPosition adjustments during immediate state updates
  // to prevent conflicts between immediate content offset updates and visible content position logic
  BOOL _avoidAdjustmentForMaintainVisibleContentPosition;

  RCTVirtualViewContainerState *_virtualViewContainerState;
}

+ (RCTScrollViewComponentView *_Nullable)findScrollViewComponentViewForView:(RCTPlatformView *)view // [macOS]
{
  do {
    view = (RCTPlatformView *)view.superview; // [macOS]
  } while (view != nil && ![view isKindOfClass:[RCTScrollViewComponentView class]]);
  return (RCTScrollViewComponentView *)view;
}

- (instancetype)initWithFrame:(CGRect)frame
{
  if (self = [super initWithFrame:frame]) {
    _props = ScrollViewShadowNode::defaultSharedProps();
    _scrollView = [[RCTEnhancedScrollView alloc] initWithFrame:self.bounds];
    _scrollView.clipsToBounds = _props->getClipsContentToBounds();
    _scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
#if !TARGET_OS_OSX // [macOS]
    _scrollView.delaysContentTouches = NO;
#endif // [macOS]
    ((RCTEnhancedScrollView *)_scrollView).overridingDelegate = self;
    _isUserTriggeredScrolling = NO;
    _shouldUpdateContentInsetAdjustmentBehavior = YES;
    _automaticallyAdjustKeyboardInsets = NO;
    _isAccessibilityAPIUsed = NO;
    [self addSubview:_scrollView];

#if !TARGET_OS_OSX // [macOS]
    _containerView = [[UIView alloc] initWithFrame:CGRectZero];
    [_scrollView addSubview:_containerView];
#else // [macOS
    _containerView = [[RCTScrollViewContainerView alloc] initWithFrame:CGRectZero];
    // Force overlay scrollbar style to avoid layout issues with legacy scrollbars.
    _scrollView.scrollerStyle = NSScrollerStyleOverlay;
    // Don't set autoresizingMask — AppKit corrupts the documentView frame during tile/resize.
    [_scrollView setDocumentView:_containerView];
#endif // macOS]

#if !TARGET_OS_OSX // [macOS]
    [self.scrollViewDelegateSplitter addDelegate:self];
#endif // [macOS]
#if TARGET_OS_IOS
    [self _registerKeyboardListener];
#endif

    _scrollEventThrottle = 0;
    _endDraggingSensitivityMultiplier = 1;
  }

  return self;
}

- (void)dealloc
{
  // Removing all delegates from the splitter nils the actual delegate which prevents a crash on UIScrollView
  // deallocation.
#if !TARGET_OS_OSX // [macOS]
  [self.scrollViewDelegateSplitter removeAllDelegates];
#endif // [macOS]
}

#if TARGET_OS_OSX // [macOS
- (void)_preferredScrollerStyleDidChange:(NSNotification *)notification
{
  // Re-force overlay style when system preference changes.
  _scrollView.scrollerStyle = NSScrollerStyleOverlay;
  [_scrollView tile];
}
#endif // macOS]

#if TARGET_OS_IOS
- (void)_registerKeyboardListener
{
  // According to Apple docs, we don't need to explicitly unregister the observer, it's done automatically.
  // See the Apple documentation:
  // https://developer.apple.com/documentation/foundation/nsnotificationcenter/1413994-removeobserver?language=objc
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(_keyboardWillChangeFrame:)
                                               name:UIKeyboardWillChangeFrameNotification
                                             object:nil];
}

- (void)_keyboardWillChangeFrame:(NSNotification *)notification
{
  if (!_automaticallyAdjustKeyboardInsets) {
    return;
  }
  BOOL isHorizontal = _scrollView.contentSize.width > self.frame.size.width;
  if (isHorizontal) {
    return;
  }

  bool isInverted = [self isInverted];
  double duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];

  UIViewAnimationCurve curve =
      (UIViewAnimationCurve)[notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue];
  CGRect keyboardEndFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
  CGRect keyboardBeginFrame = [notification.userInfo[UIKeyboardFrameBeginUserInfoKey] CGRectValue];

  CGPoint absoluteViewOrigin = [self convertPoint:self.bounds.origin toView:nil];
  CGFloat scrollViewLowerY = isInverted ? absoluteViewOrigin.y : absoluteViewOrigin.y + self.bounds.size.height;

  auto *enhancedScrollView = (RCTEnhancedScrollView *)_scrollView;
  UIEdgeInsets newEdgeInsets =
      enhancedScrollView.padsContentForSafeArea ? enhancedScrollView.baseContentInset : enhancedScrollView.contentInset;
  CGFloat inset = MAX(scrollViewLowerY - keyboardEndFrame.origin.y, 0);
  const auto &props = static_cast<const ScrollViewProps &>(*_props);
  if (isInverted) {
    newEdgeInsets.top = MAX(inset, props.contentInset.top);
  } else {
    newEdgeInsets.bottom = MAX(inset, props.contentInset.bottom);
  }

  CGPoint newContentOffset = _scrollView.contentOffset;
  self.firstResponderFocus = CGRectNull;

  CGFloat contentDiff = 0;
  if ([[UIApplication sharedApplication] sendAction:@selector(reactUpdateResponderOffsetForScrollView:)
                                                 to:nil
                                               from:self
                                           forEvent:nil]) {
    if (CGRectEqualToRect(_firstResponderFocus, CGRectNull)) {
      UIView *inputAccessoryView = _firstResponderViewOutsideScrollView.inputAccessoryView;
      if (inputAccessoryView) {
        // Text input view is within the inputAccessoryView.
        contentDiff = keyboardEndFrame.origin.y - keyboardBeginFrame.origin.y;
      }
    } else {
      // Inner text field focused
      CGFloat focusEnd = CGRectGetMaxY(self.firstResponderFocus);
      if (focusEnd > keyboardEndFrame.origin.y) {
        // Text field active region is below visible area with keyboard - update diff to bring into view
        contentDiff = keyboardEndFrame.origin.y - focusEnd;
      }
    }
  }

  if (isInverted) {
    newContentOffset.y += contentDiff;
  } else {
    newContentOffset.y -= contentDiff;
  }

  if (@available(iOS 14.0, *)) {
    // On iOS when Prefer Cross-Fade Transitions is enabled, the keyboard position
    // & height is reported differently (0 instead of Y position value matching height of frame)
    // Fixes similar issue we saw with https://github.com/facebook/react-native/pull/34503
    if (UIAccessibilityPrefersCrossFadeTransitions() && keyboardEndFrame.size.height == 0) {
      newContentOffset.y = 0;
      newEdgeInsets.bottom = 0;
    }
  }

  [UIView animateWithDuration:duration
                        delay:0.0
                      options:animationOptionsWithCurve(curve)
                   animations:^{
                     ((RCTEnhancedScrollView *)self->_scrollView).baseContentInset = newEdgeInsets;
                     self->_scrollView.verticalScrollIndicatorInsets = newEdgeInsets;
                     [self scrollTo:newContentOffset.x y:newContentOffset.y animated:NO];
                   }
                   completion:nil];
}

static inline UIViewAnimationOptions animationOptionsWithCurve(UIViewAnimationCurve curve)
{
  // UIViewAnimationCurve #7 is used for keyboard and therefore private - so we can't use switch/case here.
  // source: https://stackoverflow.com/a/7327374/5281431
  RCTAssert(
      UIViewAnimationCurveLinear << 16 == UIViewAnimationOptionCurveLinear,
      @"Unexpected implementation of UIViewAnimationCurve");
  return curve << 16;
}
#endif

#if TARGET_OS_OSX // [macOS
- (void)setContentInset:(UIEdgeInsets)contentInset
{
  if (UIEdgeInsetsEqualToEdgeInsets(contentInset, _contentInset)) {
    return;
  }

  _contentInset = contentInset;
  _scrollView.contentInset = contentInset;
  _scrollView.scrollIndicatorInsets = contentInset;
}
#endif // macOS]

- (RCTGenericDelegateSplitter<id<RCTUIScrollViewDelegate>> *)scrollViewDelegateSplitter
{
  return ((RCTEnhancedScrollView *)_scrollView).delegateSplitter;
}

#pragma mark - RCTMountingTransactionObserving

- (void)mountingTransactionWillMount:(const facebook::react::MountingTransaction &)transaction
                withSurfaceTelemetry:(const facebook::react::SurfaceTelemetry &)surfaceTelemetry
{
  [self _prepareForMaintainVisibleScrollPosition];
}

- (void)mountingTransactionDidMount:(const MountingTransaction &)transaction
               withSurfaceTelemetry:(const facebook::react::SurfaceTelemetry &)surfaceTelemetry
{
  [self _remountChildren];
  [self _adjustForMaintainVisibleContentPosition];
}

#pragma mark - RCTComponentViewProtocol

+ (ComponentDescriptorProvider)componentDescriptorProvider
{
  return concreteComponentDescriptorProvider<ScrollViewComponentDescriptor>();
}

- (void)updateLayoutMetrics:(const LayoutMetrics &)layoutMetrics
           oldLayoutMetrics:(const LayoutMetrics &)oldLayoutMetrics
{
#if TARGET_OS_OSX // [macOS
  BOOL preserveHorizontalInversion =
      _isHorizontallyInverted && layoutMetrics.frame.size.width != oldLayoutMetrics.frame.size.width;
  CGFloat logicalOffsetX =
      preserveHorizontalInversion ? ([self _maxHorizontalOffset] - _scrollView.contentOffset.x) : 0;
#endif // macOS]
  [super updateLayoutMetrics:layoutMetrics oldLayoutMetrics:oldLayoutMetrics];
  if (layoutMetrics.layoutDirection != oldLayoutMetrics.layoutDirection) {
    CGAffineTransform transform = (layoutMetrics.layoutDirection == LayoutDirection::LeftToRight)
        ? CGAffineTransformIdentity
        : CGAffineTransformMakeScale(-1, 1);

    _containerView.transform = transform;
#if !TARGET_OS_OSX // [macOS]
    _scrollView.transform = transform;
#endif // [macOS]
  }
#if TARGET_OS_OSX // [macOS
  if (preserveHorizontalInversion) {
    _scrollView.contentSize = [self _containerSizeForContentSize:_contentSize];
    _scrollView.contentOffset =
        CGPointMake([self _maxHorizontalOffset] - logicalOffsetX, _scrollView.contentOffset.y);
  }
#endif // macOS]
}

#if TARGET_OS_OSX // [macOS
- (CGFloat)_maxHorizontalOffset
{
  return fmax(0.0, _scrollView.contentSize.width - _scrollView.bounds.size.width);
}

- (CGSize)_containerSizeForContentSize:(CGSize)contentSize
{
  if (_isHorizontallyInverted) {
    return CGSizeMake(fmax(contentSize.width, _scrollView.bounds.size.width), contentSize.height);
  }
  return contentSize;
}

// An inverted list gives its ScrollView scaleY(-1) (vertical) or scaleX(-1) (horizontal), as on
// iOS. Here the document view and content invert natively instead (see RCTViewComponentView's
// invertsSubviewsVertically / invertsSubviewsHorizontally), so AppKit's scrolling, hit-testing,
// pointer tracking and accessibility frames match what is drawn, and a content offset still
// counts from the list's first item.
- (void)setTransform3D:(CATransform3D)transform3D
{
  BOOL isInverted = CATransform3DEqualToTransform(transform3D, CATransform3DMakeScale(1, -1, 1));
  BOOL isHorizontallyInverted = CATransform3DEqualToTransform(transform3D, CATransform3DMakeScale(-1, 1, 1));
  [super setTransform3D:(isInverted || isHorizontallyInverted) ? CATransform3DIdentity : transform3D];
  [self applyInversion:isInverted];
  [self applyHorizontalInversion:isHorizontallyInverted];
}

- (void)applyInversion:(BOOL)isInverted
{
  if (_isInverted == isInverted) {
    return;
  }
  _isInverted = isInverted;

  CGPoint contentOffset = _scrollView.contentOffset;
  ((RCTScrollViewContainerView *)_containerView).inverted = isInverted;
  if ([_contentView isKindOfClass:[RCTViewComponentView class]]) {
    ((RCTViewComponentView *)_contentView).invertsSubviewsVertically = isInverted;
  }
  // The clip view takes in its document's flippedness when the document is set. Scroll events
  // sent while it is swapped carry offsets from part-way through, so send the settled one after.
  _scrollView.documentView = nil;
  _scrollView.documentView = _containerView;
  _scrollView.contentOffset = contentOffset;
  [self _forceDispatchNextScrollEvent];
  [self scrollViewDidScroll:_scrollView];
}

- (void)applyHorizontalInversion:(BOOL)isHorizontallyInverted
{
  if (_isHorizontallyInverted == isHorizontallyInverted) {
    return;
  }
  CGFloat currentX = _scrollView.contentOffset.x;
  CGFloat oldMaxX = [self _maxHorizontalOffset];
  _isHorizontallyInverted = isHorizontallyInverted;

  ((RCTScrollViewContainerView *)_containerView).invertsSubviewsHorizontally = isHorizontallyInverted;
  if ([_contentView isKindOfClass:[RCTViewComponentView class]]) {
    ((RCTViewComponentView *)_contentView).invertsSubviewsHorizontally = isHorizontallyInverted;
  }
  _scrollView.contentSize = [self _containerSizeForContentSize:_contentSize];
  CGFloat newMaxX = [self _maxHorizontalOffset];
  _scrollView.contentOffset = CGPointMake(
      isHorizontallyInverted ? (newMaxX - currentX) : (oldMaxX - currentX), _scrollView.contentOffset.y);
  [self _forceDispatchNextScrollEvent];
  [self scrollViewDidScroll:_scrollView];
}
#endif // macOS]

- (bool)isInverted
{
  // Look into the entry at position 2,2 to check if scaleY is applied
  return self.layer.transform.m22 == -1;
}

- (void)updateProps:(const Props::Shared &)props oldProps:(const Props::Shared &)oldProps
{
  const auto &oldScrollViewProps = static_cast<const ScrollViewProps &>(*_props);
  const auto &newScrollViewProps = static_cast<const ScrollViewProps &>(*props);

#define REMAP_PROP(reactName, localName, target)                      \
  if (oldScrollViewProps.reactName != newScrollViewProps.reactName) { \
    target.localName = newScrollViewProps.reactName;                  \
  }

#define REMAP_VIEW_PROP(reactName, localName) REMAP_PROP(reactName, localName, self)
#define MAP_VIEW_PROP(name) REMAP_VIEW_PROP(name, name)
#define REMAP_SCROLL_VIEW_PROP(reactName, localName) \
  REMAP_PROP(reactName, localName, ((RCTEnhancedScrollView *)_scrollView))
#define MAP_SCROLL_VIEW_PROP(name) REMAP_SCROLL_VIEW_PROP(name, name)

  // FIXME: Commented props are not supported yet.
  MAP_SCROLL_VIEW_PROP(alwaysBounceHorizontal);
  MAP_SCROLL_VIEW_PROP(alwaysBounceVertical);
#if !TARGET_OS_OSX // [macOS]
  MAP_SCROLL_VIEW_PROP(bounces);
  MAP_SCROLL_VIEW_PROP(bouncesZoom);
  MAP_SCROLL_VIEW_PROP(canCancelContentTouches);
#endif // [macOS]
  MAP_SCROLL_VIEW_PROP(centerContent);
  MAP_SCROLL_VIEW_PROP(horizontal);
  // MAP_SCROLL_VIEW_PROP(automaticallyAdjustContentInsets);
#if !TARGET_OS_OSX // [macOS]
  MAP_SCROLL_VIEW_PROP(decelerationRate);
  MAP_SCROLL_VIEW_PROP(directionalLockEnabled);
  MAP_SCROLL_VIEW_PROP(maximumZoomScale);
  MAP_SCROLL_VIEW_PROP(minimumZoomScale);
#endif // [macOS]
  MAP_SCROLL_VIEW_PROP(scrollEnabled);
#if !TARGET_OS_OSX && !TARGET_OS_TV // [macOS]
  MAP_SCROLL_VIEW_PROP(pagingEnabled);
  MAP_SCROLL_VIEW_PROP(pinchGestureEnabled);
  MAP_SCROLL_VIEW_PROP(scrollsToTop);
#endif // [macOS]
  MAP_SCROLL_VIEW_PROP(showsHorizontalScrollIndicator);
  MAP_SCROLL_VIEW_PROP(showsVerticalScrollIndicator);

  _automaticallyAdjustKeyboardInsets = newScrollViewProps.automaticallyAdjustKeyboardInsets;

  if (oldScrollViewProps.scrollIndicatorInsets != newScrollViewProps.scrollIndicatorInsets) {
    _scrollView.scrollIndicatorInsets = RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.scrollIndicatorInsets);
  }

  if (oldScrollViewProps.indicatorStyle != newScrollViewProps.indicatorStyle) {
#if !TARGET_OS_OSX // [macOS]
    _scrollView.indicatorStyle = RCTUIScrollViewIndicatorStyleFromProps(newScrollViewProps);
#endif // [macOS]
  }

  _endDraggingSensitivityMultiplier = newScrollViewProps.endDraggingSensitivityMultiplier;

  if (oldScrollViewProps.scrollEventThrottle != newScrollViewProps.scrollEventThrottle) {
    // Zero means "send value only once per significant logical event".
    // Prop value is in milliseconds.
    // iOS implementation uses `NSTimeInterval` (in seconds).
    CGFloat throttleInSeconds = newScrollViewProps.scrollEventThrottle / 1000.0;
    CGFloat msPerFrame = 1.0 / 60.0;
    if (throttleInSeconds < 0) {
      _scrollEventThrottle = INFINITY;
    } else if (throttleInSeconds <= msPerFrame) {
      _scrollEventThrottle = 0;
    } else {
      _scrollEventThrottle = throttleInSeconds;
    }
  }

  // Overflow prop
  if (oldScrollViewProps.getClipsContentToBounds() != newScrollViewProps.getClipsContentToBounds()) {
    _scrollView.clipsToBounds = newScrollViewProps.getClipsContentToBounds();
  }

  MAP_SCROLL_VIEW_PROP(zoomScale);

  // When disabling centerContent, reset inset to prop value
  // (enabling is handled automatically by the setCenterContent: setter)
  if (oldScrollViewProps.centerContent && !newScrollViewProps.centerContent) {
#if !TARGET_OS_OSX // [macOS]
    ((RCTEnhancedScrollView *)_scrollView).baseContentInset =
        RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.contentInset);
#else // [macOS
    self.contentInset = RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.contentInset);
#endif // macOS]
  }

  // Only apply contentInset from props if centerContent is disabled
  // When centerContent is enabled, the inset is calculated by centerContentIfNeeded
  if (oldScrollViewProps.contentInset != newScrollViewProps.contentInset && !newScrollViewProps.centerContent) {
#if !TARGET_OS_OSX // [macOS]
    ((RCTEnhancedScrollView *)_scrollView).baseContentInset =
        RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.contentInset);
#else // [macOS
    self.contentInset = RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.contentInset);
#endif // macOS]
  }
  if (oldScrollViewProps.contentOffset != newScrollViewProps.contentOffset) {
    _scrollView.contentOffset = RCTCGPointFromPoint(newScrollViewProps.contentOffset);
  }

  // RCTEnhancedScrollView specific props

  auto *scrollView = (RCTEnhancedScrollView *)_scrollView;
  if (oldScrollViewProps.snapToAlignment != newScrollViewProps.snapToAlignment) {
    scrollView.snapToAlignment =
        RCTNSStringFromString(toString(newScrollViewProps.snapToAlignment.value_or(ScrollViewSnapToAlignment::Start)));
  }

  scrollView.snapToStart = newScrollViewProps.snapToStart;
  scrollView.snapToEnd = newScrollViewProps.snapToEnd;

  if (oldScrollViewProps.snapToOffsets != newScrollViewProps.snapToOffsets) {
    NSMutableArray<NSNumber *> *snapToOffsets = [NSMutableArray array];
    for (const auto &snapToOffset : newScrollViewProps.snapToOffsets) {
      [snapToOffsets addObject:[NSNumber numberWithFloat:snapToOffset]];
    }
    scrollView.snapToOffsets = snapToOffsets;
  }

#if !TARGET_OS_OSX // [macOS]
  if (oldScrollViewProps.automaticallyAdjustsScrollIndicatorInsets !=
      newScrollViewProps.automaticallyAdjustsScrollIndicatorInsets) {
    scrollView.automaticallyAdjustsScrollIndicatorInsets = newScrollViewProps.automaticallyAdjustsScrollIndicatorInsets;
  }

  if ((oldScrollViewProps.contentInsetAdjustmentBehavior != newScrollViewProps.contentInsetAdjustmentBehavior) ||
      _shouldUpdateContentInsetAdjustmentBehavior) {
    const auto contentInsetAdjustmentBehavior = newScrollViewProps.contentInsetAdjustmentBehavior;
    if (contentInsetAdjustmentBehavior == ContentInsetAdjustmentBehavior::Never) {
      scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    } else if (contentInsetAdjustmentBehavior == ContentInsetAdjustmentBehavior::Automatic) {
      scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAutomatic;
    } else if (contentInsetAdjustmentBehavior == ContentInsetAdjustmentBehavior::ScrollableAxes) {
      scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentScrollableAxes;
    } else if (contentInsetAdjustmentBehavior == ContentInsetAdjustmentBehavior::Always) {
      scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways;
    }
    _shouldUpdateContentInsetAdjustmentBehavior = NO;
  }
  scrollView.padsContentForSafeArea = newScrollViewProps.padsContentForSafeArea;
#endif // [macOS]

  MAP_SCROLL_VIEW_PROP(disableIntervalMomentum);
  MAP_SCROLL_VIEW_PROP(snapToInterval);

  if (oldScrollViewProps.keyboardDismissMode != newScrollViewProps.keyboardDismissMode) {
#if TARGET_OS_IOS // [macOS] [visionOS]
    scrollView.keyboardDismissMode = RCTUIKeyboardDismissModeFromProps(newScrollViewProps);
#endif // [macOS] [visionOS]
  }

  [super updateProps:props oldProps:oldProps];

  // Must run after `super updateProps:` so it is based on the latest calculated view.
  ((RCTEnhancedScrollView *)_scrollView).inverted = [self isInverted];
}

- (void)updateState:(const State::Shared &)state oldState:(const State::Shared &)oldState
{
  assert(std::dynamic_pointer_cast<const ScrollViewShadowNode::ConcreteState>(state));
  _state = std::static_pointer_cast<const ScrollViewShadowNode::ConcreteState>(state);
  auto &data = _state->getData();

  auto contentOffset = RCTCGPointFromPoint(data.contentOffset);
  if (!oldState && !CGPointEqualToPoint(contentOffset, CGPointZero)) {
    /*
     * When <ScrollView /> is suspended, it is removed from view hierarchy and its offset is stored in
     * state. We want to restore this offset from the state but it must be snapped to be within UIScrollView's
     * content to remove any overscroll.
     *
     * This can happen, for example, with pull to refresh. The UIScrollView will be overscrolled into negative offset.
     * If the offset is not adjusted to be within the content area, it leads to a gap and UIScrollView does not adjust
     * its offset until user scrolls.
     */

    // Adjusting overscroll on the top.
    contentOffset.y = fmax(contentOffset.y, -_scrollView.contentInset.top);

    // Adjusting overscroll on the left.
    contentOffset.x = fmax(contentOffset.x, -_scrollView.contentInset.left);

    // TODO: T190695447 - Protect against over scroll on the bottom and right as well.
    // This is not easily done because we need to flip the order of method calls for
    // ShadowViewMutation::Insert. updateLayout must come before updateState.

#if TARGET_OS_OSX // [macOS
    if (_isHorizontallyInverted) {
      contentOffset.x = [self _maxHorizontalOffset] - contentOffset.x;
    }
#endif // macOS]
    _scrollView.contentOffset = contentOffset;
  }

  CGSize contentSize = RCTCGSizeFromSize(data.getContentSize());

  if (CGSizeEqualToSize(_contentSize, contentSize)) {
    return;
  }

#if !TARGET_OS_OSX // [macOS]
  _contentSize = contentSize;
  _containerView.frame = CGRect{RCTCGPointFromPoint(data.contentBoundingRect.origin), contentSize};

  [self _preserveContentOffsetIfNeededWithBlock:^{
    self->_scrollView.contentSize = contentSize;
  }];
#else // [macOS
  CGFloat logicalOffsetX = _isHorizontallyInverted ? ([self _maxHorizontalOffset] - _scrollView.contentOffset.x) : 0;
  _contentSize = contentSize;
  CGSize containerSize = [self _containerSizeForContentSize:contentSize];
  _containerView.frame = CGRect{RCTCGPointFromPoint(data.contentBoundingRect.origin), containerSize};

  [self _preserveContentOffsetIfNeededWithBlock:^{
    self->_scrollView.contentSize = containerSize;
  }];

  if (_isHorizontallyInverted) {
    _scrollView.contentOffset =
        CGPointMake([self _maxHorizontalOffset] - logicalOffsetX, _scrollView.contentOffset.y);
  }
#endif // macOS]
}

- (RCTPlatformView *)betterHitTest:(CGPoint)point withEvent:(UIEvent *)event // [macOS]
{
  // This is the same algorithm as in the RCTViewComponentView with the exception of
  // skipping the immediate child (_containerView) and checking grandchildren instead.
  // This prevents issues with touches outside of _containerView being ignored even
  // if they are within the bounds of the _containerView's children.

#if !TARGET_OS_OSX // [macOS]
  if (!self.userInteractionEnabled || self.hidden || self.alpha < 0.01) {
#else // [macOS
    if (!self.userInteractionEnabled || self.hidden || self.alphaValue < 0.01  ) {
#endif // macOS]
      return nil;
    }

  BOOL isPointInside = [self pointInside:point withEvent:event];

  BOOL clipsToBounds = _containerView.clipsToBounds;

  clipsToBounds = clipsToBounds || _layoutMetrics.overflowInset == EdgeInsets{};

  if (clipsToBounds && !isPointInside) {
    return nil;
  }

#if TARGET_OS_OSX // [macOS
  // Check scrollbars before content subviews — scrollers are NSScrollView children,
  // not documentView children, so full-width content would swallow their clicks.
  if (isPointInside) {
    NSPoint scrollViewPoint = [_scrollView convertPoint:point fromView:self];
    NSView *scrollViewHit = [_scrollView hitTest:scrollViewPoint];
    if ([scrollViewHit isKindOfClass:[NSScroller class]]) {
      return (RCTPlatformView *)scrollViewHit;
    }
  }
#endif // macOS]

  for (RCTPlatformView *subview in [_containerView.subviews reverseObjectEnumerator]) { // [macOS]
    RCTPlatformView *hitView = RCTUIViewHitTestWithEvent(subview, point, self, event); // [macOS]
    if (hitView) {
      return hitView;
    }
  }

  return isPointInside ? _scrollView : nil;
}

/*
 * Disables programmatical changing of ScrollView's `contentOffset` if a touch gesture is in progress.
 */
- (void)_preserveContentOffsetIfNeededWithBlock:(void (^)())block
{
  if (!block) {
    return;
  }

  if (!_isUserTriggeredScrolling) {
    return block();
  }

  [((RCTEnhancedScrollView *)_scrollView) preserveContentOffsetWithBlock:block];
}

- (void)mountChildComponentView:(RCTUIView<RCTComponentViewProtocol> *)childComponentView index:(NSInteger)index // [macOS]
{
  [_containerView insertSubview:childComponentView atIndex:index];
  if (![childComponentView conformsToProtocol:@protocol(RCTCustomPullToRefreshViewProtocol)]) {
    _contentView = childComponentView;
#if TARGET_OS_OSX // [macOS
    if ([childComponentView isKindOfClass:[RCTViewComponentView class]]) {
      ((RCTViewComponentView *)childComponentView).invertsSubviewsVertically = _isInverted;
      ((RCTViewComponentView *)childComponentView).invertsSubviewsHorizontally = _isHorizontallyInverted;
    }
#endif // macOS]
  }
}

- (void)unmountChildComponentView:(RCTUIView<RCTComponentViewProtocol> *)childComponentView index:(NSInteger)index // [macOS]
{
#if TARGET_OS_OSX // [macOS
  if ([childComponentView isKindOfClass:[RCTViewComponentView class]]) {
    ((RCTViewComponentView *)childComponentView).invertsSubviewsVertically = NO;
    ((RCTViewComponentView *)childComponentView).invertsSubviewsHorizontally = NO;
  }
#endif // macOS]
  [childComponentView removeFromSuperview];
  if (![childComponentView conformsToProtocol:@protocol(RCTCustomPullToRefreshViewProtocol)] &&
      _contentView == childComponentView) {
    _contentView = nil;
  }
}

/*
 * Returns whether or not the scroll view interaction should be blocked because
 * JavaScript was found to be the responder.
 */
- (BOOL)_shouldDisableScrollInteraction
{
  RCTUIView *ancestorView = (RCTUIView *)self.superview;  // [macOS]

  while (ancestorView) {
    if ([ancestorView respondsToSelector:@selector(isJSResponder)]) {
      BOOL isJSResponder = ((RCTUIView<RCTComponentViewProtocol> *)ancestorView).isJSResponder; // [macOS]
      if (isJSResponder) {
        return YES;
      }
    }

    ancestorView = (RCTUIView *)ancestorView.superview; // [macOS]
  }

  return NO;
}

- (ScrollViewEventEmitter::Metrics)_scrollViewMetrics
{
  auto metrics = ScrollViewEventEmitter::Metrics{};
  metrics.contentSize = RCTSizeFromCGSize(_scrollView.contentSize);
#if TARGET_OS_OSX // [macOS
  if (_isHorizontallyInverted) {
    metrics.contentSize = RCTSizeFromCGSize(_contentSize);
  }
#endif // macOS]
  metrics.contentOffset = RCTPointFromCGPoint(_scrollView.contentOffset);
  auto *scrollView = (RCTEnhancedScrollView *)_scrollView;
  metrics.contentInset = RCTEdgeInsetsFromUIEdgeInsets(
      scrollView.padsContentForSafeArea ? scrollView.baseContentInset : scrollView.contentInset);
  metrics.containerSize = RCTSizeFromCGSize(_scrollView.bounds.size);
  metrics.zoomScale = _scrollView.zoomScale;
  metrics.timestamp = CACurrentMediaTime();
  metrics.responderIgnoreScroll = !_isUserTriggeredScrolling;

#if !TARGET_OS_OSX // [macOS]
  if (_layoutMetrics.layoutDirection == LayoutDirection::RightToLeft) {
    metrics.contentOffset.x = metrics.contentSize.width - metrics.containerSize.width - metrics.contentOffset.x;
  }
#else // [macOS
  if ((_layoutMetrics.layoutDirection == LayoutDirection::RightToLeft) != _isHorizontallyInverted) {
    metrics.contentOffset.x = [self _maxHorizontalOffset] - metrics.contentOffset.x;
  }
#endif // macOS]

  return metrics;
}

- (ScrollViewEventEmitter::EndDragMetrics)_scrollViewMetricsWithVelocity:(CGPoint)velocity
                                                  andTargetContentOffset:(CGPoint)targetContentOffset
{
  ScrollViewEventEmitter::EndDragMetrics metrics = [self _scrollViewMetrics];
  metrics.targetContentOffset.x = targetContentOffset.x;
  metrics.targetContentOffset.y = targetContentOffset.y;
  metrics.velocity.x = velocity.x;
  metrics.velocity.y = velocity.y;
  return metrics;
}

/**
 * When use of accessibility APIs is detected, view culling is disabled to make accessibility work correctly.
 */
- (void)_disableViewCullingIfNecessary
{
  if (!_isAccessibilityAPIUsed) {
    _isAccessibilityAPIUsed = YES;
    [self _updateStateWithContentOffset];
  }
}

#if !TARGET_OS_OSX // [macOS]
- (NSInteger)accessibilityElementCount
{
  // From empirical testing, method `accessibilityElementCount` is called lazily only
  // when accessibility is used.
  // Why we don't use UIAccessibilitySwitchControlStatusDidChangeNotification and
  // UIAccessibilityVoiceOverStatusDidChangeNotification? The notifications are not called when using Accessibility
  // Inspector. We anticipate developers will want to debug accessbility with Accessibility Inspector and don't want to
  // break that developer workflow with view culling. Therefore, we are using API use detection to disable view culling
  // instead of the notifications.
  [self _disableViewCullingIfNecessary];
  return [super accessibilityElementCount];
}

- (NSArray<id<UIFocusItem>> *)focusItemsInRect:(CGRect)rect
{
  // From empirical testing, method `focusItemsInRect:` is called lazily only
  // when keyboard navigation is used.
  [self _disableViewCullingIfNecessary];
  return [super focusItemsInRect:rect];
}
#else // [macOS
- (NSArray *)accessibilityChildren
{
  // macOS equivalent of accessibilityElementCount: VoiceOver calls accessibilityChildren
  // to enumerate child elements. Detecting this API use allows us to disable view culling
  // when Accessibility Inspector or VoiceOver is active.
  [self _disableViewCullingIfNecessary];
  return [super accessibilityChildren];
}

- (id)accessibilityHitTest:(NSPoint)point
{
  // macOS equivalent of focusItemsInRect: VoiceOver calls accessibilityHitTest:
  // when navigating spatially.
  [self _disableViewCullingIfNecessary];
  return [super accessibilityHitTest:point];
}
#endif // macOS]

- (void)_updateStateWithContentOffset
{
  if (!_state) {
    return;
  }

  BOOL enableImmediateUpdateModeForContentOffsetChanges =
      ReactNativeFeatureFlags::enableImmediateUpdateModeForContentOffsetChanges();

  _avoidAdjustmentForMaintainVisibleContentPosition = enableImmediateUpdateModeForContentOffsetChanges;

  auto contentOffset = RCTPointFromCGPoint(_scrollView.contentOffset);
#if TARGET_OS_OSX // [macOS
  if (_isHorizontallyInverted) {
    contentOffset.x = [self _maxHorizontalOffset] - contentOffset.x;
  }
#endif // macOS]
  BOOL isAccessibilityAPIUsed = _isAccessibilityAPIUsed;
  _state->updateState(
      [contentOffset, isAccessibilityAPIUsed](
          const ScrollViewShadowNode::ConcreteState::Data &oldData) -> ScrollViewShadowNode::ConcreteState::SharedData {
        if (oldData.contentOffset == contentOffset && oldData.disableViewCulling == isAccessibilityAPIUsed) {
          // avoid doing a state update if content offset and use of accessibility didn't change.
          return nullptr;
        }
        auto newData = oldData;
        newData.contentOffset = contentOffset;
#if !TARGET_OS_OSX // [macOS]
        newData.disableViewCulling =
            UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning() || isAccessibilityAPIUsed;
#else // [macOS
        newData.disableViewCulling = [[NSWorkspace sharedWorkspace] isVoiceOverEnabled] || isAccessibilityAPIUsed;
#endif // macOS]
        return std::make_shared<const ScrollViewShadowNode::ConcreteState::Data>(newData);
      },
      enableImmediateUpdateModeForContentOffsetChanges ? EventQueue::UpdateMode::unstable_Immediate
                                                       : EventQueue::UpdateMode::Asynchronous);

  _avoidAdjustmentForMaintainVisibleContentPosition = NO;
}

- (void)prepareForRecycle
{
  [super prepareForRecycle];
  // Must invalidate state before setting contentOffset on ScrollView.
  // Otherwise the state will be propagated to shadow tree.
  _state.reset();

  const auto &props = static_cast<const ScrollViewProps &>(*_props);
  // Reset zoom scale to default. This must happen before resetting contentOffset:
  // in RTL the mirroring transform makes UIKit report zoomScale == -1, and changing
  // it to 1 makes UIKit move contentOffset.
  _scrollView.zoomScale = 1.0;
  _scrollView.contentOffset = RCTCGPointFromPoint(props.contentOffset);
  // Invalidate cached content size so that updateState: recalculates the
  // container frame after zoomScale reset (which may have mutated it in RTL).
  _contentSize = CGSizeZero;
  ((RCTEnhancedScrollView *)_scrollView).baseContentInset = RCTUIEdgeInsetsFromEdgeInsets(props.contentInset);
  // We set the default behavior to "never" so that iOS
  // doesn't do weird things to UIScrollView insets automatically
  // and keeps it as an opt-in behavior.
#if !TARGET_OS_OSX // [macOS]
  _scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  ((RCTEnhancedScrollView *)_scrollView).padsContentForSafeArea = NO;
#endif // [macOS]
  _shouldUpdateContentInsetAdjustmentBehavior = YES;
  _automaticallyAdjustKeyboardInsets = NO;
  _isUserTriggeredScrolling = NO;
  CGRect oldFrame = self.frame;
  self.frame = CGRectZero;
  self.frame = oldFrame;
  _contentView = nil;
  _prevFirstVisibleFrame = CGRectZero;
  _firstVisibleView = nil;
  _firstVisibleViewTag = 0;
  _virtualViewContainerState = nil;
}

#if TARGET_OS_OSX // [macOS
#pragma mark - NSScrollView scroll notification

- (void)scrollViewDocumentViewBoundsDidChange:(__unused NSNotification *)notification
{
  RCTEnhancedScrollView *scrollView = _scrollView;

  if (scrollView.centerContent) {
    // Update content centering through contentOffset setter
    [scrollView setContentOffset:scrollView.contentOffset];
  }

  [self scrollViewDidScroll:scrollView];
}
#endif // macOS]

#pragma mark - UIScrollViewDelegate

#if !TARGET_OS_OSX // [macOS]
- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)targetContentOffset
{
  if (fabs(_endDraggingSensitivityMultiplier - 1) > 0.0001f) {
    if (targetContentOffset->y > 0) {
      const CGFloat travel = targetContentOffset->y - scrollView.contentOffset.y;
      targetContentOffset->y = scrollView.contentOffset.y + travel * _endDraggingSensitivityMultiplier;
    }
  }

  if (!_eventEmitter) {
    return;
  }

  auto metrics = [self _scrollViewMetricsWithVelocity:velocity andTargetContentOffset:*targetContentOffset];

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollEndDrag(metrics);
}

- (BOOL)touchesShouldCancelInContentView:(__unused RCTPlatformView *)view // [macOS]
{
  // Historically, `UIScrollView`s in React Native do not cancel touches
  // started on `UIControl`-based views (as normal iOS `UIScrollView`s do).
  return ![self _shouldDisableScrollInteraction];
}
#endif // [macOS]

- (void)scrollViewDidScroll:(RCTUIScrollView *)scrollView // [macOS]
{
  auto scrollMetrics = [self _scrollViewMetrics];

  [self _updateStateWithContentOffset];

  NSTimeInterval now = CACurrentMediaTime();
  if ((_lastScrollEventDispatchTime == 0) || (now - _lastScrollEventDispatchTime > _scrollEventThrottle)) {
    _lastScrollEventDispatchTime = now;
    if (_eventEmitter) {
      static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScroll(scrollMetrics);
    }

    RCTSendScrollEventForNativeAnimations_DEPRECATED(scrollView, self.tag, kOnScrollEvent);
  }

  [self _remountChildrenIfNeeded];
}

- (void)scrollViewDidZoom:(RCTUIScrollView *)scrollView // [macOS]
{
  [self scrollViewDidScroll:scrollView];
}

- (BOOL)scrollViewShouldScrollToTop:(RCTUIScrollView *)scrollView // [macOS]
{
  _isUserTriggeredScrolling = YES;
  return YES;
}

- (void)scrollViewDidScrollToTop:(RCTUIScrollView *)scrollView // [macOS]
{
  if (!_eventEmitter) {
    return;
  }

  _isUserTriggeredScrolling = NO;
  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollToTop([self _scrollViewMetrics]);
  [self _updateStateWithContentOffset];
}

- (void)scrollViewWillBeginDragging:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollBeginDrag([self _scrollViewMetrics]);
  _isUserTriggeredScrolling = YES;
}

- (void)scrollViewDidEndDragging:(RCTUIScrollView *)scrollView willDecelerate:(BOOL)decelerate // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  [self _updateStateWithContentOffset];

  if (!decelerate) {
    // ScrollView will not decelerate and `scrollViewDidEndDecelerating` will not be called.
    // `_isUserTriggeredScrolling` must be set to NO here.
    _isUserTriggeredScrolling = NO;
    RCTSendScrollEventForNativeAnimations_DEPRECATED(scrollView, self.tag, kOnScrollEndEvent);
  }
}

- (void)scrollViewWillBeginDecelerating:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onMomentumScrollBegin([self _scrollViewMetrics]);
}

- (void)scrollViewDidEndDecelerating:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onMomentumScrollEnd([self _scrollViewMetrics]);
  [self _updateStateWithContentOffset];
  _isUserTriggeredScrolling = NO;

  RCTSendScrollEventForNativeAnimations_DEPRECATED(scrollView, self.tag, kOnScrollEndEvent);
}

- (void)scrollViewDidEndScrollingAnimation:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _handleFinishedScrolling:scrollView];
}

#if !TARGET_OS_OSX // [macOS]
- (void)didMoveToWindow
{
  [super didMoveToWindow];
#else // [macOS
- (void)viewDidMoveToWindow // [macOS]
{
  [super viewDidMoveToWindow];
#endif // macOS]

#if TARGET_OS_OSX // [macOS
  NSNotificationCenter *defaultCenter = [NSNotificationCenter defaultCenter];
  if (self.window == nil) {
    // Unregister scrollview's clipview bounds change notifications
    [defaultCenter removeObserver:self
                             name:NSViewBoundsDidChangeNotification
                           object:_scrollView.contentView];
    [defaultCenter removeObserver:self
                             name:NSPreferredScrollerStyleDidChangeNotification
                           object:nil];
  } else {
    // Register for scrollview's clipview bounds change notifications so we can track scrolling
    [defaultCenter addObserver:self
                      selector:@selector(scrollViewDocumentViewBoundsDidChange:)
                          name:NSViewBoundsDidChangeNotification
                        object:_scrollView.contentView]; // NSClipView
    [defaultCenter addObserver:self
                      selector:@selector(_preferredScrollerStyleDidChange:)
                          name:NSPreferredScrollerStyleDidChangeNotification
                        object:nil];
  }
#endif // macOS]

  if (!self.window) {
    // The view is being removed, ensure that the scroll end event is dispatched
    [self _handleScrollEndIfNeeded];
  }
}

- (void)_handleScrollEndIfNeeded
{
#if !TARGET_OS_OSX // [macOS]
  if (_scrollView.isDecelerating || !_scrollView.isTracking) {
    if (!_eventEmitter) {
      return;
    }
    static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onMomentumScrollEnd([self _scrollViewMetrics]);

    [self _updateStateWithContentOffset];
    _isUserTriggeredScrolling = NO;
  }
#endif // [macOS]
}

- (void)_handleFinishedScrolling:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _forceDispatchNextScrollEvent];
  [self scrollViewDidScroll:scrollView];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onMomentumScrollEnd([self _scrollViewMetrics]);
  [self _updateStateWithContentOffset];
}

- (void)scrollViewWillBeginZooming:(RCTUIScrollView *)scrollView withView:(nullable RCTUIView *)view // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollBeginDrag([self _scrollViewMetrics]);
}

- (void)scrollViewDidEndZooming:(RCTUIScrollView *)scrollView withView:(nullable RCTUIView *)view atScale:(CGFloat)scale // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  auto metrics = [self _scrollViewMetricsWithVelocity:{} andTargetContentOffset:{}];
  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollEndDrag(metrics);

  [self _updateStateWithContentOffset];
}

- (RCTPlatformView *)viewForZoomingInScrollView:(__unused RCTUIScrollView *)scrollView // [macOS]
{
  return _containerView;
}

#pragma mark -

- (void)_forceDispatchNextScrollEvent
{
  _lastScrollEventDispatchTime = 0;
}

#pragma mark - Native commands

- (void)handleCommand:(const NSString *)commandName args:(const NSArray *)args
{
  RCTScrollViewHandleCommand(self, commandName, args);
}

- (void)flashScrollIndicators
{
#if !TARGET_OS_OSX // [macOS]
  [_scrollView flashScrollIndicators];
#else // [macOS
  [(RCTEnhancedScrollView *)_scrollView flashScrollers];
#endif // macOS]
}

- (void)scrollTo:(double)x y:(double)y animated:(BOOL)animated
{
  CGPoint offset = CGPointMake(x, y);
  CGRect maxRect = CGRectMake(
      fmin(-_scrollView.contentInset.left, 0),
      fmin(-_scrollView.contentInset.top, 0),
      fmax(
          _scrollView.contentSize.width - _scrollView.bounds.size.width + _scrollView.contentInset.right +
              fmax(_scrollView.contentInset.left, 0),
          0.01),
      fmax(
          _scrollView.contentSize.height - _scrollView.bounds.size.height + _scrollView.contentInset.bottom +
              fmax(_scrollView.contentInset.top, 0),
          0.01)); // Make width and height greater than 0

  const auto &props = static_cast<const ScrollViewProps &>(*_props);
  if (!CGRectContainsPoint(maxRect, offset) && !props.scrollToOverflowEnabled) {
    CGFloat localX = fmax(offset.x, CGRectGetMinX(maxRect));
    localX = fmin(localX, CGRectGetMaxX(maxRect));
    CGFloat localY = fmax(offset.y, CGRectGetMinY(maxRect));
    localY = fmin(localY, CGRectGetMaxY(maxRect));
    offset = CGPointMake(localX, localY);
  }

  [self scrollToOffset:offset animated:animated];
}

- (void)scrollToEnd:(BOOL)animated
{
  BOOL isHorizontal = _scrollView.contentSize.width > self.frame.size.width;
  CGPoint offset;
  if (isHorizontal) {
    CGFloat offsetX = _scrollView.contentSize.width - _scrollView.bounds.size.width + _scrollView.contentInset.right;
    offset = CGPointMake(fmax(offsetX, 0), 0);
  } else {
    CGFloat offsetY = _scrollView.contentSize.height - _scrollView.bounds.size.height + _scrollView.contentInset.bottom;
    offset = CGPointMake(0, fmax(offsetY, 0));
  }

  [self scrollToOffset:offset animated:animated];
}

#pragma mark - Child views mounting

- (void)updateClippedSubviewsWithClipRect:(CGRect)clipRect relativeToView:(RCTUIView *)clipView // [macOS]
{
  // Do nothing. ScrollView manages its subview clipping individually in `_remountChildren`.
}

- (void)_remountChildrenIfNeeded
{
  if (ReactNativeFeatureFlags::enableViewCulling()) {
    return;
  }

  CGPoint contentOffset = _scrollView.contentOffset;

  if (std::abs(_contentOffsetWhenClipped.x - contentOffset.x) < kClippingLeeway &&
      std::abs(_contentOffsetWhenClipped.y - contentOffset.y) < kClippingLeeway) {
    return;
  }

  _contentOffsetWhenClipped = contentOffset;

  [self _remountChildren];
}

- (void)_remountChildren
{
#if !TARGET_OS_OSX // [macOS]
  if (ReactNativeFeatureFlags::enableViewCulling()) {
    return;
  }

  [_scrollView updateClippedSubviewsWithClipRect:CGRectInset(_scrollView.bounds, -kClippingLeeway, -kClippingLeeway)
                                  relativeToView:_scrollView];
#endif // [macOS]
}

#pragma mark - RCTScrollableProtocol

- (CGSize)contentSize
{
  return _contentSize;
}

- (void)scrollToOffset:(CGPoint)offset
{
  [self scrollToOffset:offset animated:YES];
}

- (void)scrollToOffset:(CGPoint)offset animated:(BOOL)animated
{
#if !TARGET_OS_OSX // [macOS]
  if (_layoutMetrics.layoutDirection == LayoutDirection::RightToLeft) {
    // Adjusting offset.x in right to left layout direction.
    offset.x = self.contentSize.width - _scrollView.frame.size.width - offset.x;
  }
#else // [macOS
  if ((_layoutMetrics.layoutDirection == LayoutDirection::RightToLeft) != _isHorizontallyInverted) {
    offset.x = [self _maxHorizontalOffset] - offset.x;
  }
#endif // macOS]

  if (CGPointEqualToPoint(_scrollView.contentOffset, offset)) {
    return;
  }

  [self _forceDispatchNextScrollEvent];

#if !TARGET_OS_OSX // [macOS]
  [_scrollView setContentOffset:offset animated:animated];
#else // [macOS
  [(RCTEnhancedScrollView *)_scrollView setContentOffset:offset animated:animated];
#endif // macOS]

  if (!animated) {
    // When not animated, the expected workflow in ``scrollViewDidEndScrollingAnimation`` after scrolling is not going
    // to get triggered. We will need to manually execute here.
    [self _handleFinishedScrolling:_scrollView];
  }
}

- (void)zoomToRect:(CGRect)rect animated:(BOOL)animated
{
#if !TARGET_OS_OSX // [macOS]
  [_scrollView zoomToRect:rect animated:animated];
#else // [macOS
  [(RCTEnhancedScrollView *)_scrollView zoomToRect:rect animated:animated];
#endif // macOS]
}

- (void)addScrollListener:(NSObject<RCTUIScrollViewDelegate> *)scrollListener // [macOS]
{
  [self.scrollViewDelegateSplitter addDelegate:scrollListener];
}

- (void)removeScrollListener:(NSObject<RCTUIScrollViewDelegate> *)scrollListener // [macOS]
{
  [self.scrollViewDelegateSplitter removeDelegate:scrollListener];
}

#pragma mark - Maintain visible content position

- (void)_prepareForMaintainVisibleScrollPosition
{
  const auto &props = static_cast<const ScrollViewProps &>(*_props);
  if (!props.maintainVisibleContentPosition || _avoidAdjustmentForMaintainVisibleContentPosition) {
    return;
  }

  BOOL horizontal = _scrollView.contentSize.width > self.frame.size.width;
  int minIndex = props.maintainVisibleContentPosition.value().minIndexForVisible;
  NSArray<RCTPlatformView *> *subviews = // [macOS]
      minIndex > 0 ? [self _sortedContentSubviewsWithHorizontal:horizontal] : _contentView.subviews;
  if ((NSUInteger)minIndex >= subviews.count) {
    return;
  }

  CGFloat currentScroll = horizontal ? _scrollView.contentOffset.x : _scrollView.contentOffset.y;
  RCTPlatformView *firstVisibleView = nil; // [macOS]
  // We cannot assume that the views will be in position order because of things like z-index
  // which will change the order of views in their parent. This means we need to iterate through
  // the full children array and find the view with the smallest position that is bigger than
  // the scroll position.
  CGFloat firstVisibleViewPosition = CGFLOAT_MAX;
  for (NSUInteger index = minIndex; index < subviews.count; ++index) {
    RCTPlatformView *subview = subviews[index]; // [macOS]

    // Compute the position of the end of the child
    CGFloat position = horizontal ? subview.frame.origin.x + subview.frame.size.width
                                  : subview.frame.origin.y + subview.frame.size.height;

    // If we encounter a zero-sized view as the first subview, assume it's the anchor without
    // checking anything else.
    //
    // This is the easiest way to accommodate LegendList without introducing new APIs. LegendList
    // renders a zero-sized, absolutely positioned `ScrollAdjust` view as the first child of the
    // scroll content. It sits at a large biased offset and moves by the amount the list wants
    // the scroll position adjusted. Because its end position is past every other child, the
    // smallest-end scan below would otherwise pick a stationary sibling and skip the adjustment.
    // See:
    // https://github.com/react/react-native/pull/57959#issuecomment-6341492122
    // https://github.com/LegendApp/legend-list/blob/v3.7.0/src/components/ScrollAdjust.native.tsx#L15-L24
    // https://github.com/LegendApp/legend-list/blob/v3.7.0/src/components/ListComponent.tsx#L246-L257
    if (index == (NSUInteger)minIndex && CGSizeEqualToSize(subview.frame.size, CGSizeZero) &&
        position > currentScroll) {
      firstVisibleView = subview;
      break;
    }

    // If the child is partially visible or this is the last child, select it as the anchor.
    if ((position > currentScroll && position < firstVisibleViewPosition) ||
        (firstVisibleView == nil && index == subviews.count - 1)) {
      firstVisibleView = subview;
      firstVisibleViewPosition = position;
    }
  }

  if (firstVisibleView == nil) {
    return;
  }

  _prevFirstVisibleFrame = firstVisibleView.frame;
  _firstVisibleView = firstVisibleView;
  _firstVisibleViewTag = firstVisibleView.tag;
}

/// Returns scroll content subviews sorted by layout position along the scroll axis.
///
/// Call this only when minIndexForVisible > 0. In those cases, we need to skip in-order items, and
/// sorting allows us to do that.
- (void)_adjustForMaintainVisibleContentPosition;

@end

@implementation RCTScrollViewComponentView {
#if TARGET_OS_OSX // [macOS
  BOOL _isInverted;
  BOOL _isHorizontallyInverted;
#endif // macOS]
  ScrollViewShadowNode::ConcreteState::Shared _state;
  CGSize _contentSize;
  NSTimeInterval _lastScrollEventDispatchTime;
  NSTimeInterval _scrollEventThrottle;
  // Flag indicating whether the scrolling that is currently happening
  // is triggered by user or not.
  // This helps to only update state from `scrollViewDidScroll` in case
  // some other part of the system scrolls scroll view.
  BOOL _isUserTriggeredScrolling;
  BOOL _shouldUpdateContentInsetAdjustmentBehavior;
  BOOL _automaticallyAdjustKeyboardInsets;

  CGPoint _contentOffsetWhenClipped;

  __weak RCTUIView *_contentView; // [macOS]

  CGRect _prevFirstVisibleFrame;
  __weak RCTPlatformView *_firstVisibleView; // [macOS]
  NSInteger _firstVisibleViewTag;

  CGFloat _endDraggingSensitivityMultiplier;

  // A flag indicating that accessibility API is used.
  // It is not restored to the default value in prepareForRecycle.
  // Once an accessibility API is used, view culling will be disabled for the entire session.
  BOOL _isAccessibilityAPIUsed;

  // Flag to temporarily disable maintainVisibleContentPosition adjustments during immediate state updates
  // to prevent conflicts between immediate content offset updates and visible content position logic
  BOOL _avoidAdjustmentForMaintainVisibleContentPosition;

  RCTVirtualViewContainerState *_virtualViewContainerState;
}

+ (RCTScrollViewComponentView *_Nullable)findScrollViewComponentViewForView:(RCTPlatformView *)view // [macOS]
{
  do {
    view = (RCTPlatformView *)view.superview; // [macOS]
  } while (view != nil && ![view isKindOfClass:[RCTScrollViewComponentView class]]);
  return (RCTScrollViewComponentView *)view;
}

- (instancetype)initWithFrame:(CGRect)frame
{
  if (self = [super initWithFrame:frame]) {
    _props = ScrollViewShadowNode::defaultSharedProps();
    _scrollView = [[RCTEnhancedScrollView alloc] initWithFrame:self.bounds];
    _scrollView.clipsToBounds = _props->getClipsContentToBounds();
    _scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
#if !TARGET_OS_OSX // [macOS]
    _scrollView.delaysContentTouches = NO;
#endif // [macOS]
    ((RCTEnhancedScrollView *)_scrollView).overridingDelegate = self;
    _isUserTriggeredScrolling = NO;
    _shouldUpdateContentInsetAdjustmentBehavior = YES;
    _automaticallyAdjustKeyboardInsets = NO;
    _isAccessibilityAPIUsed = NO;
    [self addSubview:_scrollView];

#if !TARGET_OS_OSX // [macOS]
    _containerView = [[UIView alloc] initWithFrame:CGRectZero];
    [_scrollView addSubview:_containerView];
#else // [macOS
    _containerView = [[RCTScrollViewContainerView alloc] initWithFrame:CGRectZero];
    // Force overlay scrollbar style to avoid layout issues with legacy scrollbars.
    _scrollView.scrollerStyle = NSScrollerStyleOverlay;
    // Don't set autoresizingMask — AppKit corrupts the documentView frame during tile/resize.
    [_scrollView setDocumentView:_containerView];
#endif // macOS]

#if !TARGET_OS_OSX // [macOS]
    [self.scrollViewDelegateSplitter addDelegate:self];
#endif // [macOS]
#if TARGET_OS_IOS
    [self _registerKeyboardListener];
#endif

    _scrollEventThrottle = 0;
    _endDraggingSensitivityMultiplier = 1;
  }

  return self;
}

- (void)dealloc
{
  // Removing all delegates from the splitter nils the actual delegate which prevents a crash on UIScrollView
  // deallocation.
#if !TARGET_OS_OSX // [macOS]
  [self.scrollViewDelegateSplitter removeAllDelegates];
#endif // [macOS]
}

#if TARGET_OS_OSX // [macOS
- (void)_preferredScrollerStyleDidChange:(NSNotification *)notification
{
  // Re-force overlay style when system preference changes.
  _scrollView.scrollerStyle = NSScrollerStyleOverlay;
  [_scrollView tile];
}
#endif // macOS]

#if TARGET_OS_IOS
- (void)_registerKeyboardListener
{
  // According to Apple docs, we don't need to explicitly unregister the observer, it's done automatically.
  // See the Apple documentation:
  // https://developer.apple.com/documentation/foundation/nsnotificationcenter/1413994-removeobserver?language=objc
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(_keyboardWillChangeFrame:)
                                               name:UIKeyboardWillChangeFrameNotification
                                             object:nil];
}

- (void)_keyboardWillChangeFrame:(NSNotification *)notification
{
  if (!_automaticallyAdjustKeyboardInsets) {
    return;
  }
  BOOL isHorizontal = _scrollView.contentSize.width > self.frame.size.width;
  if (isHorizontal) {
    return;
  }

  bool isInverted = [self isInverted];
  double duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];

  UIViewAnimationCurve curve =
      (UIViewAnimationCurve)[notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue];
  CGRect keyboardEndFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
  CGRect keyboardBeginFrame = [notification.userInfo[UIKeyboardFrameBeginUserInfoKey] CGRectValue];

  CGPoint absoluteViewOrigin = [self convertPoint:self.bounds.origin toView:nil];
  CGFloat scrollViewLowerY = isInverted ? absoluteViewOrigin.y : absoluteViewOrigin.y + self.bounds.size.height;

  auto *enhancedScrollView = (RCTEnhancedScrollView *)_scrollView;
  UIEdgeInsets newEdgeInsets =
      enhancedScrollView.padsContentForSafeArea ? enhancedScrollView.baseContentInset : enhancedScrollView.contentInset;
  CGFloat inset = MAX(scrollViewLowerY - keyboardEndFrame.origin.y, 0);
  const auto &props = static_cast<const ScrollViewProps &>(*_props);
  if (isInverted) {
    newEdgeInsets.top = MAX(inset, props.contentInset.top);
  } else {
    newEdgeInsets.bottom = MAX(inset, props.contentInset.bottom);
  }

  CGPoint newContentOffset = _scrollView.contentOffset;
  self.firstResponderFocus = CGRectNull;

  CGFloat contentDiff = 0;
  if ([[UIApplication sharedApplication] sendAction:@selector(reactUpdateResponderOffsetForScrollView:)
                                                 to:nil
                                               from:self
                                           forEvent:nil]) {
    if (CGRectEqualToRect(_firstResponderFocus, CGRectNull)) {
      UIView *inputAccessoryView = _firstResponderViewOutsideScrollView.inputAccessoryView;
      if (inputAccessoryView) {
        // Text input view is within the inputAccessoryView.
        contentDiff = keyboardEndFrame.origin.y - keyboardBeginFrame.origin.y;
      }
    } else {
      // Inner text field focused
      CGFloat focusEnd = CGRectGetMaxY(self.firstResponderFocus);
      if (focusEnd > keyboardEndFrame.origin.y) {
        // Text field active region is below visible area with keyboard - update diff to bring into view
        contentDiff = keyboardEndFrame.origin.y - focusEnd;
      }
    }
  }

  if (isInverted) {
    newContentOffset.y += contentDiff;
  } else {
    newContentOffset.y -= contentDiff;
  }

  if (@available(iOS 14.0, *)) {
    // On iOS when Prefer Cross-Fade Transitions is enabled, the keyboard position
    // & height is reported differently (0 instead of Y position value matching height of frame)
    // Fixes similar issue we saw with https://github.com/facebook/react-native/pull/34503
    if (UIAccessibilityPrefersCrossFadeTransitions() && keyboardEndFrame.size.height == 0) {
      newContentOffset.y = 0;
      newEdgeInsets.bottom = 0;
    }
  }

  [UIView animateWithDuration:duration
                        delay:0.0
                      options:animationOptionsWithCurve(curve)
                   animations:^{
                     ((RCTEnhancedScrollView *)self->_scrollView).baseContentInset = newEdgeInsets;
                     self->_scrollView.verticalScrollIndicatorInsets = newEdgeInsets;
                     [self scrollTo:newContentOffset.x y:newContentOffset.y animated:NO];
                   }
                   completion:nil];
}

static inline UIViewAnimationOptions animationOptionsWithCurve(UIViewAnimationCurve curve)
{
  // UIViewAnimationCurve #7 is used for keyboard and therefore private - so we can't use switch/case here.
  // source: https://stackoverflow.com/a/7327374/5281431
  RCTAssert(
      UIViewAnimationCurveLinear << 16 == UIViewAnimationOptionCurveLinear,
      @"Unexpected implementation of UIViewAnimationCurve");
  return curve << 16;
}
#endif

#if TARGET_OS_OSX // [macOS
- (void)setContentInset:(UIEdgeInsets)contentInset
{
  if (UIEdgeInsetsEqualToEdgeInsets(contentInset, _contentInset)) {
    return;
  }

  _contentInset = contentInset;
  _scrollView.contentInset = contentInset;
  _scrollView.scrollIndicatorInsets = contentInset;
}
#endif // macOS]

- (RCTGenericDelegateSplitter<id<RCTUIScrollViewDelegate>> *)scrollViewDelegateSplitter
{
  return ((RCTEnhancedScrollView *)_scrollView).delegateSplitter;
}

#pragma mark - RCTMountingTransactionObserving

- (void)mountingTransactionWillMount:(const facebook::react::MountingTransaction &)transaction
                withSurfaceTelemetry:(const facebook::react::SurfaceTelemetry &)surfaceTelemetry
{
  [self _prepareForMaintainVisibleScrollPosition];
}

- (void)mountingTransactionDidMount:(const MountingTransaction &)transaction
               withSurfaceTelemetry:(const facebook::react::SurfaceTelemetry &)surfaceTelemetry
{
  [self _remountChildren];
  [self _adjustForMaintainVisibleContentPosition];
}

#pragma mark - RCTComponentViewProtocol

+ (ComponentDescriptorProvider)componentDescriptorProvider
{
  return concreteComponentDescriptorProvider<ScrollViewComponentDescriptor>();
}

- (void)updateLayoutMetrics:(const LayoutMetrics &)layoutMetrics
           oldLayoutMetrics:(const LayoutMetrics &)oldLayoutMetrics
{
#if TARGET_OS_OSX // [macOS
  BOOL preserveHorizontalInversion =
      _isHorizontallyInverted && layoutMetrics.frame.size.width != oldLayoutMetrics.frame.size.width;
  CGFloat logicalOffsetX =
      preserveHorizontalInversion ? ([self _maxHorizontalOffset] - _scrollView.contentOffset.x) : 0;
#endif // macOS]
  [super updateLayoutMetrics:layoutMetrics oldLayoutMetrics:oldLayoutMetrics];
  if (layoutMetrics.layoutDirection != oldLayoutMetrics.layoutDirection) {
    CGAffineTransform transform = (layoutMetrics.layoutDirection == LayoutDirection::LeftToRight)
        ? CGAffineTransformIdentity
        : CGAffineTransformMakeScale(-1, 1);

    _containerView.transform = transform;
#if !TARGET_OS_OSX // [macOS]
    _scrollView.transform = transform;
#endif // [macOS]
  }
#if TARGET_OS_OSX // [macOS
  if (preserveHorizontalInversion) {
    _scrollView.contentSize = [self _containerSizeForContentSize:_contentSize];
    _scrollView.contentOffset =
        CGPointMake([self _maxHorizontalOffset] - logicalOffsetX, _scrollView.contentOffset.y);
  }
#endif // macOS]
}

#if TARGET_OS_OSX // [macOS
- (CGFloat)_maxHorizontalOffset
{
  return fmax(0.0, _scrollView.contentSize.width - _scrollView.bounds.size.width);
}

- (CGSize)_containerSizeForContentSize:(CGSize)contentSize
{
  if (_isHorizontallyInverted) {
    return CGSizeMake(fmax(contentSize.width, _scrollView.bounds.size.width), contentSize.height);
  }
  return contentSize;
}

// An inverted list gives its ScrollView scaleY(-1) (vertical) or scaleX(-1) (horizontal), as on
// iOS. Here the document view and content invert natively instead (see RCTViewComponentView's
// invertsSubviewsVertically / invertsSubviewsHorizontally), so AppKit's scrolling, hit-testing,
// pointer tracking and accessibility frames match what is drawn, and a content offset still
// counts from the list's first item.
- (void)setTransform3D:(CATransform3D)transform3D
{
  BOOL isInverted = CATransform3DEqualToTransform(transform3D, CATransform3DMakeScale(1, -1, 1));
  BOOL isHorizontallyInverted = CATransform3DEqualToTransform(transform3D, CATransform3DMakeScale(-1, 1, 1));
  [super setTransform3D:(isInverted || isHorizontallyInverted) ? CATransform3DIdentity : transform3D];
  [self applyInversion:isInverted];
  [self applyHorizontalInversion:isHorizontallyInverted];
}

- (void)applyInversion:(BOOL)isInverted
{
  if (_isInverted == isInverted) {
    return;
  }
  _isInverted = isInverted;

  CGPoint contentOffset = _scrollView.contentOffset;
  ((RCTScrollViewContainerView *)_containerView).inverted = isInverted;
  if ([_contentView isKindOfClass:[RCTViewComponentView class]]) {
    ((RCTViewComponentView *)_contentView).invertsSubviewsVertically = isInverted;
  }
  // The clip view takes in its document's flippedness when the document is set. Scroll events
  // sent while it is swapped carry offsets from part-way through, so send the settled one after.
  _scrollView.documentView = nil;
  _scrollView.documentView = _containerView;
  _scrollView.contentOffset = contentOffset;
  [self _forceDispatchNextScrollEvent];
  [self scrollViewDidScroll:_scrollView];
}

- (void)applyHorizontalInversion:(BOOL)isHorizontallyInverted
{
  if (_isHorizontallyInverted == isHorizontallyInverted) {
    return;
  }
  CGFloat currentX = _scrollView.contentOffset.x;
  CGFloat oldMaxX = [self _maxHorizontalOffset];
  _isHorizontallyInverted = isHorizontallyInverted;

  ((RCTScrollViewContainerView *)_containerView).invertsSubviewsHorizontally = isHorizontallyInverted;
  if ([_contentView isKindOfClass:[RCTViewComponentView class]]) {
    ((RCTViewComponentView *)_contentView).invertsSubviewsHorizontally = isHorizontallyInverted;
  }
  _scrollView.contentSize = [self _containerSizeForContentSize:_contentSize];
  CGFloat newMaxX = [self _maxHorizontalOffset];
  _scrollView.contentOffset = CGPointMake(
      isHorizontallyInverted ? (newMaxX - currentX) : (oldMaxX - currentX), _scrollView.contentOffset.y);
  [self _forceDispatchNextScrollEvent];
  [self scrollViewDidScroll:_scrollView];
}
#endif // macOS]

- (bool)isInverted
{
  // Look into the entry at position 2,2 to check if scaleY is applied
  return self.layer.transform.m22 == -1;
}

- (void)updateProps:(const Props::Shared &)props oldProps:(const Props::Shared &)oldProps
{
  const auto &oldScrollViewProps = static_cast<const ScrollViewProps &>(*_props);
  const auto &newScrollViewProps = static_cast<const ScrollViewProps &>(*props);

#define REMAP_PROP(reactName, localName, target)                      \
  if (oldScrollViewProps.reactName != newScrollViewProps.reactName) { \
    target.localName = newScrollViewProps.reactName;                  \
  }

#define REMAP_VIEW_PROP(reactName, localName) REMAP_PROP(reactName, localName, self)
#define MAP_VIEW_PROP(name) REMAP_VIEW_PROP(name, name)
#define REMAP_SCROLL_VIEW_PROP(reactName, localName) \
  REMAP_PROP(reactName, localName, ((RCTEnhancedScrollView *)_scrollView))
#define MAP_SCROLL_VIEW_PROP(name) REMAP_SCROLL_VIEW_PROP(name, name)

  // FIXME: Commented props are not supported yet.
  MAP_SCROLL_VIEW_PROP(alwaysBounceHorizontal);
  MAP_SCROLL_VIEW_PROP(alwaysBounceVertical);
#if !TARGET_OS_OSX // [macOS]
  MAP_SCROLL_VIEW_PROP(bounces);
  MAP_SCROLL_VIEW_PROP(bouncesZoom);
  MAP_SCROLL_VIEW_PROP(canCancelContentTouches);
#endif // [macOS]
  MAP_SCROLL_VIEW_PROP(centerContent);
  MAP_SCROLL_VIEW_PROP(horizontal);
  // MAP_SCROLL_VIEW_PROP(automaticallyAdjustContentInsets);
#if !TARGET_OS_OSX // [macOS]
  MAP_SCROLL_VIEW_PROP(decelerationRate);
  MAP_SCROLL_VIEW_PROP(directionalLockEnabled);
  MAP_SCROLL_VIEW_PROP(maximumZoomScale);
  MAP_SCROLL_VIEW_PROP(minimumZoomScale);
#endif // [macOS]
  MAP_SCROLL_VIEW_PROP(scrollEnabled);
#if !TARGET_OS_OSX && !TARGET_OS_TV // [macOS]
  MAP_SCROLL_VIEW_PROP(pagingEnabled);
  MAP_SCROLL_VIEW_PROP(pinchGestureEnabled);
  MAP_SCROLL_VIEW_PROP(scrollsToTop);
#endif // [macOS]
  MAP_SCROLL_VIEW_PROP(showsHorizontalScrollIndicator);
  MAP_SCROLL_VIEW_PROP(showsVerticalScrollIndicator);

  _automaticallyAdjustKeyboardInsets = newScrollViewProps.automaticallyAdjustKeyboardInsets;

  if (oldScrollViewProps.scrollIndicatorInsets != newScrollViewProps.scrollIndicatorInsets) {
    _scrollView.scrollIndicatorInsets = RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.scrollIndicatorInsets);
  }

  if (oldScrollViewProps.indicatorStyle != newScrollViewProps.indicatorStyle) {
#if !TARGET_OS_OSX // [macOS]
    _scrollView.indicatorStyle = RCTUIScrollViewIndicatorStyleFromProps(newScrollViewProps);
#endif // [macOS]
  }

  _endDraggingSensitivityMultiplier = newScrollViewProps.endDraggingSensitivityMultiplier;

  if (oldScrollViewProps.scrollEventThrottle != newScrollViewProps.scrollEventThrottle) {
    // Zero means "send value only once per significant logical event".
    // Prop value is in milliseconds.
    // iOS implementation uses `NSTimeInterval` (in seconds).
    CGFloat throttleInSeconds = newScrollViewProps.scrollEventThrottle / 1000.0;
    CGFloat msPerFrame = 1.0 / 60.0;
    if (throttleInSeconds < 0) {
      _scrollEventThrottle = INFINITY;
    } else if (throttleInSeconds <= msPerFrame) {
      _scrollEventThrottle = 0;
    } else {
      _scrollEventThrottle = throttleInSeconds;
    }
  }

  // Overflow prop
  if (oldScrollViewProps.getClipsContentToBounds() != newScrollViewProps.getClipsContentToBounds()) {
    _scrollView.clipsToBounds = newScrollViewProps.getClipsContentToBounds();
  }

  MAP_SCROLL_VIEW_PROP(zoomScale);

  // When disabling centerContent, reset inset to prop value
  // (enabling is handled automatically by the setCenterContent: setter)
  if (oldScrollViewProps.centerContent && !newScrollViewProps.centerContent) {
#if !TARGET_OS_OSX // [macOS]
    ((RCTEnhancedScrollView *)_scrollView).baseContentInset =
        RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.contentInset);
#else // [macOS
    self.contentInset = RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.contentInset);
#endif // macOS]
  }

  // Only apply contentInset from props if centerContent is disabled
  // When centerContent is enabled, the inset is calculated by centerContentIfNeeded
  if (oldScrollViewProps.contentInset != newScrollViewProps.contentInset && !newScrollViewProps.centerContent) {
#if !TARGET_OS_OSX // [macOS]
    ((RCTEnhancedScrollView *)_scrollView).baseContentInset =
        RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.contentInset);
#else // [macOS
    self.contentInset = RCTUIEdgeInsetsFromEdgeInsets(newScrollViewProps.contentInset);
#endif // macOS]
  }
  if (oldScrollViewProps.contentOffset != newScrollViewProps.contentOffset) {
    _scrollView.contentOffset = RCTCGPointFromPoint(newScrollViewProps.contentOffset);
  }

  // RCTEnhancedScrollView specific props

  auto *scrollView = (RCTEnhancedScrollView *)_scrollView;
  if (oldScrollViewProps.snapToAlignment != newScrollViewProps.snapToAlignment) {
    scrollView.snapToAlignment =
        RCTNSStringFromString(toString(newScrollViewProps.snapToAlignment.value_or(ScrollViewSnapToAlignment::Start)));
  }

  scrollView.snapToStart = newScrollViewProps.snapToStart;
  scrollView.snapToEnd = newScrollViewProps.snapToEnd;

  if (oldScrollViewProps.snapToOffsets != newScrollViewProps.snapToOffsets) {
    NSMutableArray<NSNumber *> *snapToOffsets = [NSMutableArray array];
    for (const auto &snapToOffset : newScrollViewProps.snapToOffsets) {
      [snapToOffsets addObject:[NSNumber numberWithFloat:snapToOffset]];
    }
    scrollView.snapToOffsets = snapToOffsets;
  }

#if !TARGET_OS_OSX // [macOS]
  if (oldScrollViewProps.automaticallyAdjustsScrollIndicatorInsets !=
      newScrollViewProps.automaticallyAdjustsScrollIndicatorInsets) {
    scrollView.automaticallyAdjustsScrollIndicatorInsets = newScrollViewProps.automaticallyAdjustsScrollIndicatorInsets;
  }

  if ((oldScrollViewProps.contentInsetAdjustmentBehavior != newScrollViewProps.contentInsetAdjustmentBehavior) ||
      _shouldUpdateContentInsetAdjustmentBehavior) {
    const auto contentInsetAdjustmentBehavior = newScrollViewProps.contentInsetAdjustmentBehavior;
    if (contentInsetAdjustmentBehavior == ContentInsetAdjustmentBehavior::Never) {
      scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    } else if (contentInsetAdjustmentBehavior == ContentInsetAdjustmentBehavior::Automatic) {
      scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAutomatic;
    } else if (contentInsetAdjustmentBehavior == ContentInsetAdjustmentBehavior::ScrollableAxes) {
      scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentScrollableAxes;
    } else if (contentInsetAdjustmentBehavior == ContentInsetAdjustmentBehavior::Always) {
      scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways;
    }
    _shouldUpdateContentInsetAdjustmentBehavior = NO;
  }
  scrollView.padsContentForSafeArea = newScrollViewProps.padsContentForSafeArea;
#endif // [macOS]

  MAP_SCROLL_VIEW_PROP(disableIntervalMomentum);
  MAP_SCROLL_VIEW_PROP(snapToInterval);

  if (oldScrollViewProps.keyboardDismissMode != newScrollViewProps.keyboardDismissMode) {
#if TARGET_OS_IOS // [macOS] [visionOS]
    scrollView.keyboardDismissMode = RCTUIKeyboardDismissModeFromProps(newScrollViewProps);
#endif // [macOS] [visionOS]
  }

  [super updateProps:props oldProps:oldProps];

  // Must run after `super updateProps:` so it is based on the latest calculated view.
  ((RCTEnhancedScrollView *)_scrollView).inverted = [self isInverted];
}

- (void)updateState:(const State::Shared &)state oldState:(const State::Shared &)oldState
{
  assert(std::dynamic_pointer_cast<const ScrollViewShadowNode::ConcreteState>(state));
  _state = std::static_pointer_cast<const ScrollViewShadowNode::ConcreteState>(state);
  auto &data = _state->getData();

  auto contentOffset = RCTCGPointFromPoint(data.contentOffset);
  if (!oldState && !CGPointEqualToPoint(contentOffset, CGPointZero)) {
    /*
     * When <ScrollView /> is suspended, it is removed from view hierarchy and its offset is stored in
     * state. We want to restore this offset from the state but it must be snapped to be within UIScrollView's
     * content to remove any overscroll.
     *
     * This can happen, for example, with pull to refresh. The UIScrollView will be overscrolled into negative offset.
     * If the offset is not adjusted to be within the content area, it leads to a gap and UIScrollView does not adjust
     * its offset until user scrolls.
     */

    // Adjusting overscroll on the top.
    contentOffset.y = fmax(contentOffset.y, -_scrollView.contentInset.top);

    // Adjusting overscroll on the left.
    contentOffset.x = fmax(contentOffset.x, -_scrollView.contentInset.left);

    // TODO: T190695447 - Protect against over scroll on the bottom and right as well.
    // This is not easily done because we need to flip the order of method calls for
    // ShadowViewMutation::Insert. updateLayout must come before updateState.

#if TARGET_OS_OSX // [macOS
    if (_isHorizontallyInverted) {
      contentOffset.x = [self _maxHorizontalOffset] - contentOffset.x;
    }
#endif // macOS]
    _scrollView.contentOffset = contentOffset;
  }

  CGSize contentSize = RCTCGSizeFromSize(data.getContentSize());

  if (CGSizeEqualToSize(_contentSize, contentSize)) {
    return;
  }

#if !TARGET_OS_OSX // [macOS]
  _contentSize = contentSize;
  _containerView.frame = CGRect{RCTCGPointFromPoint(data.contentBoundingRect.origin), contentSize};

  [self _preserveContentOffsetIfNeededWithBlock:^{
    self->_scrollView.contentSize = contentSize;
  }];
#else // [macOS
  CGFloat logicalOffsetX = _isHorizontallyInverted ? ([self _maxHorizontalOffset] - _scrollView.contentOffset.x) : 0;
  _contentSize = contentSize;
  CGSize containerSize = [self _containerSizeForContentSize:contentSize];
  _containerView.frame = CGRect{RCTCGPointFromPoint(data.contentBoundingRect.origin), containerSize};

  [self _preserveContentOffsetIfNeededWithBlock:^{
    self->_scrollView.contentSize = containerSize;
  }];

  if (_isHorizontallyInverted) {
    _scrollView.contentOffset =
        CGPointMake([self _maxHorizontalOffset] - logicalOffsetX, _scrollView.contentOffset.y);
  }
#endif // macOS]
}

- (RCTPlatformView *)betterHitTest:(CGPoint)point withEvent:(UIEvent *)event // [macOS]
{
  // This is the same algorithm as in the RCTViewComponentView with the exception of
  // skipping the immediate child (_containerView) and checking grandchildren instead.
  // This prevents issues with touches outside of _containerView being ignored even
  // if they are within the bounds of the _containerView's children.

#if !TARGET_OS_OSX // [macOS]
  if (!self.userInteractionEnabled || self.hidden || self.alpha < 0.01) {
#else // [macOS
    if (!self.userInteractionEnabled || self.hidden || self.alphaValue < 0.01  ) {
#endif // macOS]
      return nil;
    }

  BOOL isPointInside = [self pointInside:point withEvent:event];

  BOOL clipsToBounds = _containerView.clipsToBounds;

  clipsToBounds = clipsToBounds || _layoutMetrics.overflowInset == EdgeInsets{};

  if (clipsToBounds && !isPointInside) {
    return nil;
  }

#if TARGET_OS_OSX // [macOS
  // Check scrollbars before content subviews — scrollers are NSScrollView children,
  // not documentView children, so full-width content would swallow their clicks.
  if (isPointInside) {
    NSPoint scrollViewPoint = [_scrollView convertPoint:point fromView:self];
    NSView *scrollViewHit = [_scrollView hitTest:scrollViewPoint];
    if ([scrollViewHit isKindOfClass:[NSScroller class]]) {
      return (RCTPlatformView *)scrollViewHit;
    }
  }
#endif // macOS]

  for (RCTPlatformView *subview in [_containerView.subviews reverseObjectEnumerator]) { // [macOS]
    RCTPlatformView *hitView = RCTUIViewHitTestWithEvent(subview, point, self, event); // [macOS]
    if (hitView) {
      return hitView;
    }
  }

  return isPointInside ? _scrollView : nil;
}

/*
 * Disables programmatical changing of ScrollView's `contentOffset` if a touch gesture is in progress.
 */
- (void)_preserveContentOffsetIfNeededWithBlock:(void (^)())block
{
  if (!block) {
    return;
  }

  if (!_isUserTriggeredScrolling) {
    return block();
  }

  [((RCTEnhancedScrollView *)_scrollView) preserveContentOffsetWithBlock:block];
}

- (void)mountChildComponentView:(RCTUIView<RCTComponentViewProtocol> *)childComponentView index:(NSInteger)index // [macOS]
{
  [_containerView insertSubview:childComponentView atIndex:index];
  if (![childComponentView conformsToProtocol:@protocol(RCTCustomPullToRefreshViewProtocol)]) {
    _contentView = childComponentView;
#if TARGET_OS_OSX // [macOS
    if ([childComponentView isKindOfClass:[RCTViewComponentView class]]) {
      ((RCTViewComponentView *)childComponentView).invertsSubviewsVertically = _isInverted;
      ((RCTViewComponentView *)childComponentView).invertsSubviewsHorizontally = _isHorizontallyInverted;
    }
#endif // macOS]
  }
}

- (void)unmountChildComponentView:(RCTUIView<RCTComponentViewProtocol> *)childComponentView index:(NSInteger)index // [macOS]
{
#if TARGET_OS_OSX // [macOS
  if ([childComponentView isKindOfClass:[RCTViewComponentView class]]) {
    ((RCTViewComponentView *)childComponentView).invertsSubviewsVertically = NO;
    ((RCTViewComponentView *)childComponentView).invertsSubviewsHorizontally = NO;
  }
#endif // macOS]
  [childComponentView removeFromSuperview];
  if (![childComponentView conformsToProtocol:@protocol(RCTCustomPullToRefreshViewProtocol)] &&
      _contentView == childComponentView) {
    _contentView = nil;
  }
}

/*
 * Returns whether or not the scroll view interaction should be blocked because
 * JavaScript was found to be the responder.
 */
- (BOOL)_shouldDisableScrollInteraction
{
  RCTUIView *ancestorView = (RCTUIView *)self.superview;  // [macOS]

  while (ancestorView) {
    if ([ancestorView respondsToSelector:@selector(isJSResponder)]) {
      BOOL isJSResponder = ((RCTUIView<RCTComponentViewProtocol> *)ancestorView).isJSResponder; // [macOS]
      if (isJSResponder) {
        return YES;
      }
    }

    ancestorView = (RCTUIView *)ancestorView.superview; // [macOS]
  }

  return NO;
}

- (ScrollViewEventEmitter::Metrics)_scrollViewMetrics
{
  auto metrics = ScrollViewEventEmitter::Metrics{};
  metrics.contentSize = RCTSizeFromCGSize(_scrollView.contentSize);
#if TARGET_OS_OSX // [macOS
  if (_isHorizontallyInverted) {
    metrics.contentSize = RCTSizeFromCGSize(_contentSize);
  }
#endif // macOS]
  metrics.contentOffset = RCTPointFromCGPoint(_scrollView.contentOffset);
  auto *scrollView = (RCTEnhancedScrollView *)_scrollView;
  metrics.contentInset = RCTEdgeInsetsFromUIEdgeInsets(
      scrollView.padsContentForSafeArea ? scrollView.baseContentInset : scrollView.contentInset);
  metrics.containerSize = RCTSizeFromCGSize(_scrollView.bounds.size);
  metrics.zoomScale = _scrollView.zoomScale;
  metrics.timestamp = CACurrentMediaTime();
  metrics.responderIgnoreScroll = !_isUserTriggeredScrolling;

#if !TARGET_OS_OSX // [macOS]
  if (_layoutMetrics.layoutDirection == LayoutDirection::RightToLeft) {
    metrics.contentOffset.x = metrics.contentSize.width - metrics.containerSize.width - metrics.contentOffset.x;
  }
#else // [macOS
  if ((_layoutMetrics.layoutDirection == LayoutDirection::RightToLeft) != _isHorizontallyInverted) {
    metrics.contentOffset.x = [self _maxHorizontalOffset] - metrics.contentOffset.x;
  }
#endif // macOS]

  return metrics;
}

- (ScrollViewEventEmitter::EndDragMetrics)_scrollViewMetricsWithVelocity:(CGPoint)velocity
                                                  andTargetContentOffset:(CGPoint)targetContentOffset
{
  ScrollViewEventEmitter::EndDragMetrics metrics = [self _scrollViewMetrics];
  metrics.targetContentOffset.x = targetContentOffset.x;
  metrics.targetContentOffset.y = targetContentOffset.y;
  metrics.velocity.x = velocity.x;
  metrics.velocity.y = velocity.y;
  return metrics;
}

/**
 * When use of accessibility APIs is detected, view culling is disabled to make accessibility work correctly.
 */
- (void)_disableViewCullingIfNecessary
{
  if (!_isAccessibilityAPIUsed) {
    _isAccessibilityAPIUsed = YES;
    [self _updateStateWithContentOffset];
  }
}

#if !TARGET_OS_OSX // [macOS]
- (NSInteger)accessibilityElementCount
{
  // From empirical testing, method `accessibilityElementCount` is called lazily only
  // when accessibility is used.
  // Why we don't use UIAccessibilitySwitchControlStatusDidChangeNotification and
  // UIAccessibilityVoiceOverStatusDidChangeNotification? The notifications are not called when using Accessibility
  // Inspector. We anticipate developers will want to debug accessbility with Accessibility Inspector and don't want to
  // break that developer workflow with view culling. Therefore, we are using API use detection to disable view culling
  // instead of the notifications.
  [self _disableViewCullingIfNecessary];
  return [super accessibilityElementCount];
}

- (NSArray<id<UIFocusItem>> *)focusItemsInRect:(CGRect)rect
{
  // From empirical testing, method `focusItemsInRect:` is called lazily only
  // when keyboard navigation is used.
  [self _disableViewCullingIfNecessary];
  return [super focusItemsInRect:rect];
}
#else // [macOS
- (NSArray *)accessibilityChildren
{
  // macOS equivalent of accessibilityElementCount: VoiceOver calls accessibilityChildren
  // to enumerate child elements. Detecting this API use allows us to disable view culling
  // when Accessibility Inspector or VoiceOver is active.
  [self _disableViewCullingIfNecessary];
  return [super accessibilityChildren];
}

- (id)accessibilityHitTest:(NSPoint)point
{
  // macOS equivalent of focusItemsInRect: VoiceOver calls accessibilityHitTest:
  // when navigating spatially.
  [self _disableViewCullingIfNecessary];
  return [super accessibilityHitTest:point];
}
#endif // macOS]

- (void)_updateStateWithContentOffset
{
  if (!_state) {
    return;
  }

  BOOL enableImmediateUpdateModeForContentOffsetChanges =
      ReactNativeFeatureFlags::enableImmediateUpdateModeForContentOffsetChanges();

  _avoidAdjustmentForMaintainVisibleContentPosition = enableImmediateUpdateModeForContentOffsetChanges;

  auto contentOffset = RCTPointFromCGPoint(_scrollView.contentOffset);
#if TARGET_OS_OSX // [macOS
  if (_isHorizontallyInverted) {
    contentOffset.x = [self _maxHorizontalOffset] - contentOffset.x;
  }
#endif // macOS]
  BOOL isAccessibilityAPIUsed = _isAccessibilityAPIUsed;
  _state->updateState(
      [contentOffset, isAccessibilityAPIUsed](
          const ScrollViewShadowNode::ConcreteState::Data &oldData) -> ScrollViewShadowNode::ConcreteState::SharedData {
        if (oldData.contentOffset == contentOffset && oldData.disableViewCulling == isAccessibilityAPIUsed) {
          // avoid doing a state update if content offset and use of accessibility didn't change.
          return nullptr;
        }
        auto newData = oldData;
        newData.contentOffset = contentOffset;
#if !TARGET_OS_OSX // [macOS]
        newData.disableViewCulling =
            UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning() || isAccessibilityAPIUsed;
#else // [macOS
        newData.disableViewCulling = [[NSWorkspace sharedWorkspace] isVoiceOverEnabled] || isAccessibilityAPIUsed;
#endif // macOS]
        return std::make_shared<const ScrollViewShadowNode::ConcreteState::Data>(newData);
      },
      enableImmediateUpdateModeForContentOffsetChanges ? EventQueue::UpdateMode::unstable_Immediate
                                                       : EventQueue::UpdateMode::Asynchronous);

  _avoidAdjustmentForMaintainVisibleContentPosition = NO;
}

- (void)prepareForRecycle
{
  [super prepareForRecycle];
  // Must invalidate state before setting contentOffset on ScrollView.
  // Otherwise the state will be propagated to shadow tree.
  _state.reset();

  const auto &props = static_cast<const ScrollViewProps &>(*_props);
  // Reset zoom scale to default. This must happen before resetting contentOffset:
  // in RTL the mirroring transform makes UIKit report zoomScale == -1, and changing
  // it to 1 makes UIKit move contentOffset.
  _scrollView.zoomScale = 1.0;
  _scrollView.contentOffset = RCTCGPointFromPoint(props.contentOffset);
  // Invalidate cached content size so that updateState: recalculates the
  // container frame after zoomScale reset (which may have mutated it in RTL).
  _contentSize = CGSizeZero;
  ((RCTEnhancedScrollView *)_scrollView).baseContentInset = RCTUIEdgeInsetsFromEdgeInsets(props.contentInset);
  // We set the default behavior to "never" so that iOS
  // doesn't do weird things to UIScrollView insets automatically
  // and keeps it as an opt-in behavior.
#if !TARGET_OS_OSX // [macOS]
  _scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  ((RCTEnhancedScrollView *)_scrollView).padsContentForSafeArea = NO;
#endif // [macOS]
  _shouldUpdateContentInsetAdjustmentBehavior = YES;
  _automaticallyAdjustKeyboardInsets = NO;
  _isUserTriggeredScrolling = NO;
  CGRect oldFrame = self.frame;
  self.frame = CGRectZero;
  self.frame = oldFrame;
  _contentView = nil;
  _prevFirstVisibleFrame = CGRectZero;
  _firstVisibleView = nil;
  _firstVisibleViewTag = 0;
  _virtualViewContainerState = nil;
}

#if TARGET_OS_OSX // [macOS
#pragma mark - NSScrollView scroll notification

- (void)scrollViewDocumentViewBoundsDidChange:(__unused NSNotification *)notification
{
  RCTEnhancedScrollView *scrollView = _scrollView;

  if (scrollView.centerContent) {
    // Update content centering through contentOffset setter
    [scrollView setContentOffset:scrollView.contentOffset];
  }

  [self scrollViewDidScroll:scrollView];
}
#endif // macOS]

#pragma mark - UIScrollViewDelegate

#if !TARGET_OS_OSX // [macOS]
- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)targetContentOffset
{
  if (fabs(_endDraggingSensitivityMultiplier - 1) > 0.0001f) {
    if (targetContentOffset->y > 0) {
      const CGFloat travel = targetContentOffset->y - scrollView.contentOffset.y;
      targetContentOffset->y = scrollView.contentOffset.y + travel * _endDraggingSensitivityMultiplier;
    }
  }

  if (!_eventEmitter) {
    return;
  }

  auto metrics = [self _scrollViewMetricsWithVelocity:velocity andTargetContentOffset:*targetContentOffset];

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollEndDrag(metrics);
}

- (BOOL)touchesShouldCancelInContentView:(__unused RCTPlatformView *)view // [macOS]
{
  // Historically, `UIScrollView`s in React Native do not cancel touches
  // started on `UIControl`-based views (as normal iOS `UIScrollView`s do).
  return ![self _shouldDisableScrollInteraction];
}
#endif // [macOS]

- (void)scrollViewDidScroll:(RCTUIScrollView *)scrollView // [macOS]
{
  auto scrollMetrics = [self _scrollViewMetrics];

  [self _updateStateWithContentOffset];

  NSTimeInterval now = CACurrentMediaTime();
  if ((_lastScrollEventDispatchTime == 0) || (now - _lastScrollEventDispatchTime > _scrollEventThrottle)) {
    _lastScrollEventDispatchTime = now;
    if (_eventEmitter) {
      static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScroll(scrollMetrics);
    }

    RCTSendScrollEventForNativeAnimations_DEPRECATED(scrollView, self.tag, kOnScrollEvent);
  }

  [self _remountChildrenIfNeeded];
}

- (void)scrollViewDidZoom:(RCTUIScrollView *)scrollView // [macOS]
{
  [self scrollViewDidScroll:scrollView];
}

- (BOOL)scrollViewShouldScrollToTop:(RCTUIScrollView *)scrollView // [macOS]
{
  _isUserTriggeredScrolling = YES;
  return YES;
}

- (void)scrollViewDidScrollToTop:(RCTUIScrollView *)scrollView // [macOS]
{
  if (!_eventEmitter) {
    return;
  }

  _isUserTriggeredScrolling = NO;
  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollToTop([self _scrollViewMetrics]);
  [self _updateStateWithContentOffset];
}

- (void)scrollViewWillBeginDragging:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollBeginDrag([self _scrollViewMetrics]);
  _isUserTriggeredScrolling = YES;
}

- (void)scrollViewDidEndDragging:(RCTUIScrollView *)scrollView willDecelerate:(BOOL)decelerate // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  [self _updateStateWithContentOffset];

  if (!decelerate) {
    // ScrollView will not decelerate and `scrollViewDidEndDecelerating` will not be called.
    // `_isUserTriggeredScrolling` must be set to NO here.
    _isUserTriggeredScrolling = NO;
    RCTSendScrollEventForNativeAnimations_DEPRECATED(scrollView, self.tag, kOnScrollEndEvent);
  }
}

- (void)scrollViewWillBeginDecelerating:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onMomentumScrollBegin([self _scrollViewMetrics]);
}

- (void)scrollViewDidEndDecelerating:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onMomentumScrollEnd([self _scrollViewMetrics]);
  [self _updateStateWithContentOffset];
  _isUserTriggeredScrolling = NO;

  RCTSendScrollEventForNativeAnimations_DEPRECATED(scrollView, self.tag, kOnScrollEndEvent);
}

- (void)scrollViewDidEndScrollingAnimation:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _handleFinishedScrolling:scrollView];
}

#if !TARGET_OS_OSX // [macOS]
- (void)didMoveToWindow
{
  [super didMoveToWindow];
#else // [macOS
- (void)viewDidMoveToWindow // [macOS]
{
  [super viewDidMoveToWindow];
#endif // macOS]

#if TARGET_OS_OSX // [macOS
  NSNotificationCenter *defaultCenter = [NSNotificationCenter defaultCenter];
  if (self.window == nil) {
    // Unregister scrollview's clipview bounds change notifications
    [defaultCenter removeObserver:self
                             name:NSViewBoundsDidChangeNotification
                           object:_scrollView.contentView];
    [defaultCenter removeObserver:self
                             name:NSPreferredScrollerStyleDidChangeNotification
                           object:nil];
  } else {
    // Register for scrollview's clipview bounds change notifications so we can track scrolling
    [defaultCenter addObserver:self
                      selector:@selector(scrollViewDocumentViewBoundsDidChange:)
                          name:NSViewBoundsDidChangeNotification
                        object:_scrollView.contentView]; // NSClipView
    [defaultCenter addObserver:self
                      selector:@selector(_preferredScrollerStyleDidChange:)
                          name:NSPreferredScrollerStyleDidChangeNotification
                        object:nil];
  }
#endif // macOS]

  if (!self.window) {
    // The view is being removed, ensure that the scroll end event is dispatched
    [self _handleScrollEndIfNeeded];
  }
}

- (void)_handleScrollEndIfNeeded
{
#if !TARGET_OS_OSX // [macOS]
  if (_scrollView.isDecelerating || !_scrollView.isTracking) {
    if (!_eventEmitter) {
      return;
    }
    static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onMomentumScrollEnd([self _scrollViewMetrics]);

    [self _updateStateWithContentOffset];
    _isUserTriggeredScrolling = NO;
  }
#endif // [macOS]
}

- (void)_handleFinishedScrolling:(RCTUIScrollView *)scrollView // [macOS]
{
  [self _forceDispatchNextScrollEvent];
  [self scrollViewDidScroll:scrollView];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onMomentumScrollEnd([self _scrollViewMetrics]);
  [self _updateStateWithContentOffset];
}

- (void)scrollViewWillBeginZooming:(RCTUIScrollView *)scrollView withView:(nullable RCTUIView *)view // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollBeginDrag([self _scrollViewMetrics]);
}

- (void)scrollViewDidEndZooming:(RCTUIScrollView *)scrollView withView:(nullable RCTUIView *)view atScale:(CGFloat)scale // [macOS]
{
  [self _forceDispatchNextScrollEvent];

  if (!_eventEmitter) {
    return;
  }

  auto metrics = [self _scrollViewMetricsWithVelocity:{} andTargetContentOffset:{}];
  static_cast<const ScrollViewEventEmitter &>(*_eventEmitter).onScrollEndDrag(metrics);

  [self _updateStateWithContentOffset];
}

- (RCTPlatformView *)viewForZoomingInScrollView:(__unused RCTUIScrollView *)scrollView // [macOS]
{
  return _containerView;
}

#pragma mark -

- (void)_forceDispatchNextScrollEvent
{
  _lastScrollEventDispatchTime = 0;
}

#pragma mark - Native commands

- (void)handleCommand:(const NSString *)commandName args:(const NSArray *)args
{
  RCTScrollViewHandleCommand(self, commandName, args);
}

- (void)flashScrollIndicators
{
#if !TARGET_OS_OSX // [macOS]
  [_scrollView flashScrollIndicators];
#else // [macOS
  [(RCTEnhancedScrollView *)_scrollView flashScrollers];
#endif // macOS]
}

- (void)scrollTo:(double)x y:(double)y animated:(BOOL)animated
{
  CGPoint offset = CGPointMake(x, y);
  CGRect maxRect = CGRectMake(
      fmin(-_scrollView.contentInset.left, 0),
      fmin(-_scrollView.contentInset.top, 0),
      fmax(
          _scrollView.contentSize.width - _scrollView.bounds.size.width + _scrollView.contentInset.right +
              fmax(_scrollView.contentInset.left, 0),
          0.01),
      fmax(
          _scrollView.contentSize.height - _scrollView.bounds.size.height + _scrollView.contentInset.bottom +
              fmax(_scrollView.contentInset.top, 0),
          0.01)); // Make width and height greater than 0

  const auto &props = static_cast<const ScrollViewProps &>(*_props);
  if (!CGRectContainsPoint(maxRect, offset) && !props.scrollToOverflowEnabled) {
    CGFloat localX = fmax(offset.x, CGRectGetMinX(maxRect));
    localX = fmin(localX, CGRectGetMaxX(maxRect));
    CGFloat localY = fmax(offset.y, CGRectGetMinY(maxRect));
    localY = fmin(localY, CGRectGetMaxY(maxRect));
    offset = CGPointMake(localX, localY);
  }

  [self scrollToOffset:offset animated:animated];
}

- (void)scrollToEnd:(BOOL)animated
{
  BOOL isHorizontal = _scrollView.contentSize.width > self.frame.size.width;
  CGPoint offset;
  if (isHorizontal) {
    CGFloat offsetX = _scrollView.contentSize.width - _scrollView.bounds.size.width + _scrollView.contentInset.right;
    offset = CGPointMake(fmax(offsetX, 0), 0);
  } else {
    CGFloat offsetY = _scrollView.contentSize.height - _scrollView.bounds.size.height + _scrollView.contentInset.bottom;
    offset = CGPointMake(0, fmax(offsetY, 0));
  }

  [self scrollToOffset:offset animated:animated];
}

#pragma mark - Child views mounting

- (void)updateClippedSubviewsWithClipRect:(CGRect)clipRect relativeToView:(RCTUIView *)clipView // [macOS]
{
  // Do nothing. ScrollView manages its subview clipping individually in `_remountChildren`.
}

- (void)_remountChildrenIfNeeded
{
  if (ReactNativeFeatureFlags::enableViewCulling()) {
    return;
  }

  CGPoint contentOffset = _scrollView.contentOffset;

  if (std::abs(_contentOffsetWhenClipped.x - contentOffset.x) < kClippingLeeway &&
      std::abs(_contentOffsetWhenClipped.y - contentOffset.y) < kClippingLeeway) {
    return;
  }

  _contentOffsetWhenClipped = contentOffset;

  [self _remountChildren];
}

- (void)_remountChildren
{
#if !TARGET_OS_OSX // [macOS]
  if (ReactNativeFeatureFlags::enableViewCulling()) {
    return;
  }

  [_scrollView updateClippedSubviewsWithClipRect:CGRectInset(_scrollView.bounds, -kClippingLeeway, -kClippingLeeway)
                                  relativeToView:_scrollView];
#endif // [macOS]
}

#pragma mark - RCTScrollableProtocol

- (CGSize)contentSize
{
  return _contentSize;
}

- (void)scrollToOffset:(CGPoint)offset
{
  [self scrollToOffset:offset animated:YES];
}

- (void)scrollToOffset:(CGPoint)offset animated:(BOOL)animated
{
#if !TARGET_OS_OSX // [macOS]
  if (_layoutMetrics.layoutDirection == LayoutDirection::RightToLeft) {
    // Adjusting offset.x in right to left layout direction.
    offset.x = self.contentSize.width - _scrollView.frame.size.width - offset.x;
  }
#else // [macOS
  if ((_layoutMetrics.layoutDirection == LayoutDirection::RightToLeft) != _isHorizontallyInverted) {
    offset.x = [self _maxHorizontalOffset] - offset.x;
  }
#endif // macOS]

  if (CGPointEqualToPoint(_scrollView.contentOffset, offset)) {
    return;
  }

  [self _forceDispatchNextScrollEvent];

#if !TARGET_OS_OSX // [macOS]
  [_scrollView setContentOffset:offset animated:animated];
#else // [macOS
  [(RCTEnhancedScrollView *)_scrollView setContentOffset:offset animated:animated];
#endif // macOS]

  if (!animated) {
    // When not animated, the expected workflow in ``scrollViewDidEndScrollingAnimation`` after scrolling is not going
    // to get triggered. We will need to manually execute here.
    [self _handleFinishedScrolling:_scrollView];
  }
}

- (void)zoomToRect:(CGRect)rect animated:(BOOL)animated
{
#if !TARGET_OS_OSX // [macOS]
  [_scrollView zoomToRect:rect animated:animated];
#else // [macOS
  [(RCTEnhancedScrollView *)_scrollView zoomToRect:rect animated:animated];
#endif // macOS]
}

- (void)addScrollListener:(NSObject<RCTUIScrollViewDelegate> *)scrollListener // [macOS]
{
  [self.scrollViewDelegateSplitter addDelegate:scrollListener];
}

- (void)removeScrollListener:(NSObject<RCTUIScrollViewDelegate> *)scrollListener // [macOS]
{
  [self.scrollViewDelegateSplitter removeDelegate:scrollListener];
}

#pragma mark - Maintain visible content position

- (void)_prepareForMaintainVisibleScrollPosition
{
  const auto &props = static_cast<const ScrollViewProps &>(*_props);
  if (!props.maintainVisibleContentPosition || _avoidAdjustmentForMaintainVisibleContentPosition) {
    return;
  }

  BOOL horizontal = _scrollView.contentSize.width > self.frame.size.width;
  int minIndex = props.maintainVisibleContentPosition.value().minIndexForVisible;
  NSArray<RCTPlatformView *> *subviews = // [macOS]
      minIndex > 0 ? [self _sortedContentSubviewsWithHorizontal:horizontal] : _contentView.subviews;
  if ((NSUInteger)minIndex >= subviews.count) {
    return;
  }

  CGFloat currentScroll = horizontal ? _scrollView.contentOffset.x : _scrollView.contentOffset.y;
  RCTPlatformView *firstVisibleView = nil; // [macOS]
  // We cannot assume that the views will be in position order because of things like z-index
  // which will change the order of views in their parent. This means we need to iterate through
  // the full children array and find the view with the smallest position that is bigger than
  // the scroll position.
  CGFloat firstVisibleViewPosition = CGFLOAT_MAX;
  for (NSUInteger index = minIndex; index < subviews.count; ++index) {
    RCTPlatformView *subview = subviews[index]; // [macOS]

    // Compute the position of the end of the child
    CGFloat position = horizontal ? subview.frame.origin.x + subview.frame.size.width
                                  : subview.frame.origin.y + subview.frame.size.height;

    // If we encounter a zero-sized view as the first subview, assume it's the anchor without
    // checking anything else.
    //
    // This is the easiest way to accommodate LegendList without introducing new APIs. LegendList
    // renders a zero-sized, absolutely positioned `ScrollAdjust` view as the first child of the
    // scroll content. It sits at a large biased offset and moves by the amount the list wants
    // the scroll position adjusted. Because its end position is past every other child, the
    // smallest-end scan below would otherwise pick a stationary sibling and skip the adjustment.
    // See:
    // https://github.com/react/react-native/pull/57959#issuecomment-6341492122
    // https://github.com/LegendApp/legend-list/blob/v3.7.0/src/components/ScrollAdjust.native.tsx#L15-L24
    // https://github.com/LegendApp/legend-list/blob/v3.7.0/src/components/ListComponent.tsx#L246-L257
    if (index == (NSUInteger)minIndex && CGSizeEqualToSize(subview.frame.size, CGSizeZero) &&
        position > currentScroll) {
      firstVisibleView = subview;
      break;
    }

    // If the child is partially visible or this is the last child, select it as the anchor.
    if ((position > currentScroll && position < firstVisibleViewPosition) ||
        (firstVisibleView == nil && index == subviews.count - 1)) {
      firstVisibleView = subview;
      firstVisibleViewPosition = position;
    }
  }

  if (firstVisibleView == nil) {
    return;
  }

  _prevFirstVisibleFrame = firstVisibleView.frame;
  _firstVisibleView = firstVisibleView;
  _firstVisibleViewTag = firstVisibleView.tag;
}

/// Returns scroll content subviews sorted by layout position along the scroll axis.
///
/// Call this only when minIndexForVisible > 0. In those cases, we need to skip in-order items, and
/// sorting allows us to do that.
- (NSArray<UIView *> *)_sortedContentSubviewsWithHorizontal:(BOOL)horizontal
{
  NSArray<UIView *> *subviews = _contentView.subviews;
  return [subviews sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
    CGFloat offsetA = horizontal ? CGRectGetMinX(a.frame) : CGRectGetMinY(a.frame);
    CGFloat offsetB = horizontal ? CGRectGetMinX(b.frame) : CGRectGetMinY(b.frame);
    if (offsetA != offsetB) {
      return offsetA < offsetB ? NSOrderedAscending : NSOrderedDescending;
    }
    // Stable ordering for ties.
    return [@([subviews indexOfObject:a]) compare:@([subviews indexOfObject:b])];
  }];
}

- (void)_adjustForMaintainVisibleContentPosition
{
  const auto &props = static_cast<const ScrollViewProps &>(*_props);
  if (!props.maintainVisibleContentPosition || _avoidAdjustmentForMaintainVisibleContentPosition) {
    return;
  }

  // Abort if no first visible view (e.g., list was empty during mount)
  if (!_firstVisibleView) {
    return;
  }

  // Abort if the first visible view has been recycled for a different item.
  // The tag was captured in _prepareForMaintainVisibleScrollPosition (before
  // mounting), and RCTComponentViewRegistry assigns new tags during dequeue
  // (mounting) and resets them to 0 during enqueue (unmounting). When items
  // are removed and re-added, recycled views get new tags based on their
  // position, so the view at position 0 may have a different tag than before.
  // If the tag changed, we bail out to avoid applying the MVCP delta to the
  // wrong view, which would produce incorrect scroll offsets.
  if (_firstVisibleView.tag != _firstVisibleViewTag) {
    return;
  }

  // Abort if the first visible view was deleted during mount (not recycled)
  // This prevents MVCP from applying a delta after scrollToOffset(0) during reset/clear
  if (_firstVisibleView.superview != _contentView) {
    return;
  }

  std::optional<int> autoscrollThreshold = props.maintainVisibleContentPosition.value().autoscrollToTopThreshold;
  BOOL horizontal = _scrollView.contentSize.width > self.frame.size.width;
  if (horizontal) {
    CGFloat deltaX = _firstVisibleView.frame.origin.x - _prevFirstVisibleFrame.origin.x;
    if (ABS(deltaX) > 0.5) {
      CGFloat x = _scrollView.contentOffset.x;
      [self _forceDispatchNextScrollEvent];
      _scrollView.contentOffset = CGPointMake(_scrollView.contentOffset.x + deltaX, _scrollView.contentOffset.y);
      if (autoscrollThreshold) {
        // If the offset WAS within the threshold of the start, animate to the start.
        if (x <= autoscrollThreshold.value()) {
          [self scrollToOffset:CGPointMake(0, _scrollView.contentOffset.y) animated:YES];
        }
      }
    }
  } else {
    CGRect newFrame = _firstVisibleView.frame;
    CGFloat deltaY = newFrame.origin.y - _prevFirstVisibleFrame.origin.y;
    if (ABS(deltaY) > 0.5) {
      CGFloat y = _scrollView.contentOffset.y;
      [self _forceDispatchNextScrollEvent];
      _scrollView.contentOffset = CGPointMake(_scrollView.contentOffset.x, _scrollView.contentOffset.y + deltaY);
      if (autoscrollThreshold) {
        // If the offset WAS within the threshold of the start, animate to the start.
        if (y <= autoscrollThreshold.value()) {
          [self scrollToOffset:CGPointMake(_scrollView.contentOffset.x, 0) animated:YES];
        }
      }
    }
  }
}

#pragma mark - RCTVirtualViewContainerProtocol

- (RCTVirtualViewContainerState *)virtualViewContainerState
{
  if (!_virtualViewContainerState) {
    _virtualViewContainerState = [[RCTVirtualViewContainerState alloc] initWithScrollView:self];
  }
  return _virtualViewContainerState;
}

@end

Class<RCTComponentViewProtocol> RCTScrollViewCls(void)
{
  return RCTScrollViewComponentView.class;
}

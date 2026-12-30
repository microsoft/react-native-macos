/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#import "RCTEnhancedScrollView.h"
#import <React/RCTUtils.h>
#import <react/utils/FloatComparison.h>

@interface RCTEnhancedScrollView () <RCTUIScrollViewDelegate> // [macOS]
@end

@implementation RCTEnhancedScrollView {
  __weak id<RCTUIScrollViewDelegate> _publicDelegate; // [macOS]
  BOOL _isSetContentOffsetDisabled;
#if !TARGET_OS_OSX // [macOS]
  UIEdgeInsets _safeAreaContentInsetAdjustment;
#endif // [macOS]
}

+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key
{
  if ([key isEqualToString:@"delegate"]) {
    // For `delegate` property, we issue KVO notifications manually.
    // We need that to block notifications caused by setting the original `UIScrollView`s property.
    return NO;
  }

  return [super automaticallyNotifiesObserversForKey:key];
}

- (instancetype)initWithFrame:(CGRect)frame
{
  if (self = [super initWithFrame:frame]) {
#if !TARGET_OS_OSX // [macOS]
    // We set the default behavior to "never" so that iOS
    // doesn't do weird things to UIScrollView insets automatically
    // and keeps it as an opt-in behavior.
    self.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;

    // We intentionally force `UIScrollView`s `semanticContentAttribute` to `LTR` here
    // because this attribute affects a position of vertical scrollbar; we don't want this
    // scrollbar flip because we also flip it with whole `UIScrollView` flip.
    self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
#else // [macOS
    // Similar to iOS's contentInsetAdjustmentBehavior fix
    // For example: When using NSWindowStyleMaskFullSizeContentView (hidden title bar) and ScrollView as root,
    // NSScrollView.automaticallyAdjustsContentInsets (default YES) adds contentInset.top to push content below the toolbar.
    // However, React Native doesn't know about this native contentInset adjustments,causing some caltulation issues  
    self.automaticallyAdjustsContentInsets = NO;
    self.hasHorizontalScroller = YES;
    self.hasVerticalScroller = YES;
    self.autohidesScrollers = YES;
#endif // macOS]

    __weak __typeof(self) weakSelf = self;
    _delegateSplitter = [[RCTGenericDelegateSplitter alloc] initWithDelegateUpdateBlock:^(id delegate) {
      [weakSelf setPrivateDelegate:delegate];
    }];
    [_delegateSplitter addDelegate:self];
  }

  return self;
}

- (void)setInverted:(BOOL)inverted
{
  if (_inverted == inverted) {
    return;
  }
  _inverted = inverted;

#if defined(__IPHONE_OS_VERSION_MAX_ALLOWED) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000 /* __IPHONE_26_0 */
  if (@available(iOS 26.0, *)) {
    // UIKit positions the scroll edge effects in this scroll view's own coordinate space, and the
    // `scaleY(-1)` mirror turns that space upside down, so neither effect lands where it belongs.
    // Against a navigation bar, `topEdgeEffect` darkens the lower half of the screen rather than
    // the content passing under the bar; against a bottom bar, `bottomEdgeEffect` dims the whole
    // screen. Neither produces anything useful at any scroll position while mirrored, so both are
    // hidden. The bars cannot be given correct effects from here, because UIKit has no notion of
    // the transform.
    self.topEdgeEffect.hidden = inverted;
    self.bottomEdgeEffect.hidden = inverted;
  }
#endif
}

- (void)preserveContentOffsetWithBlock:(void (^)())block
{
  if (!block) {
    return;
  }

  _isSetContentOffsetDisabled = YES;
  block();
  _isSetContentOffsetDisabled = NO;
}

/*
 * Automatically centers the content such that if the content is smaller than the
 * ScrollView, we force it to be centered, but when you zoom or the content otherwise
 * becomes larger than the ScrollView, there is no padding around the content but it
 * can still fill the whole view.
 * This implementation is based on https://petersteinberger.com/blog/2013/how-to-center-uiscrollview/.
 */
- (void)centerContentIfNeeded
{
  if (!_centerContent) {
    return;
  }

  CGSize contentSize = self.contentSize;
  CGSize boundsSize = self.bounds.size;
  if (CGSizeEqualToSize(contentSize, CGSizeZero) || CGSizeEqualToSize(boundsSize, CGSizeZero)) {
    return;
  }

  CGFloat top = 0;
  CGFloat left = 0;
  if (contentSize.width < boundsSize.width) {
    left = (boundsSize.width - contentSize.width) * 0.5f;
  }
  if (contentSize.height < boundsSize.height) {
    top = (boundsSize.height - contentSize.height) * 0.5f;
  }
  self.baseContentInset = UIEdgeInsetsMake(top, left, top, left);
}

- (void)setBaseContentInset:(UIEdgeInsets)baseContentInset
{
  _baseContentInset = baseContentInset;
#if !TARGET_OS_OSX // [macOS]
  [self applyContentInsetPreservingExternalInsets:NO];
#else // [macOS
  self.contentInset = baseContentInset;
#endif // macOS]
}

#if !TARGET_OS_OSX // [macOS] NSScrollView has no adjustedContentInset
- (void)setHorizontal:(BOOL)horizontal
{
  _horizontal = horizontal;
  if (_padsContentForSafeArea) {
    [self applyContentInsetPreservingExternalInsets:YES];
  }
}

- (void)setPadsContentForSafeArea:(BOOL)padsContentForSafeArea
{
  if (_padsContentForSafeArea == padsContentForSafeArea) {
    return;
  }
  _padsContentForSafeArea = padsContentForSafeArea;
  [self applyContentInsetPreservingExternalInsets:YES];
}

- (void)adjustedContentInsetDidChange
{
  [super adjustedContentInsetDidChange];
  if (_padsContentForSafeArea) {
    [self applyContentInsetPreservingExternalInsets:YES];
  }
}

/*
 * Cancels UIKit's safe area inset across the scrollable axis while the content is padded for it. Only this
 * correction is replaced; native controls can independently adjust the content inset.
 */
- (void)applyContentInsetPreservingExternalInsets:(BOOL)preserveExternalInsets
{
  UIEdgeInsets current = self.contentInset;
  UIEdgeInsets adjustment = UIEdgeInsetsZero;
  if (_padsContentForSafeArea) {
    UIEdgeInsets adjusted = self.adjustedContentInset;
    if (_horizontal) {
      adjustment.top = adjusted.top - current.top;
      adjustment.bottom = adjusted.bottom - current.bottom;
    } else {
      adjustment.left = adjusted.left - current.left;
      adjustment.right = adjusted.right - current.right;
    }
  }
  UIEdgeInsets inset = preserveExternalInsets ? current : _baseContentInset;
  UIEdgeInsets previousAdjustment = preserveExternalInsets ? _safeAreaContentInsetAdjustment : UIEdgeInsetsZero;
  UIEdgeInsets contentInset = UIEdgeInsetsMake(
      inset.top + (previousAdjustment.top - adjustment.top),
      inset.left + (previousAdjustment.left - adjustment.left),
      inset.bottom + (previousAdjustment.bottom - adjustment.bottom),
      inset.right + (previousAdjustment.right - adjustment.right));
  // Updating contentInset can synchronously call adjustedContentInsetDidChange.
  _safeAreaContentInsetAdjustment = adjustment;
  if (UIEdgeInsetsEqualToEdgeInsets(contentInset, current)) {
    return;
  }
  // Content pinned to the leading edge across the scrollable axis stays pinned, as UIKit keeps it when it changes the
  // adjusted content inset itself.
  UIEdgeInsets before = self.adjustedContentInset;
  self.contentInset = contentInset;
  UIEdgeInsets after = self.adjustedContentInset;
  CGPoint contentOffset = self.contentOffset;
  if (_horizontal && contentOffset.y <= -before.top) {
    contentOffset.y = -after.top;
  } else if (!_horizontal && contentOffset.x <= -before.left) {
    contentOffset.x = -after.left;
  }
  if (!CGPointEqualToPoint(contentOffset, self.contentOffset)) {
    self.contentOffset = contentOffset;
  }
}
#endif // [macOS]

- (void)setContentOffset:(CGPoint)contentOffset
{
  if (_isSetContentOffsetDisabled) {
    return;
  }
#if !TARGET_OS_OSX // [macOS]
  super.contentOffset = CGPointMake(
      RCTSanitizeNaNValue(contentOffset.x, @"scrollView.contentOffset.x"),
      RCTSanitizeNaNValue(contentOffset.y, @"scrollView.contentOffset.y"));
#else // [macOS
  if (!NSEqualPoints(contentOffset, self.documentVisibleRect.origin)) {
    [self.contentView scrollToPoint:contentOffset];
    [self reflectScrolledClipView:self.contentView];
  }
#endif // macOS]
}

- (void)setCenterContent:(BOOL)centerContent
{
  if (_centerContent != centerContent) {
    _centerContent = centerContent;
    [self centerContentIfNeeded];
  }
}

- (void)setContentSize:(CGSize)contentSize
{
  [super setContentSize:contentSize];
  [self centerContentIfNeeded];
}

- (void)setFrame:(CGRect)frame
{
#if !TARGET_OS_OSX // [macOS]
  [super setFrame:frame];
  [self centerContentIfNeeded];
#else // [macOS
  // Preserving and revalidating `contentOffset`.
  CGPoint originalOffset = self.contentOffset;

  [super setFrame:frame];

  UIEdgeInsets contentInset = self.contentInset;
  CGSize contentSize = self.contentSize;

  // If contentSize has not been measured yet we can't check bounds.
  if (CGSizeEqualToSize(contentSize, CGSizeZero)) {
    self.contentOffset = originalOffset;
  } else {
    CGSize boundsSize = self.bounds.size;
    CGFloat xMaxOffset = contentSize.width - boundsSize.width + contentInset.right;
    CGFloat yMaxOffset = contentSize.height - boundsSize.height + contentInset.bottom;
    // Make sure offset doesn't exceed bounds. This can happen on screen rotation.
    if ((originalOffset.x >= -contentInset.left) && (originalOffset.x <= xMaxOffset) &&
        (originalOffset.y >= -contentInset.top) && (originalOffset.y <= yMaxOffset)) {
      return;
    }
    self.contentOffset = CGPointMake(
        MAX(-contentInset.left, MIN(xMaxOffset, originalOffset.x)),
        MAX(-contentInset.top, MIN(yMaxOffset, originalOffset.y)));
  }
#endif // macOS]
}

#if TARGET_OS_OSX // [macOS
- (NSSize)contentSize
{
  if (!self.documentView) {
    return [super contentSize];
  }

  return self.documentView.frame.size;
}

- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated
{
  if (animated) {
    [NSAnimationContext beginGrouping];
    [[NSAnimationContext currentContext] setDuration:0.3];
    [[self.contentView animator] setBoundsOrigin:contentOffset];
    [NSAnimationContext endGrouping];
  } else {
    self.contentOffset = contentOffset;
  }
}

- (void)zoomToRect:(CGRect)rect animated:(BOOL)animated
{
  [self magnifyToFitRect:rect];
}

- (void)flashScrollIndicators
{
  [self flashScrollers];
}
#endif // macOS]

- (void)didAddSubview:(RCTPlatformView *)subview // [macOS]
{
  [super didAddSubview:subview];
  [self centerContentIfNeeded];
}

#if !TARGET_OS_OSX // [macOS]
- (BOOL)touchesShouldCancelInContentView:(UIView *)view
{
  if ([_overridingDelegate respondsToSelector:@selector(touchesShouldCancelInContentView:)]) {
    return [_overridingDelegate touchesShouldCancelInContentView:view];
  }

  return [super touchesShouldCancelInContentView:view];
}
#endif // [macOS]

#pragma mark - RCTGenericDelegateSplitter

- (void)setPrivateDelegate:(id<RCTUIScrollViewDelegate>)delegate // [macOS]
{
  [super setDelegate:delegate];
}

- (id<RCTUIScrollViewDelegate>)delegate // [macOS]
{
  return _publicDelegate;
}

- (void)setDelegate:(id<RCTUIScrollViewDelegate>)delegate // [macOS]
{
  if (_publicDelegate == delegate) {
    return;
  }

  if (_publicDelegate) {
    [_delegateSplitter removeDelegate:_publicDelegate];
  }

  [self willChangeValueForKey:@"delegate"];
  _publicDelegate = delegate;
  [self didChangeValueForKey:@"delegate"];

  if (_publicDelegate) {
    [_delegateSplitter addDelegate:_publicDelegate];
  }
}

#pragma mark - UIScrollViewDelegate

- (void)scrollViewDidScroll:(__unused RCTUIScrollView *)scrollView // [macOS]
{
  // Empty implementation. This method exists to prevent crashes when the delegate splitter
  // forwards scrollViewDidScroll: messages to RCTEnhancedScrollView.
}

- (void)scrollViewWillEndDragging:(RCTUIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)targetContentOffset // [macOS]
{
  if (self.snapToOffsets && self.snapToOffsets.count > 0) {
    // An alternative to enablePaging and snapToInterval which allows setting custom
    // stopping points that don't have to be the same distance apart. Often seen in
    // apps which feature horizonally scrolling items. snapToInterval does not enforce
    // scrolling one interval at a time but guarantees that the scroll will stop at
    // a snap offset point.

    // Find which axis to snap
    BOOL isHorizontal = [self isHorizontal:scrollView];
    CGFloat velocityAlongAxis = isHorizontal ? velocity.x : velocity.y;
    CGFloat offsetAlongAxis = isHorizontal ? scrollView.contentOffset.x : scrollView.contentOffset.y;

    // Calculate maximum content offset
    CGSize viewportSize = self.bounds.size;
    CGFloat maximumOffset = isHorizontal ? MAX(0, scrollView.contentSize.width - viewportSize.width)
                                         : MAX(0, scrollView.contentSize.height - viewportSize.height);

    // Calculate the snap offsets adjacent to the initial offset target
    CGFloat targetOffset = isHorizontal ? targetContentOffset->x : targetContentOffset->y;
    CGFloat smallerOffset = 0.0;
    CGFloat largerOffset = maximumOffset;

    for (unsigned long i = 0; i < self.snapToOffsets.count; i++) {
      CGFloat offset = [[self.snapToOffsets objectAtIndex:i] floatValue];

      if (offset <= targetOffset) {
        if (targetOffset - offset < targetOffset - smallerOffset) {
          smallerOffset = offset;
        }
      }

      if (offset >= targetOffset) {
        if (offset - targetOffset < largerOffset - targetOffset) {
          largerOffset = offset;
        }
      }
    }

    // Calculate the nearest offset
    CGFloat nearestOffset = targetOffset - smallerOffset < largerOffset - targetOffset ? smallerOffset : largerOffset;

    CGFloat firstOffset = [[self.snapToOffsets firstObject] floatValue];
    CGFloat lastOffset = [[self.snapToOffsets lastObject] floatValue];

    // if scrolling after the last snap offset and snapping to the
    // end of the list is disabled, then we allow free scrolling
    if (!self.snapToEnd && targetOffset >= lastOffset) {
      if (offsetAlongAxis >= lastOffset) {
        // free scrolling
      } else {
        // snap to end
        targetOffset = lastOffset;
      }
    } else if (!self.snapToStart && targetOffset <= firstOffset) {
      if (offsetAlongAxis <= firstOffset) {
        // free scrolling
      } else {
        // snap to beginning
        targetOffset = firstOffset;
      }
    } else if (velocityAlongAxis > 0.0) {
      targetOffset = largerOffset;
    } else if (velocityAlongAxis < 0.0) {
      targetOffset = smallerOffset;
    } else {
      targetOffset = nearestOffset;
    }

    // Make sure the new offset isn't out of bounds
    targetOffset = MIN(MAX(0, targetOffset), maximumOffset);

    // Set new targetContentOffset
    if (isHorizontal) {
      targetContentOffset->x = targetOffset;
    } else {
      targetContentOffset->y = targetOffset;
    }
  } else if (self.snapToInterval) {
    // An alternative to enablePaging which allows setting custom stopping intervals,
    // smaller than a full page size. Often seen in apps which feature horizonally
    // scrolling items. snapToInterval does not enforce scrolling one interval at a time
    // but guarantees that the scroll will stop at an interval point.
    CGFloat snapToIntervalF = (CGFloat)self.snapToInterval;

    // Find which axis to snap
    BOOL isHorizontal = [self isHorizontal:scrollView];

    // What is the current offset?
    CGFloat velocityAlongAxis = isHorizontal ? velocity.x : velocity.y;
    CGFloat targetContentOffsetAlongAxis = targetContentOffset->y;
    if (isHorizontal) {
      // Use current scroll offset to determine the next index to snap to when momentum disabled
      targetContentOffsetAlongAxis = self.disableIntervalMomentum ? scrollView.contentOffset.x : targetContentOffset->x;
    } else {
      targetContentOffsetAlongAxis = self.disableIntervalMomentum ? scrollView.contentOffset.y : targetContentOffset->y;
    }

    // Offset based on desired alignment
    CGFloat frameLength = isHorizontal ? self.frame.size.width : self.frame.size.height;
    CGFloat alignmentOffset = 0.0f;
    if ([self.snapToAlignment isEqualToString:@"center"]) {
      alignmentOffset = (frameLength * 0.5f) + (snapToIntervalF * 0.5f);
    } else if ([self.snapToAlignment isEqualToString:@"end"]) {
      alignmentOffset = frameLength;
    }

    // Pick snap point based on direction and proximity
    CGFloat fractionalIndex = (targetContentOffsetAlongAxis + alignmentOffset) / snapToIntervalF;

    NSInteger snapIndex = velocityAlongAxis > 0.0 ? ceil(fractionalIndex)
        : velocityAlongAxis < 0.0                 ? floor(fractionalIndex)
                                                  : round(fractionalIndex);
    CGFloat newTargetContentOffset = ((CGFloat)snapIndex * snapToIntervalF) - alignmentOffset;

    // Set new targetContentOffset
    if (isHorizontal) {
      targetContentOffset->x = newTargetContentOffset;
    } else {
      targetContentOffset->y = newTargetContentOffset;
    }
  }
}

- (void)scrollViewDidZoom:(__unused RCTUIScrollView *)scrollView // [macOS]
{
  [self centerContentIfNeeded];
}

#pragma mark -

- (BOOL)isHorizontal:(RCTUIScrollView *)scrollView // [macOS]
{
  return !facebook::react::floatEquality(scrollView.contentSize.width, self.frame.size.width) &&
      scrollView.contentSize.width > self.frame.size.width;
}

@end

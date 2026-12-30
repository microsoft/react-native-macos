/**
 * Copyright (c) Microsoft Corporation.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

// [macOS]

#if TARGET_OS_OSX

#import "RCTUIScrollView.h"

// RCTUIScrollView

// Whether the content can move by this step from where it is.
static BOOL RCTUIScrollViewCanScrollBy(NSScrollView *scrollView, NSPoint step)
{
  NSClipView *clipView = scrollView.contentView;
  NSRect bounds = clipView.bounds;
  NSRect moved = [clipView constrainBoundsRect:NSOffsetRect(bounds, step.x, step.y)];
  return !NSEqualPoints(moved.origin, bounds.origin);
}

@implementation RCTUIScrollView {
  BOOL _passesScrollToNextResponder;
}

- (instancetype)initWithFrame:(CGRect)frame
{
  if (self = [super initWithFrame:frame]) {
    self.scrollEnabled = YES;
    self.drawsBackground = NO;
    self.contentView.postsBoundsChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_rctuiHandleBoundsDidChange:)
                                                 name:NSViewBoundsDidChangeNotification
                                               object:self.contentView];
  }
  
  return self;
}

// Overriding scrollWheel: opts a scroll view out of responsive scrolling. The override only picks
// which view handles the event, so it stays compatible.
+ (BOOL)isCompatibleWithResponsiveScrolling
{
  return YES;
}

// NSScrollView keeps every scroll it's sent, even along an axis it can't scroll, so a horizontal
// ScrollView inside a vertical one stops the outer one scrolling while the pointer is over it.
// Pass a scroll along an axis this view doesn't scroll on to the next responder. Decide once per
// gesture, so the rest of the gesture and its momentum go the same way.
- (void)scrollWheel:(NSEvent *)event
{
  // A mouse wheel's notch has no phase and stands alone; a trackpad gesture starts with MayBegin
  // (fingers down, no direction yet) or Began.
  BOOL startsGesture = event.phase == NSEventPhaseMayBegin || event.phase == NSEventPhaseBegan ||
      (event.phase == NSEventPhaseNone && event.momentumPhase == NSEventPhaseNone);
  if (startsGesture) {
    _passesScrollToNextResponder = ![self scrollsAlongAxisOfEvent:event];
  }

  if (_passesScrollToNextResponder) {
    [[self nextResponder] scrollWheel:event];
  } else {
    [super scrollWheel:event];
  }
}

// A view scrolls along an axis when its content is longer than it along that axis, or when it
// bounces along it (alwaysBounceHorizontal/alwaysBounceVertical). With no direction yet, either
// axis will do.
- (BOOL)scrollsAlongAxisOfEvent:(NSEvent *)event
{
  if (!self.isScrollEnabled) {
    return NO;
  }

  BOOL scrollsHorizontally = self.horizontalScrollElasticity == NSScrollElasticityAllowed ||
      RCTUIScrollViewCanScrollBy(self, NSMakePoint(1, 0)) || RCTUIScrollViewCanScrollBy(self, NSMakePoint(-1, 0));
  BOOL scrollsVertically = self.verticalScrollElasticity == NSScrollElasticityAllowed ||
      RCTUIScrollViewCanScrollBy(self, NSMakePoint(0, 1)) || RCTUIScrollViewCanScrollBy(self, NSMakePoint(0, -1));

  CGFloat deltaX = fabs(event.scrollingDeltaX);
  CGFloat deltaY = fabs(event.scrollingDeltaY);
  if (deltaX == 0 && deltaY == 0) {
    return scrollsHorizontally || scrollsVertically;
  }
  return deltaX > deltaY ? scrollsHorizontally : scrollsVertically;
}

- (void)_rctuiHandleBoundsDidChange:(NSNotification *)notification
{
  if ([_delegate respondsToSelector:@selector(scrollViewDidScroll:)]) {
    [_delegate scrollViewDidScroll:self];
  }
}

- (void)setEnableFocusRing:(BOOL)enableFocusRing {
  if (_enableFocusRing != enableFocusRing) {
    _enableFocusRing = enableFocusRing;
  }

  if (enableFocusRing) {
    // NSTextView has no focus ring by default so let's use the standard Aqua focus ring.
    [self setFocusRingType:NSFocusRingTypeExterior];
  } else {
    [self setFocusRingType:NSFocusRingTypeNone];
  }
}

// UIScrollView properties missing from NSScrollView
- (CGPoint)contentOffset
{
  return self.documentVisibleRect.origin;
}

- (void)setContentOffset:(CGPoint)contentOffset
{
  [self.documentView scrollPoint:contentOffset];
}

- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated
{
    if (animated) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0.3; // Set the duration of the animation
            [self.documentView.animator scrollPoint:contentOffset];
        } completionHandler:nil];
    } else {
        [self.documentView scrollPoint:contentOffset];
    }
}

- (UIEdgeInsets)contentInset
{
  return super.contentInsets;
}

- (void)setContentInset:(UIEdgeInsets)insets
{
  super.contentInsets = insets;
}

- (CGSize)contentSize
{
  return self.documentView.frame.size;
}

- (void)setContentSize:(CGSize)contentSize
{
  CGRect frame = self.documentView.frame;
  frame.size = contentSize;
  self.documentView.frame = frame;
}

- (BOOL)showsHorizontalScrollIndicator
{
	return self.hasHorizontalScroller;
}

- (void)setShowsHorizontalScrollIndicator:(BOOL)show
{
	self.hasHorizontalScroller = show;
}

- (BOOL)showsVerticalScrollIndicator
{
	return self.hasVerticalScroller;
}

- (void)setShowsVerticalScrollIndicator:(BOOL)show
{
	self.hasVerticalScroller = show;
}

- (UIEdgeInsets)scrollIndicatorInsets
{
	return self.scrollerInsets;
}

- (void)setScrollIndicatorInsets:(UIEdgeInsets)insets
{
	self.scrollerInsets = insets;
}

- (CGFloat)zoomScale
{
  return self.magnification;
}

- (void)setZoomScale:(CGFloat)zoomScale
{
  self.magnification = zoomScale;
}

- (CGFloat)maximumZoomScale
{
  return self.maxMagnification;
}

- (void)setMaximumZoomScale:(CGFloat)maximumZoomScale
{
  self.maxMagnification = maximumZoomScale;
}

- (CGFloat)minimumZoomScale
{
  return self.minMagnification;
}

- (void)setMinimumZoomScale:(CGFloat)minimumZoomScale
{
  self.minMagnification = minimumZoomScale;
}


- (BOOL)alwaysBounceHorizontal
{
  return self.horizontalScrollElasticity != NSScrollElasticityNone;
}

- (void)setAlwaysBounceHorizontal:(BOOL)alwaysBounceHorizontal
{
  self.horizontalScrollElasticity = alwaysBounceHorizontal ? NSScrollElasticityAllowed : NSScrollElasticityNone;
}

- (BOOL)alwaysBounceVertical
{
  return self.verticalScrollElasticity != NSScrollElasticityNone;
}

- (void)setAlwaysBounceVertical:(BOOL)alwaysBounceVertical
{
  self.verticalScrollElasticity = alwaysBounceVertical ? NSScrollElasticityAllowed : NSScrollElasticityNone;
}

@end

@implementation RCTClipView

- (instancetype)initWithFrame:(NSRect)frameRect
{
   if (self = [super initWithFrame:frameRect]) {
    self.constrainScrolling = NO;
    self.drawsBackground = NO;
  }
  
  return self;
}

- (NSRect)constrainBoundsRect:(NSRect)proposedBounds
{
  if (self.constrainScrolling) {
    return NSMakeRect(0, 0, 0, 0);
  }
  
  return [super constrainBoundsRect:proposedBounds];
}

@end

#endif

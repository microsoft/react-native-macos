/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#ifndef RCT_REMOVE_LEGACY_ARCH // [macOS]

#import <XCTest/XCTest.h>

#if TARGET_OS_OSX // [macOS
#import <React/RCTRawTextShadowView.h>
#endif // macOS]
#import <React/RCTRootShadowView.h>
#import <React/RCTShadowView+Layout.h>
#import <React/RCTShadowView.h>
#if TARGET_OS_OSX // [macOS
#import <React/RCTTextShadowView.h>

@interface RCTTextShadowView (BaselineTesting)
- (CGFloat)lastBaselineForSize:(CGSize)size;
@end
#endif // macOS]

@interface RCTShadowViewTests : XCTestCase
@property (nonatomic, strong) RCTRootShadowView *parentView;
@end

@implementation RCTShadowViewTests

- (void)setUp
{
  [super setUp];

  self.parentView = [RCTRootShadowView new];
  YGNodeStyleSetFlexDirection(self.parentView.yogaNode, YGFlexDirectionColumn);
  YGNodeStyleSetWidth(self.parentView.yogaNode, 440);
  YGNodeStyleSetHeight(self.parentView.yogaNode, 440);
  self.parentView.reactTag = @1; // must be valid rootView tag
}

// Just a basic sanity test to ensure css-layout is applied correctly in the context of our shadow view hierarchy.
//
// ====================================
// ||             header             ||
// ====================================
// ||       ||              ||       ||
// || left  ||    center    || right ||
// ||       ||              ||       ||
// ====================================
// ||             footer             ||
// ====================================
//
- (void)testApplyingLayoutRecursivelyToShadowView
{
  RCTShadowView *leftView = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetFlex(node, 1);
  }];

  RCTShadowView *centerView = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetFlex(node, 2);
    YGNodeStyleSetMargin(node, YGEdgeLeft, 10);
    YGNodeStyleSetMargin(node, YGEdgeRight, 10);
  }];

  RCTShadowView *rightView = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetFlex(node, 1);
  }];

  RCTShadowView *mainView = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetFlexDirection(node, YGFlexDirectionRow);
    YGNodeStyleSetFlex(node, 2);
    YGNodeStyleSetMargin(node, YGEdgeTop, 10);
    YGNodeStyleSetMargin(node, YGEdgeBottom, 10);
  }];

  [mainView insertReactSubview:leftView atIndex:0];
  [mainView insertReactSubview:centerView atIndex:1];
  [mainView insertReactSubview:rightView atIndex:2];

  RCTShadowView *headerView = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetFlex(node, 1);
  }];

  RCTShadowView *footerView = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetFlex(node, 1);
  }];

  YGNodeStyleSetPadding(self.parentView.yogaNode, YGEdgeLeft, 10);
  YGNodeStyleSetPadding(self.parentView.yogaNode, YGEdgeTop, 10);
  YGNodeStyleSetPadding(self.parentView.yogaNode, YGEdgeRight, 10);
  YGNodeStyleSetPadding(self.parentView.yogaNode, YGEdgeBottom, 10);

  [self.parentView insertReactSubview:headerView atIndex:0];
  [self.parentView insertReactSubview:mainView atIndex:1];
  [self.parentView insertReactSubview:footerView atIndex:2];

  [self.parentView layoutWithAffectedShadowViews:[NSPointerArray weakObjectsPointerArray]];

  XCTAssertTrue(
      CGRectEqualToRect([self.parentView measureLayoutRelativeToAncestor:self.parentView], CGRectMake(0, 0, 440, 440)));
  XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets([self.parentView paddingAsInsets], UIEdgeInsetsMake(10, 10, 10, 10)));

  XCTAssertTrue(
      CGRectEqualToRect([headerView measureLayoutRelativeToAncestor:self.parentView], CGRectMake(10, 10, 420, 100)));
  XCTAssertTrue(
      CGRectEqualToRect([mainView measureLayoutRelativeToAncestor:self.parentView], CGRectMake(10, 120, 420, 200)));
  XCTAssertTrue(
      CGRectEqualToRect([footerView measureLayoutRelativeToAncestor:self.parentView], CGRectMake(10, 330, 420, 100)));

  XCTAssertTrue(
      CGRectEqualToRect([leftView measureLayoutRelativeToAncestor:self.parentView], CGRectMake(10, 120, 100, 200)));
  XCTAssertTrue(
      CGRectEqualToRect([centerView measureLayoutRelativeToAncestor:self.parentView], CGRectMake(120, 120, 200, 200)));
  XCTAssertTrue(
      CGRectEqualToRect([rightView measureLayoutRelativeToAncestor:self.parentView], CGRectMake(330, 120, 100, 200)));
}

- (void)testAncestorCheck
{
  RCTShadowView *centerView = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetFlex(node, 1);
  }];

  RCTShadowView *mainView = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetFlex(node, 1);
  }];

  [mainView insertReactSubview:centerView atIndex:0];

  RCTShadowView *footerView = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetFlex(node, 1);
  }];

  [self.parentView insertReactSubview:mainView atIndex:0];
  [self.parentView insertReactSubview:footerView atIndex:1];

  XCTAssertTrue([centerView viewIsDescendantOf:mainView]);
  XCTAssertFalse([footerView viewIsDescendantOf:mainView]);
}

- (void)testAssignsSuggestedWidthDimension
{
  [self
      _withShadowViewWithStyle:^(YGNodeRef node) {
        YGNodeStyleSetPositionType(node, YGPositionTypeAbsolute);
        YGNodeStyleSetPosition(node, YGEdgeLeft, 0);
        YGNodeStyleSetPosition(node, YGEdgeTop, 0);
        YGNodeStyleSetHeight(node, 10);
      }
          assertRelativeLayout:CGRectMake(0, 0, 3, 10)
      withIntrinsicContentSize:CGSizeMake(3, UIViewNoIntrinsicMetric)];
}

- (void)testAssignsSuggestedHeightDimension
{
  [self
      _withShadowViewWithStyle:^(YGNodeRef node) {
        YGNodeStyleSetPositionType(node, YGPositionTypeAbsolute);
        YGNodeStyleSetPosition(node, YGEdgeLeft, 0);
        YGNodeStyleSetPosition(node, YGEdgeTop, 0);
        YGNodeStyleSetWidth(node, 10);
      }
          assertRelativeLayout:CGRectMake(0, 0, 10, 4)
      withIntrinsicContentSize:CGSizeMake(UIViewNoIntrinsicMetric, 4)];
}

- (void)testDoesNotOverrideDimensionStyleWithSuggestedDimensions
{
  [self
      _withShadowViewWithStyle:^(YGNodeRef node) {
        YGNodeStyleSetPositionType(node, YGPositionTypeAbsolute);
        YGNodeStyleSetPosition(node, YGEdgeLeft, 0);
        YGNodeStyleSetPosition(node, YGEdgeTop, 0);
        YGNodeStyleSetWidth(node, 10);
        YGNodeStyleSetHeight(node, 10);
      }
          assertRelativeLayout:CGRectMake(0, 0, 10, 10)
      withIntrinsicContentSize:CGSizeMake(3, 4)];
}

- (void)testDoesNotAssignSuggestedDimensionsWhenStyledWithFlexAttribute
{
  float parentWidth = YGNodeStyleGetWidth(self.parentView.yogaNode).value;
  float parentHeight = YGNodeStyleGetHeight(self.parentView.yogaNode).value;
  [self
      _withShadowViewWithStyle:^(YGNodeRef node) {
        YGNodeStyleSetFlex(node, 1);
      }
          assertRelativeLayout:CGRectMake(0, 0, parentWidth, parentHeight)
      withIntrinsicContentSize:CGSizeMake(3, 4)];
}

#if TARGET_OS_OSX // [macOS
- (void)testTextBaselineWithUndefinedHeight
{
  RCTTextShadowView *textView = [self _textShadowViewWithText:@"Baseline"];
  CGSize measuredSize = [textView sizeThatFitsMinimumSize:CGSizeZero maximumSize:CGSizeMake(100, CGFLOAT_MAX)];
  CGFloat expectedBaseline = measuredSize.height + textView.textAttributes.effectiveFont.descender;

  for (NSNumber *height in @[ @(YGUndefined), @(INFINITY), @(-INFINITY) ]) {
    float actualBaseline = [self _textBaselineForView:textView width:100 height:height.floatValue];
    XCTAssertTrue(isfinite(actualBaseline));
    XCTAssertEqualWithAccuracy(actualBaseline, expectedBaseline, 1);
  }
}

- (void)testTextBaselineWithUndefinedDimensions
{
  RCTTextShadowView *textView = [self _textShadowViewWithText:@"Baseline"];

  float actualBaseline = [self _textBaselineForView:textView width:YGUndefined height:YGUndefined];
  XCTAssertTrue(isfinite(actualBaseline));
  XCTAssertGreaterThan(actualBaseline, 0);
}

- (void)testTextBaselinePreservesExplicitHeight
{
  RCTTextShadowView *textView = [self _textShadowViewWithText:@"Baseline"];
  CGFloat descender = textView.textAttributes.effectiveFont.descender;

  for (NSNumber *width in @[ @100, @(YGUndefined) ]) {
    XCTAssertEqualWithAccuracy(
        [self _textBaselineForView:textView width:width.floatValue height:40], 40 + descender, 0.001);
    XCTAssertEqualWithAccuracy([self _textBaselineForView:textView width:width.floatValue height:0], descender, 0.001);
  }
}

- (void)testEmptyTextBaselineWithUndefinedDimensions
{
  RCTTextShadowView *textView = [self _textShadowViewWithText:@""];
  CGSize measuredSize = [textView sizeThatFitsMinimumSize:CGSizeZero maximumSize:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];

  float actualBaseline = [self _textBaselineForView:textView width:YGUndefined height:YGUndefined];
  XCTAssertTrue(isfinite(actualBaseline));
  XCTAssertEqualWithAccuracy(actualBaseline, measuredSize.height, 1);
}

- (void)testBaselineAlignedTextInNestedFixedSizeView
{
  RCTShadowView *group = [RCTShadowView new];
  RCTShadowView *row = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetWidth(node, 360);
    YGNodeStyleSetMinHeight(node, 44);
    YGNodeStyleSetPadding(node, YGEdgeAll, 8);
    YGNodeStyleSetFlexDirection(node, YGFlexDirectionRow);
    YGNodeStyleSetAlignItems(node, YGAlignBaseline);
  }];
  RCTShadowView *edge = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetAlignItems(node, YGAlignCenter);
  }];
  RCTShadowView *box = [self _shadowViewWithConfig:^(YGNodeRef node) {
    YGNodeStyleSetWidth(node, 28);
    YGNodeStyleSetHeight(node, 28);
    YGNodeStyleSetAlignItems(node, YGAlignCenter);
    YGNodeStyleSetJustifyContent(node, YGJustifyCenter);
  }];
  RCTTextShadowView *textView = [self _textShadowViewWithText:@"A"];

  [box insertReactSubview:textView atIndex:0];
  [edge insertReactSubview:box atIndex:0];
  [row insertReactSubview:edge atIndex:0];
  [group insertReactSubview:row atIndex:0];
  [self.parentView insertReactSubview:group atIndex:0];

  for (NSUInteger pass = 0; pass < 2; pass++) {
    [textView dirtyLayout];
    [self.parentView layoutWithAffectedShadowViews:[NSPointerArray weakObjectsPointerArray]];

    CGRect textFrame = [textView measureLayoutRelativeToAncestor:self.parentView];
    XCTAssertTrue(isfinite(textFrame.origin.x));
    XCTAssertTrue(isfinite(textFrame.origin.y));
    XCTAssertGreaterThan(textFrame.size.width, 0);
    XCTAssertGreaterThan(textFrame.size.height, 0);
    XCTAssertEqual(YGNodeLayoutGetWidth(box.yogaNode), 28);
    XCTAssertEqual(YGNodeLayoutGetHeight(box.yogaNode), 28);
  }
}

- (RCTTextShadowView *)_textShadowViewWithText:(NSString *)text
{
  id bridge = nil;
  RCTTextShadowView *textView = [[RCTTextShadowView alloc] initWithBridge:bridge];
  RCTRawTextShadowView *rawTextView = [RCTRawTextShadowView new];
  rawTextView.text = text;
  [textView insertReactSubview:rawTextView atIndex:0];
  return textView;
}

- (float)_textBaselineForView:(RCTTextShadowView *)textView width:(float)width height:(float)height
{
  CGSize size = CGSizeMake(RCTCoreGraphicsFloatFromYogaFloat(width), RCTCoreGraphicsFloatFromYogaFloat(height));
  return RCTYogaFloatFromCoreGraphicsFloat([textView lastBaselineForSize:size]);
}
#endif // macOS]

- (void)_withShadowViewWithStyle:(void (^)(YGNodeRef node))configBlock
            assertRelativeLayout:(CGRect)expectedRect
        withIntrinsicContentSize:(CGSize)contentSize
{
  RCTShadowView *view = [self _shadowViewWithConfig:configBlock];
  [self.parentView insertReactSubview:view atIndex:0];
  view.intrinsicContentSize = contentSize;
  [self.parentView layoutWithAffectedShadowViews:[NSPointerArray weakObjectsPointerArray]];
  CGRect actualRect = [view measureLayoutRelativeToAncestor:self.parentView];
  XCTAssertTrue(
      CGRectEqualToRect(expectedRect, actualRect),
      @"Expected layout to be %@, got %@",
      NSStringFromCGRect(expectedRect),
      NSStringFromCGRect(actualRect));
}

- (RCTShadowView *)_shadowViewWithConfig:(void (^)(YGNodeRef node))configBlock
{
  RCTShadowView *shadowView = [RCTShadowView new];
  configBlock(shadowView.yogaNode);
  return shadowView;
}

@end

#endif // [macOS] RCT_REMOVE_LEGACY_ARCH

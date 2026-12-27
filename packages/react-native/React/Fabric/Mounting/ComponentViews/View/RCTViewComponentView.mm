/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#import "RCTViewComponentView.h"
#import <React/RCTSurfaceHostingProxyRootView.h>

#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <algorithm>
#import <ranges>
#import <string_view>
#import <unordered_set>
#if TARGET_OS_OSX // [macOS
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#endif // macOS]

#import <RCTSwiftUIWrapper/RCTSwiftUIContainerViewWrapper.h>
#import <React/RCTAssert.h>
#import <React/RCTBackgroundImageURLLoader.h>
#import <React/RCTBackgroundImageUtils.h>
#import <React/RCTBorderDrawing.h>
#import <React/RCTBoxShadow.h>
#import <React/RCTConicGradient.h>
#import <React/RCTConversions.h>
#import <React/RCTLinearGradient.h>
#import <React/RCTLocalizedString.h>
#import <React/RCTLog.h>
#import <React/RCTRadialGradient.h>
#import <React/RCTUtils.h>
#import <react/featureflags/ReactNativeFeatureFlags.h>
#import <react/renderer/components/view/ViewComponentDescriptor.h>
#import <react/renderer/components/view/ViewEventEmitter.h>
#import <react/renderer/components/view/ViewProps.h>
#import <react/renderer/components/view/accessibilityPropsConversions.h>
#import <react/renderer/graphics/BlendMode.h>

#ifdef RCT_DYNAMIC_FRAMEWORKS
#import <React/RCTComponentViewFactory.h>
#endif

#if TARGET_OS_OSX // [macOS
#import "RCTViewAccessibilityElement.h"

#import <React/RCTCursor.h>
#import <React/RCTViewKeyboardEvent.h>
#import <React/RCTUtils.h>
#endif // macOS]

using namespace facebook::react;

const CGFloat BACKGROUND_COLOR_ZPOSITION = -1024.0f;

// [macOS 0.87 merge: declare surviving helpers before their new upstream call sites.
@interface RCTViewComponentView ()

- (void)updateAccessibilityElements;
- (BOOL)styleNeedsSwiftUIContainer;
- (void)transferVisualPropertiesFromView:(RCTPlatformView *)sourceView
                                  toView:(RCTPlatformView *)destinationView;
- (void)shapeLayerToMatchView:(CALayer *)layer borderMetrics:(BorderMetrics)borderMetrics;
- (CAShapeLayer *)createMaskLayer:(CGRect)bounds cornerInsets:(RCTCornerInsets)cornerInsets;
- (void)clearExistingBackgroundImageLayers;

@end
// macOS]

#if TARGET_OS_OSX // [macOS
// The role an accessibility element reports when React Native does not override it. NSControl subclasses, such as the
// NSTextField behind a single-line TextInput, report their role through their cell; the control's own
// `accessibilityRole` getter returns NSAccessibilityUnknownRole until a role is set explicitly.
static NSAccessibilityRole RCTDefaultAccessibilityRoleForElement(NSView *element)
{
  if ([element isKindOfClass:[NSControl class]]) {
    NSAccessibilityRole cellRole = ((NSControl *)element).cell.accessibilityRole;
    if (cellRole != nil) {
      return cellRole;
    }
  }
  return NSAccessibilityUnknownRole;
}

// Fabric keeps these mappings local instead of depending on Paper's RCTConvert.
static NSAccessibilityRole RCTAccessibilityRoleFromString(NSString *role, BOOL useAriaMappings)
{
  if (useAriaMappings && [role isEqualToString:@"rowgroup"]) {
    return nil;
  }

  static NSDictionary<NSString *, NSAccessibilityRole> *ariaRoleToNSAccessibilityRole;
  static NSDictionary<NSString *, NSAccessibilityRole> *traitOrRoleToAccessibilityRole;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    ariaRoleToNSAccessibilityRole = @{
      @"alert" : NSAccessibilityGroupRole,
      @"alertdialog" : NSAccessibilityGroupRole,
      @"application" : NSAccessibilityGroupRole,
      @"article" : NSAccessibilityGroupRole,
      @"banner" : NSAccessibilityGroupRole,
      @"button" : NSAccessibilityButtonRole,
      @"cell" : NSAccessibilityCellRole,
      @"checkbox" : NSAccessibilityCheckBoxRole,
      @"columnheader" : NSAccessibilityCellRole,
      @"combobox" : NSAccessibilityComboBoxRole,
      @"complementary" : NSAccessibilityGroupRole,
      @"contentinfo" : NSAccessibilityGroupRole,
      @"definition" : NSAccessibilityGroupRole,
      @"dialog" : NSAccessibilityGroupRole,
      @"directory" : NSAccessibilityListRole,
      @"document" : NSAccessibilityGroupRole,
      @"feed" : NSAccessibilityGroupRole,
      @"figure" : NSAccessibilityGroupRole,
      @"form" : NSAccessibilityGroupRole,
      @"grid" : NSAccessibilityTableRole,
      @"gridcell" : NSAccessibilityCellRole,
      @"group" : NSAccessibilityGroupRole,
      @"heading" : NSAccessibilityStaticTextRole,
      @"image" : NSAccessibilityImageRole,
      @"img" : NSAccessibilityImageRole,
      @"link" : NSAccessibilityLinkRole,
      @"list" : NSAccessibilityListRole,
      @"listbox" : NSAccessibilityListRole,
      @"listitem" : NSAccessibilityGroupRole,
      @"log" : NSAccessibilityGroupRole,
      @"main" : NSAccessibilityGroupRole,
      @"marquee" : NSAccessibilityGroupRole,
      @"math" : NSAccessibilityGroupRole,
      @"menu" : NSAccessibilityMenuRole,
      @"menubar" : NSAccessibilityMenuBarRole,
      @"menuitem" : NSAccessibilityMenuItemRole,
      @"menuitemcheckbox" : NSAccessibilityMenuItemRole,
      @"menuitemradio" : NSAccessibilityMenuItemRole,
      @"meter" : NSAccessibilityLevelIndicatorRole,
      @"navigation" : NSAccessibilityGroupRole,
      @"none" : NSAccessibilityGroupRole,
      @"note" : NSAccessibilityGroupRole,
      @"option" : NSAccessibilityStaticTextRole,
      @"presentation" : NSAccessibilityGroupRole,
      @"progressbar" : NSAccessibilityProgressIndicatorRole,
      @"radio" : NSAccessibilityRadioButtonRole,
      @"radiogroup" : NSAccessibilityRadioGroupRole,
      @"region" : NSAccessibilityGroupRole,
      @"row" : NSAccessibilityRowRole,
      @"rowheader" : NSAccessibilityCellRole,
      @"scrollbar" : NSAccessibilityScrollBarRole,
      @"search" : NSAccessibilityGroupRole,
      @"searchbox" : NSAccessibilityTextFieldRole,
      @"separator" : NSAccessibilitySplitterRole,
      @"slider" : NSAccessibilitySliderRole,
      @"spinbutton" : NSAccessibilityIncrementorRole,
      @"status" : NSAccessibilityGroupRole,
      @"switch" : NSAccessibilityCheckBoxRole,
      @"tab" : NSAccessibilityRadioButtonRole,
      @"table" : NSAccessibilityTableRole,
      @"tablist" : NSAccessibilityTabGroupRole,
      @"tabpanel" : NSAccessibilityGroupRole,
      @"term" : NSAccessibilityGroupRole,
      @"textbox" : NSAccessibilityTextFieldRole,
      @"timer" : NSAccessibilityGroupRole,
      @"toolbar" : NSAccessibilityToolbarRole,
      @"tooltip" : NSAccessibilityGroupRole,
      @"tree" : NSAccessibilityOutlineRole,
      @"treegrid" : NSAccessibilityTableRole,
      @"treeitem" : NSAccessibilityRowRole,
    };
    traitOrRoleToAccessibilityRole = @{
      @"adjustable" : NSAccessibilitySliderRole,
      @"alert" : NSAccessibilityStaticTextRole,
      @"button" : NSAccessibilityButtonRole,
      @"checkbox" : NSAccessibilityCheckBoxRole,
      @"combobox" : NSAccessibilityComboBoxRole,
      @"header" : NSAccessibilityStaticTextRole,
      @"image" : NSAccessibilityImageRole,
      @"imagebutton" : NSAccessibilityButtonRole,
      @"keyboardkey" : NSAccessibilityButtonRole,
      @"link" : NSAccessibilityLinkRole,
      @"menu" : NSAccessibilityMenuRole,
      @"menubar" : NSAccessibilityMenuBarRole,
      @"menuitem" : NSAccessibilityMenuItemRole,
      @"none" : NSAccessibilityUnknownRole,
      @"progressbar" : NSAccessibilityProgressIndicatorRole,
      @"radio" : NSAccessibilityRadioButtonRole,
      @"radiogroup" : NSAccessibilityRadioGroupRole,
      @"scrollbar" : NSAccessibilityScrollBarRole,
      @"search" : NSAccessibilityTextFieldRole,
      @"spinbutton" : NSAccessibilityIncrementorRole,
      @"summary" : NSAccessibilityStaticTextRole,
      @"switch" : NSAccessibilityCheckBoxRole,
      @"tab" : NSAccessibilityButtonRole,
      @"tablist" : NSAccessibilityTabGroupRole,
      @"text" : NSAccessibilityStaticTextRole,
      @"textbox" : NSAccessibilityTextFieldRole,
      @"timer" : NSAccessibilityStaticTextRole,
      @"toolbar" : NSAccessibilityToolbarRole,
      @"disclosure" : NSAccessibilityDisclosureTriangleRole,
      @"group" : NSAccessibilityGroupRole,
      @"list" : NSAccessibilityListRole,
      @"popupbutton" : NSAccessibilityPopUpButtonRole,
      @"menubutton" : NSAccessibilityMenuButtonRole,
      @"table" : NSAccessibilityTableRole,
    };
  });

  NSAccessibilityRole accessibilityRole =
      useAriaMappings ? ariaRoleToNSAccessibilityRole[role] : traitOrRoleToAccessibilityRole[role];
  if (accessibilityRole == nil && useAriaMappings) {
    accessibilityRole = traitOrRoleToAccessibilityRole[role];
  }
  return accessibilityRole ?: NSAccessibilityUnknownRole;
}

// Matches Paper (`-[RCTViewManager updateAccessibilityRole:withDefaultView:]`): `role` takes precedence over
// `accessibilityRole`, and the element's default role is used when neither is set.
static NSAccessibilityRole RCTAccessibilityRoleFromViewProps(const ViewProps &props, NSView *element)
{
  if (props.role.value_or(Role::None) != Role::None) {
    return RCTAccessibilityRoleFromString(RCTNSStringFromString(toString(*props.role)), YES);
  }
  if (!props.accessibilityRole.empty()) {
    return RCTAccessibilityRoleFromString(RCTNSStringFromString(props.accessibilityRole), NO);
  }
  NSAccessibilityRole traitsRole =
      RCTAccessibilityRoleFromTraits(RCTUIAccessibilityTraitsFromAccessibilityTraits(props.accessibilityTraits));
  if (![traitsRole isEqualToString:NSAccessibilityUnknownRole]) {
    return traitsRole;
  }
  return RCTDefaultAccessibilityRoleForElement(element);
}

// Setting an NSAccessibility state property makes AppKit advertise that attribute, so like Paper
// (`-[RCTView isAccessibilitySelectorAllowed:]`) only expose a state when JS provides it. `disabled` and `selected` are
// plain bools in `AccessibilityState`, so they count as provided whenever `accessibilityState` is set.
static BOOL RCTViewPropsProvideAccessibilityEnabled(const ViewProps &props)
{
  const auto traits = RCTUIAccessibilityTraitsFromAccessibilityTraits(props.accessibilityTraits);
  return props.accessibilityState.has_value() || (traits & RCTUIAccessibilityTraitNotEnabled) != 0;
}

static BOOL RCTViewPropsProvideAccessibilitySelected(const ViewProps &props)
{
  const auto traits = RCTUIAccessibilityTraitsFromAccessibilityTraits(props.accessibilityTraits);
  return props.accessibilityState.has_value() || (traits & RCTUIAccessibilityTraitSelected) != 0;
}

static BOOL RCTViewPropsProvideAccessibilityExpanded(const ViewProps &props)
{
  return props.accessibilityState.has_value() && props.accessibilityState->expanded.has_value();
}
#endif // macOS]

#if !TARGET_OS_TV && !TARGET_OS_OSX // [macOS]
// iOS Full Keyboard Access only focuses a view when it is an accessibility
// element that also exposes an interactive trait. Views that surface their
// interactivity through a grouping accessibility element (rather than the
// underlying control) are otherwise skipped by the focus engine, leaving
// keyboard-only users unable to reach them.
//
// The trait mask alone is not sufficient, because it is a lossy projection of
// the role: `checkbox`, `radio`, `combobox`, `menuitem`, `spinbutton`, `tab`
// and friends deliberately carry no interactive trait, since VoiceOver conveys
// them through `accessibilityValue` instead. The role is therefore consulted
// as well, otherwise those controls stay unreachable by keyboard.
static BOOL RCTViewIsInteractiveAccessibilityElement(UIView *view, const ViewProps &props)
{
  if (!view.isAccessibilityElement) {
    return NO;
  }

  UIAccessibilityTraits interactiveTraits = UIAccessibilityTraitButton | UIAccessibilityTraitLink |
      UIAccessibilityTraitSearchField | UIAccessibilityTraitKeyboardKey | UIAccessibilityTraitAdjustable;
  if ((view.accessibilityTraits & interactiveTraits) != 0) {
    return YES;
  }

  // `role` wins over the legacy `accessibilityRole` when both are set, matching
  // how the traits themselves are resolved.
  if (props.role.value_or(Role::None) != Role::None) {
    static const std::unordered_set<Role> interactiveRoles{
        Role::Button,
        Role::Checkbox,
        Role::Combobox,
        Role::Link,
        Role::Menuitem,
        Role::Option,
        Role::Radio,
        Role::Searchbox,
        Role::Slider,
        Role::Spinbutton,
        Role::Switch,
        Role::Tab,
        Role::Treeitem};
    return interactiveRoles.contains(*props.role);
  }

  static const std::unordered_set<std::string_view> interactiveAccessibilityRoles{
      "adjustable",
      "button",
      "checkbox",
      "combobox",
      "dropdownlist",
      "imagebutton",
      "keyboardkey",
      "link",
      "menuitem",
      "radio",
      "search",
      "spinbutton",
      "switch",
      "tab",
      "togglebutton"};
  return interactiveAccessibilityRoles.contains(props.accessibilityRole);
}
#endif

@implementation RCTViewComponentView {
  RCTPlatformColor *_backgroundColor; // [macOS]
  CALayer *_backgroundColorLayer;
  __weak CALayer *_borderLayer;
  CALayer *_outlineLayer;
  NSMutableArray<CALayer *> *_boxShadowLayers;
  CALayer *_filterLayer;
  NSMutableArray<CALayer *> *_backgroundImageLayers;
  BOOL _needsInvalidateLayer;
  BOOL _isJSResponder;
  BOOL _removeClippedSubviews;
#if TARGET_OS_OSX // [macOS
  BOOL _hasMouseOver;
  BOOL _hasClipViewBoundsObserver;
  NSTrackingArea *_trackingArea;
  BOOL _allowsVibrancy;
  RCTViewAccessibilityElement *_axElementDescribingSelf;
  CATransform3D _requestedTransform3D;
#endif // macOS]
  NSMutableArray<RCTUIView *> *_reactSubviews; // [macOS]
  NSSet<NSString *> *_Nullable _propKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN;
  RCTUIView *_containerView; // [macOS]
  BOOL _useCustomContainerView;
  NSMutableSet<NSString *> *_accessibilityOrderNativeIDs;
  RCTSwiftUIContainerViewWrapper *_swiftUIWrapper;
  BOOL _focusable;
  std::shared_ptr<ImageManager> _imageManager;
  RCTBackgroundImageURLLoader *_backgroundImageURLLoader;
}

#ifdef RCT_DYNAMIC_FRAMEWORKS
+ (void)load
{
  [RCTComponentViewFactory.currentComponentViewFactory registerComponentViewClass:self];
}
#endif

- (instancetype)initWithFrame:(CGRect)frame
{
  if (self = [super initWithFrame:frame]) {
    _props = ViewShadowNode::defaultSharedProps();
    _reactSubviews = [NSMutableArray new];
#if !TARGET_OS_OSX && !TARGET_OS_TV // [macOS]
    self.multipleTouchEnabled = YES;
#endif // [macOS]
    _useCustomContainerView = NO;
    _removeClippedSubviews = NO;
#if TARGET_OS_OSX // [macOS
    _allowsVibrancy = NO;
    _requestedTransform3D = CATransform3DIdentity;
    self.mouseDownCanMoveWindow = YES;
#endif // macOS]
  }
  return self;
}

- (facebook::react::Props::Shared)props
{
  return _props;
}

#if !TARGET_OS_OSX // [macOS]
- (void)setContentView:(RCTUIView *)contentView // [macOS]
#else // [macOS
- (void)setContentView:(RCTPlatformView *)contentView // [macOS]
#endif // macOS]
{
  if (_contentView) {
    [_contentView removeFromSuperview];
  }

  _contentView = contentView;

  if (_contentView) {
    [self.currentContainerView addSubview:_contentView];
    _contentView.frame = RCTCGRectFromRect(_layoutMetrics.getContentFrame());
#if TARGET_OS_OSX // [macOS
    _contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
#endif // macOS]
    [self addSubview:_contentView];
  }
}

// Rejects hits against views whose 2D transform collapses an axis (e.g. `scaleX: 0`,
// `scaleY: 0`, or any other non-invertible affine). Such views are visually degenerate, and
// UIKit's `-convertPoint:fromView:` falls back to the original matrix when
// `CGAffineTransformInvert` can't invert, so without this check the degenerate transform is
// applied to the touch point and the view can still register hits along the collapsed axis.
static BOOL RCTLayerTransformCollapsesAxis(CALayer *layer)
{
  CATransform3D t = layer.transform;
  // Determinant of the 2x2 projection onto the XY plane. Anything non-zero is invertible; we
  // treat values within float epsilon as zero to avoid numerical issues near machine precision.
  CGFloat det = t.m11 * t.m22 - t.m12 * t.m21;
  return fabs(det) < (CGFloat)1e-6;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event
{
  if (RCTLayerTransformCollapsesAxis(self.layer)) {
    return NO;
  }
  if (UIEdgeInsetsEqualToEdgeInsets(self.hitTestEdgeInsets, UIEdgeInsetsZero)) {
    return [super pointInside:point withEvent:event];
  }
  CGRect hitFrame = UIEdgeInsetsInsetRect(self.bounds, self.hitTestEdgeInsets);
  return CGRectContainsPoint(hitFrame, point);
}

- (RCTPlatformColor *)backgroundColor // [macOS]
{
  return _backgroundColor;
}

- (void)setBackgroundColor:(RCTPlatformColor *)backgroundColor // [macOS]
{
  _backgroundColor = backgroundColor;
}

#if TARGET_OS_OSX // [macOS
- (void)resetCursorRects
{
  [self discardCursorRects];
  if (_props->cursor != Cursor::Auto)
  {
    NSCursor *cursor = NSCursorFromRCTCursor(RCTCursorFromCursor(_props->cursor));
    [self addCursorRect:self.bounds cursor:cursor];
  }
}

- (BOOL)allowsVibrancy
{
  return _allowsVibrancy;
}
#endif // macOS]

#if !TARGET_OS_OSX // [macOS]
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection
{
  [super traitCollectionDidChange:previousTraitCollection];

  if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
    [self invalidateLayer];
  }
}
#else // [macOS
- (void)viewDidChangeEffectiveAppearance
{
  [super viewDidChangeEffectiveAppearance];

  [self invalidateLayer];
}
#endif // macOS]

#pragma mark - RCTComponentViewProtocol

+ (ComponentDescriptorProvider)componentDescriptorProvider
{
  RCTAssert(
      self == [RCTViewComponentView class],
      @"`+[RCTComponentViewProtocol componentDescriptorProvider]` must be implemented for all subclasses (and `%@` particularly).",
      NSStringFromClass([self class]));
  return concreteComponentDescriptorProvider<ViewComponentDescriptor>();
}

- (void)mountChildComponentView:(RCTUIView<RCTComponentViewProtocol> *)childComponentView index:(NSInteger)index // [macOS]
{
  RCTAssert(
      childComponentView.superview == nil,
      @"Attempt to mount already mounted component view. (parent: %@, child: %@, index: %@, existing parent: %@)",
      self,
      childComponentView,
      @(index),
      @([childComponentView.superview tag]));

  if (_removeClippedSubviews) {
    [_reactSubviews insertObject:childComponentView atIndex:index];
  } else {
    [self.currentContainerView insertSubview:childComponentView atIndex:index];
  }
}

- (void)unmountChildComponentView:(RCTUIView<RCTComponentViewProtocol> *)childComponentView index:(NSInteger)index // [macOS]
{
  if (_removeClippedSubviews) {
    [_reactSubviews removeObjectAtIndex:index];
  } else {
    // This getter can migrate children from a recycled clipping container.
    // Reconcile before reading superview, even when assertions are disabled.
    [[maybe_unused]] RCTPlatformView *containerView = self.currentContainerView; // [macOS]
    RCTAssert(
        childComponentView.superview != nil,
        @"Attempt to unmount a view which is not mounted. (parent: %@, child: %@, index: %@)",
        self,
        childComponentView,
        @(index));
    RCTAssert(
        childComponentView.superview == containerView,
        @"Attempt to unmount a view which is mounted inside a different view. (parent: %@, child: %@, index: %@, existing parent: %@)",
        self,
        childComponentView,
        @(index),
        @([childComponentView.superview tag]));
#ifndef NS_BLOCK_ASSERTIONS
    NSArray<RCTPlatformView *> *containerSubviews = containerView.subviews; // [macOS]
    BOOL isIndexInBounds = index >= 0 && (NSUInteger)index < containerSubviews.count;
    RCTAssert(
        isIndexInBounds && [containerSubviews objectAtIndex:index] == childComponentView,
        @"Attempt to unmount a view which has a different index. (parent: %@, child: %@, index: %@, actual index: %@, tag at index: %@)",
        self,
        childComponentView,
        @(index),
        @([containerSubviews indexOfObject:childComponentView]),
        isIndexInBounds ? @([[containerSubviews objectAtIndex:index] tag]) : @"out of bounds");
#endif
  }

  [childComponentView removeFromSuperview];
}

- (void)_updateRemoveClippedSubviewsState
{
  if (_removeClippedSubviews) {
    // Toggled ON: populate _reactSubviews from the current view hierarchy.
    // Actual clipping will happen on the next scroll event.
    RCTAssert(
        _reactSubviews.count == 0,
        @"_reactSubviews should be empty when toggling removeClippedSubviews on. (view: %@, count: %@)",
        self,
        @(_reactSubviews.count));
    if (self.currentContainerView.subviews.count > 0) {
      _reactSubviews = [NSMutableArray arrayWithArray:self.currentContainerView.subviews];
    }
  } else {
    // Toggled OFF: re-mount all children in the correct order, then clear the tracking array.
    // addSubview: on an already-present child moves it to the front, so iterating in order
    // produces the correct subview ordering.
    for (RCTUIView *view in _reactSubviews) { // [macOS]
      [self.currentContainerView addSubview:view];
    }
    [_reactSubviews removeAllObjects];
  }
}

- (void)updateClippedSubviewsWithClipRect:(CGRect)clipRect relativeToView:(RCTUIView *)clipView // [macOS]
{
  if (!_removeClippedSubviews) {
    // Use default behavior if unmounting is disabled
    return [super updateClippedSubviewsWithClipRect:clipRect relativeToView:clipView];
  }

  if (_reactSubviews.count == 0) {
    // Do nothing if we have no subviews
    return;
  }

  if (CGSizeEqualToSize(self.bounds.size, CGSizeZero)) {
    // Do nothing if layout hasn't happened yet
    return;
  }

  // Convert clipping rect to local coordinates
  clipRect = [clipView convertRect:clipRect toView:self];

  // Mount / unmount views
  for (RCTUIView *view in _reactSubviews) { // [macOS]
    if (CGRectIntersectsRect(clipRect, view.frame)) {
      // View is at least partially visible, so remount it if unmounted
      [self.currentContainerView addSubview:view];
      // View is visible, update clipped subviews
      [view updateClippedSubviewsWithClipRect:clipRect relativeToView:self];
    } else if (view.superview) {
      // View is completely outside the clipRect, so unmount it
      [view removeFromSuperview];
    }
  }
}

- (void)updateProps:(const Props::Shared &)props oldProps:(const Props::Shared &)oldProps
{
  RCTAssert(props, @"`props` must not be `null`.");

#ifndef NS_BLOCK_ASSERTIONS
  auto propsRawPtr = _props.get();
  RCTAssert(
      propsRawPtr &&
          ([self class] == [RCTViewComponentView class] ||
           typeid(*propsRawPtr).hash_code() != typeid(const ViewProps).hash_code()),
      @"`RCTViewComponentView` subclasses (and `%@` particularly) must setup `_props`"
       " instance variable with a default value in the constructor.",
      NSStringFromClass([self class]));
#endif

  const auto &oldViewProps = static_cast<const ViewProps &>(*_props);
  const auto &newViewProps = static_cast<const ViewProps &>(*props);

  BOOL needsInvalidateLayer = NO;

  // `opacity`
  if (oldViewProps.opacity != newViewProps.opacity &&
      ![_propKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN containsObject:@"opacity"]) {
    self.layer.opacity = (float)newViewProps.opacity;
    // `invalidateLayer` only reads the opacity to combine it with `filter`.
    if (!newViewProps.filter.empty()) {
      needsInvalidateLayer = YES;
    }
  }

  // Disable `removeClippedSubviews` when Fabric View Culling is enabled.
  if (!ReactNativeFeatureFlags::enableViewCulling()) {
    // Compare against the current state, not `_props`: `prepareForRecycle` resets
    // `_removeClippedSubviews` but keeps `_props`.
    if (_removeClippedSubviews != newViewProps.removeClippedSubviews) {
      _removeClippedSubviews = newViewProps.removeClippedSubviews;
      [self _updateRemoveClippedSubviewsState];
    }
  }

  // `backgroundColor`
  if (oldViewProps.backgroundColor != newViewProps.backgroundColor) {
    self.backgroundColor = RCTUIColorFromSharedColor(newViewProps.backgroundColor); // [macOS]
    needsInvalidateLayer = YES;
  }

  // `shadowColor`
  if (oldViewProps.shadowColor != newViewProps.shadowColor) {
    RCTPlatformColor *shadowColor = RCTUIColorFromSharedColor(newViewProps.shadowColor); // [macOS]
    self.layer.shadowColor = shadowColor.CGColor;
    needsInvalidateLayer = YES;
  }

  // `shadowOffset`
  if (oldViewProps.shadowOffset != newViewProps.shadowOffset) {
    self.layer.shadowOffset = RCTCGSizeFromSize(newViewProps.shadowOffset);
    needsInvalidateLayer = YES;
  }

  // `shadowOpacity`
  if (oldViewProps.shadowOpacity != newViewProps.shadowOpacity) {
    self.layer.shadowOpacity = (float)newViewProps.shadowOpacity;
    needsInvalidateLayer = YES;
  }

  // `shadowRadius`
  if (oldViewProps.shadowRadius != newViewProps.shadowRadius) {
    self.layer.shadowRadius = (CGFloat)newViewProps.shadowRadius;
    needsInvalidateLayer = YES;
  }

  // `backfaceVisibility`
  if (oldViewProps.backfaceVisibility != newViewProps.backfaceVisibility) {
    self.layer.doubleSided = newViewProps.backfaceVisibility == BackfaceVisibility::Visible;
  }

  // `cursor`
  if (oldViewProps.cursor != newViewProps.cursor) {
    needsInvalidateLayer = YES;
  }

  // `shouldRasterize`
  if (oldViewProps.shouldRasterize != newViewProps.shouldRasterize) {
    self.layer.shouldRasterize = newViewProps.shouldRasterize;
#if !TARGET_OS_OSX // [macOS]
    self.layer.rasterizationScale = newViewProps.shouldRasterize ? self.traitCollection.displayScale : 1.0;
#else // [macOS
    self.layer.rasterizationScale = 1.0;
#endif // macOS]
  }

  // `pointerEvents`
  if (oldViewProps.pointerEvents != newViewProps.pointerEvents) {
    self.userInteractionEnabled = newViewProps.pointerEvents != PointerEventsMode::None;
  }

  // `transform`
  if ((oldViewProps.transform != newViewProps.transform ||
       oldViewProps.transformOrigin != newViewProps.transformOrigin) &&
      ![_propKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN containsObject:@"transform"]) {
    auto newTransform = newViewProps.resolveTransform(_layoutMetrics);
    CATransform3D caTransform = RCTCATransform3DFromTransformMatrix(newTransform);
#if !TARGET_OS_OSX // [macOS]
    self.layer.transform = caTransform;
#else // [macOS
    self.transform3D = caTransform;
#endif // macOS]

    // Enable edge antialiasing in rotation, skew, or perspective transforms
    self.layer.allowsEdgeAntialiasing = caTransform.m12 != 0.0f || caTransform.m21 != 0.0f || caTransform.m34 != 0.0f;
  }

  // `hitSlop`
  if (oldViewProps.hitSlop != newViewProps.hitSlop) {
    self.hitTestEdgeInsets = {
        -newViewProps.hitSlop.top,
        -newViewProps.hitSlop.left,
        -newViewProps.hitSlop.bottom,
        -newViewProps.hitSlop.right};
  }

#if !TARGET_OS_OSX // [macOS]
  // `onSafeAreaInsetsChange`. Re-armed whenever the prop is set rather than on
  // its transition: `oldViewProps` comes from `_props`, which a recycled view
  // keeps from its previous occupant, so `!old && new` would miss a reuse.
  if (newViewProps.onSafeAreaInsetsChange) {
    [self setNeedsLayout];
  } else if (oldViewProps.onSafeAreaInsetsChange) {
    [self _setLastSentSafeAreaInsets:nil];
  }
#endif // [macOS]

  // `overflow`
  if (oldViewProps.getClipsContentToBounds() != newViewProps.getClipsContentToBounds()) {
    self.currentContainerView.clipsToBounds = newViewProps.getClipsContentToBounds();
    needsInvalidateLayer = YES;
  }

  // `border`
  if (oldViewProps.borderStyles != newViewProps.borderStyles || oldViewProps.borderRadii != newViewProps.borderRadii ||
      oldViewProps.borderColors != newViewProps.borderColors ||
      oldViewProps.borderCurves != newViewProps.borderCurves) {
    needsInvalidateLayer = YES;
  }

  // `outline`
  if (oldViewProps.outlineStyle != newViewProps.outlineStyle ||
      oldViewProps.outlineColor != newViewProps.outlineColor ||
      oldViewProps.outlineOffset != newViewProps.outlineOffset ||
      oldViewProps.outlineWidth != newViewProps.outlineWidth) {
    needsInvalidateLayer = YES;
  }

  // `nativeId`
  if (oldViewProps.nativeId != newViewProps.nativeId) {
    self.nativeId = RCTNSStringFromStringNilIfEmpty(newViewProps.nativeId);
  }

  // `accessible`
  if (oldViewProps.accessible != newViewProps.accessible) {
#if !TARGET_OS_OSX // [macOS]
    self.accessibilityElement.isAccessibilityElement = newViewProps.accessible;
#else // [macOS
    self.accessibilityElement.accessibilityElement = newViewProps.accessible;
#endif // macOS]
  }

  // `accessibilityLabel`
  if (oldViewProps.accessibilityLabel != newViewProps.accessibilityLabel) {
    self.accessibilityElement.accessibilityLabel = RCTNSStringFromStringNilIfEmpty(newViewProps.accessibilityLabel);
  }

#if !TARGET_OS_OSX // [macOS]
  // `accessibilityLanguage`
  if (oldViewProps.accessibilityLanguage != newViewProps.accessibilityLanguage) {
    self.accessibilityElement.accessibilityLanguage =
        RCTNSStringFromStringNilIfEmpty(newViewProps.accessibilityLanguage);
  }
#endif // [macOS]

  // `accessibilityHint`
  if (oldViewProps.accessibilityHint != newViewProps.accessibilityHint) {
#if !TARGET_OS_OSX // [macOS]
    self.accessibilityElement.accessibilityHint = RCTNSStringFromStringNilIfEmpty(newViewProps.accessibilityHint);
#else // [macOS
    self.accessibilityElement.accessibilityHelp = RCTNSStringFromStringNilIfEmpty(newViewProps.accessibilityHint);
#endif // macOS]
  }

#if !TARGET_OS_OSX // [macOS]
  // `accessibilityViewIsModal`
  if (oldViewProps.accessibilityViewIsModal != newViewProps.accessibilityViewIsModal) {
    self.accessibilityElement.accessibilityViewIsModal = newViewProps.accessibilityViewIsModal;
  }

  // `accessibilityElementsHidden`
  if (oldViewProps.accessibilityElementsHidden != newViewProps.accessibilityElementsHidden) {
    self.accessibilityElement.accessibilityElementsHidden = newViewProps.accessibilityElementsHidden;
  }

  // `accessibilityShowsLargeContentViewer`
  if (oldViewProps.accessibilityShowsLargeContentViewer != newViewProps.accessibilityShowsLargeContentViewer) {
#if !TARGET_OS_TV
    if (@available(iOS 13.0, *)) {
      if (newViewProps.accessibilityShowsLargeContentViewer) {
        self.showsLargeContentViewer = YES;
        UILargeContentViewerInteraction *interaction = [[UILargeContentViewerInteraction alloc] init];
        [self addInteraction:interaction];
      } else {
        self.showsLargeContentViewer = NO;
      }
    }
#endif
  }

  // `accessibilityLargeContentTitle`
  if (oldViewProps.accessibilityLargeContentTitle != newViewProps.accessibilityLargeContentTitle) {
#if !TARGET_OS_TV
    if (@available(iOS 13.0, *)) {
      self.largeContentTitle = RCTNSStringFromStringNilIfEmpty(newViewProps.accessibilityLargeContentTitle);
    }
#endif
  }
#endif // [macOS]

  // `accessibilityOrder`
  if (oldViewProps.accessibilityOrder != newViewProps.accessibilityOrder &&
      ReactNativeFeatureFlags::enableAccessibilityOrder()) {
    // Creating a set since a lot of logic requires lookups in here. However,
    // we still need to preserve the orginal order. So just read from props
    // if need to access that
    _accessibilityOrderNativeIDs = [NSMutableSet new];
    for (const std::string &childId : newViewProps.accessibilityOrder) {
      [_accessibilityOrderNativeIDs addObject:RCTNSStringFromString(childId)];
    }

    // If we are prop updating and have children we can go ahead and assign this prop.
    // Otherwise, we might not have children attached yet and need to wait before then.
    if (self.currentContainerView.subviews.count > 0) {
      [self updateAccessibilityElements];
    }
  }

#if !TARGET_OS_OSX // [macOS]
  // `accessibilityTraits`
  if (oldViewProps.accessibilityTraits != newViewProps.accessibilityTraits) {
    self.accessibilityElement.accessibilityTraits =
        RCTUIAccessibilityTraitsFromAccessibilityTraits(newViewProps.accessibilityTraits);
  }
#else // [macOS
  // `role`, `accessibilityRole` and `accessibilityTraits`
  // NSAccessibility has no traits, so all three resolve to a single role on the accessibility element.
  // Role props can change without accessibilityTraits changing, so check all three.
  if (oldViewProps.role != newViewProps.role || oldViewProps.accessibilityRole != newViewProps.accessibilityRole ||
      oldViewProps.accessibilityTraits != newViewProps.accessibilityTraits) {
    self.accessibilityElement.accessibilityRole =
        RCTAccessibilityRoleFromViewProps(newViewProps, self.accessibilityElement);
  }

  // `accessibilityState`
  // `disabled` and `selected` can also come from the NotEnabled and Selected traits. Only update a state that is, or
  // was, provided so that elements without it do not start advertising it.
  if (oldViewProps.accessibilityState != newViewProps.accessibilityState ||
      oldViewProps.accessibilityTraits != newViewProps.accessibilityTraits) {
    const auto accessibilityState = newViewProps.accessibilityState.value_or(AccessibilityState{});
    const auto traits = RCTUIAccessibilityTraitsFromAccessibilityTraits(newViewProps.accessibilityTraits);
    if (RCTViewPropsProvideAccessibilityEnabled(newViewProps) ||
        RCTViewPropsProvideAccessibilityEnabled(oldViewProps)) {
      self.accessibilityElement.accessibilityEnabled =
          !accessibilityState.disabled && (traits & RCTUIAccessibilityTraitNotEnabled) == 0;
    }
    if (RCTViewPropsProvideAccessibilitySelected(newViewProps) ||
        RCTViewPropsProvideAccessibilitySelected(oldViewProps)) {
      self.accessibilityElement.accessibilitySelected =
          accessibilityState.selected || (traits & RCTUIAccessibilityTraitSelected) != 0;
    }
    if (RCTViewPropsProvideAccessibilityExpanded(newViewProps) ||
        RCTViewPropsProvideAccessibilityExpanded(oldViewProps)) {
      self.accessibilityElement.accessibilityExpanded = accessibilityState.expanded.value_or(false);
    }
  }

  if (_axElementDescribingSelf != nil) {
    [self updateAXElementDescribingSelfFromProps:oldViewProps toProps:newViewProps];
  }
#endif // macOS]

#if !TARGET_OS_OSX // [macOS]
  // `accessibilityIgnoresInvertColors`
  if (oldViewProps.accessibilityIgnoresInvertColors != newViewProps.accessibilityIgnoresInvertColors) {
    self.accessibilityIgnoresInvertColors = newViewProps.accessibilityIgnoresInvertColors;
  }
#endif // [macOS]

  // `accessibilityValue`
  if (oldViewProps.accessibilityValue != newViewProps.accessibilityValue) {
    if (newViewProps.accessibilityValue.text.has_value()) {
      self.accessibilityElement.accessibilityValue =
          RCTNSStringFromStringNilIfEmpty(newViewProps.accessibilityValue.text.value());
    } else if (
        newViewProps.accessibilityValue.now.has_value() && newViewProps.accessibilityValue.min.has_value() &&
        newViewProps.accessibilityValue.max.has_value()) {
      CGFloat min = newViewProps.accessibilityValue.min.value();
      CGFloat max = newViewProps.accessibilityValue.max.value();
      CGFloat now = newViewProps.accessibilityValue.now.value();
      if (min < max && min <= now && now <= max) {
        self.accessibilityElement.accessibilityValue =
            [NSNumberFormatter localizedStringFromNumber:@((now - min) / (max - min))
                                             numberStyle:NSNumberFormatterPercentStyle];
      } else {
        self.accessibilityElement.accessibilityValue = nil;
      }
    } else {
      self.accessibilityElement.accessibilityValue = nil;
    }
  }

#if !TARGET_OS_OSX // [macOS]
  if (oldViewProps.accessibilityRespondsToUserInteraction != newViewProps.accessibilityRespondsToUserInteraction) {
    self.accessibilityElement.accessibilityRespondsToUserInteraction =
        newViewProps.accessibilityRespondsToUserInteraction;
  }
#endif // [macOS]

  // `testId`
  if (oldViewProps.testId != newViewProps.testId) {
    SEL setAccessibilityIdentifierSelector = @selector(setAccessibilityIdentifier:);
    NSString *identifier = RCTNSStringFromString(newViewProps.testId);
    if ([self.accessibilityElement respondsToSelector:setAccessibilityIdentifierSelector]) {
      RCTPlatformView *accessibilityView = (RCTPlatformView *)self.accessibilityElement; // [macOS]
      accessibilityView.accessibilityIdentifier = identifier;
    } else {
      self.accessibilityIdentifier = identifier;
    }
  }

  // `filter`
  if (oldViewProps.filter != newViewProps.filter) {
    needsInvalidateLayer = YES;
  }

  // `focusable`
#if TARGET_OS_TV
  if (oldViewProps.focusable != newViewProps.focusable) {
    _focusable = (bool)newViewProps.focusable;
  }
#endif

  // `mixBlendMode`
  if (oldViewProps.mixBlendMode != newViewProps.mixBlendMode) {
    switch (newViewProps.mixBlendMode) {
      case BlendMode::Multiply:
        self.layer.compositingFilter = @"multiplyBlendMode";
        break;
      case BlendMode::Screen:
        self.layer.compositingFilter = @"screenBlendMode";
        break;
      case BlendMode::Overlay:
        self.layer.compositingFilter = @"overlayBlendMode";
        break;
      case BlendMode::Darken:
        self.layer.compositingFilter = @"darkenBlendMode";
        break;
      case BlendMode::Lighten:
        self.layer.compositingFilter = @"lightenBlendMode";
        break;
      case BlendMode::ColorDodge:
        self.layer.compositingFilter = @"colorDodgeBlendMode";
        break;
      case BlendMode::ColorBurn:
        self.layer.compositingFilter = @"colorBurnBlendMode";
        break;
      case BlendMode::HardLight:
        self.layer.compositingFilter = @"hardLightBlendMode";
        break;
      case BlendMode::SoftLight:
        self.layer.compositingFilter = @"softLightBlendMode";
        break;
      case BlendMode::Difference:
        self.layer.compositingFilter = @"differenceBlendMode";
        break;
      case BlendMode::Exclusion:
        self.layer.compositingFilter = @"exclusionBlendMode";
        break;
      case BlendMode::Hue:
        self.layer.compositingFilter = @"hueBlendMode";
        break;
      case BlendMode::Saturation:
        self.layer.compositingFilter = @"saturationBlendMode";
        break;
      case BlendMode::Color:
        self.layer.compositingFilter = @"colorBlendMode";
        break;
      case BlendMode::Luminosity:
        self.layer.compositingFilter = @"luminosityBlendMode";
        break;
      case BlendMode::PlusLighter:
        self.layer.compositingFilter = @"linearDodgeBlendMode";
        break;
      case BlendMode::Normal:
        self.layer.compositingFilter = nil;
        break;
    }
  }

  // `backgroundImage`
  if (oldViewProps.backgroundImage != newViewProps.backgroundImage ||
      oldViewProps.backgroundPosition != newViewProps.backgroundPosition ||
      oldViewProps.backgroundRepeat != newViewProps.backgroundRepeat ||
      oldViewProps.backgroundSize != newViewProps.backgroundSize) {
    needsInvalidateLayer = YES;
  }

  // `boxShadow`
  if (oldViewProps.boxShadow != newViewProps.boxShadow) {
    needsInvalidateLayer = YES;
  }

#if TARGET_OS_OSX // [macOS
  // `acceptsFirstMouse`
  if (oldViewProps.acceptsFirstMouse != newViewProps.acceptsFirstMouse) {
    self.acceptsFirstMouse = newViewProps.acceptsFirstMouse;
  }

  // `mouseDownCanMoveWindow`
  if (oldViewProps.mouseDownCanMoveWindow != newViewProps.mouseDownCanMoveWindow) {
    self.mouseDownCanMoveWindow = newViewProps.mouseDownCanMoveWindow;
  }

  // `allowsVibrancy`
  if (oldViewProps.allowsVibrancy != newViewProps.allowsVibrancy) {
    _allowsVibrancy = newViewProps.allowsVibrancy;
  }

    // `draggedTypes`
  if (oldViewProps.draggedTypes != newViewProps.draggedTypes) {
    if (!oldViewProps.draggedTypes.empty()) {
      [self unregisterDraggedTypes];
    }

    if (!newViewProps.draggedTypes.empty()) {
      NSMutableArray<NSPasteboardType> *pasteboardTypes = [NSMutableArray arrayWithCapacity:newViewProps.draggedTypes.size()];
      for (const auto &draggedType : newViewProps.draggedTypes) {
        if (draggedType == "fileUrl") {
          [pasteboardTypes addObject:NSFilenamesPboardType];
        } else if (draggedType == "image") {
          [pasteboardTypes addObject:NSPasteboardTypePNG];
          [pasteboardTypes addObject:NSPasteboardTypeTIFF];
        } else if (draggedType == "string") {
          [pasteboardTypes addObject:NSPasteboardTypeString];
        }
      }
      [self registerForDraggedTypes:pasteboardTypes];
    }
  }

  // `tooltip`
  if (oldViewProps.tooltip != newViewProps.tooltip) {
    if (newViewProps.tooltip.has_value()) {
      self.toolTip = RCTNSStringFromStringNilIfEmpty(newViewProps.tooltip.value());
    } else {
      self.toolTip = nil;
    }
  }
#endif // macOS]

  _needsInvalidateLayer = _needsInvalidateLayer || needsInvalidateLayer;

  _props = std::static_pointer_cast<const ViewProps>(props);
}

- (void)updateEventEmitter:(const EventEmitter::Shared &)eventEmitter
{
  assert(std::dynamic_pointer_cast<const ViewEventEmitter>(eventEmitter));
  _eventEmitter = std::static_pointer_cast<const ViewEventEmitter>(eventEmitter);
}

- (void)updateLayoutMetrics:(const LayoutMetrics &)layoutMetrics
           oldLayoutMetrics:(const LayoutMetrics &)oldLayoutMetrics
{
  // Using stored `_layoutMetrics` as `oldLayoutMetrics` here to avoid
  // re-applying individual sub-values which weren't changed.
  [super updateLayoutMetrics:layoutMetrics oldLayoutMetrics:_layoutMetrics];

  // Capture the frame size that was used by updateProps to resolve the
  // transform, before overwriting _layoutMetrics. This is important because
  // _layoutMetrics may be stale (e.g., from a recycled view) and differ from
  // the oldLayoutMetrics parameter (which comes from the shadow tree).
  auto previousFrameSize = _layoutMetrics.frame.size;

  // A relayout that only moves the view leaves everything `invalidateLayer`
  // derives unchanged, since it works in the view's own coordinates. The hover
  // shape is the exception: iOS evaluates it in the superview's space.
  auto movedLayoutMetrics = layoutMetrics;
  movedLayoutMetrics.frame.origin = _layoutMetrics.frame.origin;
  BOOL const onlyMoved = movedLayoutMetrics == _layoutMetrics;
  _layoutMetrics = layoutMetrics;
  if (!onlyMoved || _props->cursor == Cursor::Pointer) {
    _needsInvalidateLayer = YES;
  }

  _borderLayer.frame = self.layer.bounds;

  if (_contentView) {
    _contentView.frame = RCTCGRectFromRect(_layoutMetrics.getContentFrame());
  }

  if (_containerView) {
    _containerView.frame = CGRectMake(0, 0, self.layer.bounds.size.width, self.layer.bounds.size.height);
  }

  if (_backgroundColorLayer) {
    _backgroundColorLayer.frame = CGRectMake(0, 0, self.layer.bounds.size.width, self.layer.bounds.size.height);
  }

  // Recompute the transform whenever the layout size differs from what was
  // used in updateProps. Using previousFrameSize (the stored _layoutMetrics)
  // instead of the oldLayoutMetrics parameter ensures correctness even when
  // the view was recycled with stale dimensions.
  if ((_props->transformOrigin.isSet() || !_props->transform.operations.empty()) &&
      layoutMetrics.frame.size != previousFrameSize) {
    auto newTransform = _props->resolveTransform(layoutMetrics);
#if !TARGET_OS_OSX // [macOS]
    self.layer.transform = RCTCATransform3DFromTransformMatrix(newTransform);
#else // [macOS
    self.transform3D = RCTCATransform3DFromTransformMatrix(newTransform);
#endif // macOS]
  }

  if (_swiftUIWrapper != nullptr) {
    [_swiftUIWrapper updateLayoutWithBounds:self.bounds];
  }

#if TARGET_OS_OSX // [macOS
  [self applyFrameForSuperview];
  if (_invertsSubviewsHorizontally && layoutMetrics.frame.size.width != oldLayoutMetrics.frame.size.width) {
    [self updateSubviewFramesForHorizontalInversion];
  }
#endif // macOS]
}

#if !TARGET_OS_OSX // [macOS]
#pragma mark - Safe area insets

- (NSValue *_Nullable)_lastSentSafeAreaInsets
{
  return objc_getAssociatedObject(self, _cmd);
}

- (void)_setLastSentSafeAreaInsets:(NSValue *_Nullable)lastSentSafeAreaInsets
{
  objc_setAssociatedObject(
      self, @selector(_lastSentSafeAreaInsets), lastSentSafeAreaInsets, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL RCTEdgeInsetsEqualWithThreshold(UIEdgeInsets lhs, UIEdgeInsets rhs, CGFloat threshold)
{
  return ABS(lhs.left - rhs.left) <= threshold && ABS(lhs.top - rhs.top) <= threshold &&
      ABS(lhs.right - rhs.right) <= threshold && ABS(lhs.bottom - rhs.bottom) <= threshold;
}

// The event is only ever emitted from `layoutSubviews`; everything that might
// have changed the insets merely marks the view as needing layout. This defers
// the emit out of arbitrary call contexts — in particular out of
// `updateProps`, which runs inside the mounting transaction where
// synchronously re-entering React is not safe — while keeping it in the same
// frame: the layout pass runs before the frame is displayed.
- (void)_safeAreaInsetsMayHaveChanged
{
  if (!_eventEmitter) {
    return;
  }

  if (self.window == nil || CGSizeEqualToSize(self.bounds.size, CGSizeZero)) {
    return;
  }

  UIEdgeInsets insets = self.safeAreaInsets;
  NSValue *lastSentSafeAreaInsets = [self _lastSentSafeAreaInsets];
  if (lastSentSafeAreaInsets != nil &&
      RCTEdgeInsetsEqualWithThreshold(insets, lastSentSafeAreaInsets.UIEdgeInsetsValue, 1.0 / RCTScreenScale())) {
    return;
  }

  [self _setLastSentSafeAreaInsets:[NSValue valueWithUIEdgeInsets:insets]];

  static_cast<const ViewEventEmitter &>(*_eventEmitter)
      .onSafeAreaInsetsChange(
          EdgeInsets{
              .left = (Float)insets.left,
              .top = (Float)insets.top,
              .right = (Float)insets.right,
              .bottom = (Float)insets.bottom});
}

- (BOOL)_observesSafeAreaInsets
{
  return static_cast<const ViewProps &>(*_props).onSafeAreaInsetsChange;
}

- (void)safeAreaInsetsDidChange
{
  [super safeAreaInsetsDidChange];
  if ([self _observesSafeAreaInsets]) {
    [self setNeedsLayout];
  }
}

- (void)didMoveToWindow
{
  [super didMoveToWindow];
  if ([self _observesSafeAreaInsets]) {
    [self setNeedsLayout];
  }
}

- (void)layoutSubviews
{
  [super layoutSubviews];
  // Moving or resizing the view changes its insets without
  // `safeAreaInsetsDidChange` firing; that only reports window-level changes.
  if ([self _observesSafeAreaInsets]) {
    [self _safeAreaInsetsMayHaveChanged];
  }
}
#endif // [macOS]

- (BOOL)isJSResponder
{
  return _isJSResponder;
}

- (void)setIsJSResponder:(BOOL)isJSResponder
{
  _isJSResponder = isJSResponder;
}

- (void)finalizeUpdates:(RNComponentViewUpdateMask)updateMask
{
  [super finalizeUpdates:updateMask];
  _useCustomContainerView = [self styleWouldClipOverflowInk];
  if ((updateMask & RNComponentViewUpdateMaskProps) != 0) {
    [self updateBackgroundImageURLRequests];
  }
  if (!_needsInvalidateLayer) {
    return;
  }

  _needsInvalidateLayer = NO;
  [self invalidateLayer];

#if TARGET_OS_OSX // [macOS
  [self updateTrackingAreas];
  [self updateClipViewBoundsObserverIfNeeded];
#endif // macOS]
}

- (void)prepareForRecycle
{
  [super prepareForRecycle];

  // If view was managed by animated, its props need to align with UIView's properties.
  const auto &props = static_cast<const ViewProps &>(*_props);
  if ([_propKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN containsObject:@"transform"]) {
    self.layer.transform = RCTCATransform3DFromTransformMatrix(props.transform);
  }
  if ([_propKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN containsObject:@"opacity"]) {
    self.layer.opacity = (float)props.opacity;
  }

  // Clean up box shadow layers to prevent cross-component contamination
  if (_boxShadowLayers != nullptr) {
    for (CALayer *boxShadowLayer in _boxShadowLayers) {
      [boxShadowLayer removeFromSuperlayer];
    }
    [_boxShadowLayers removeAllObjects];
    _boxShadowLayers = nil;
  }

  // Clean up other visual layers
  [_backgroundColorLayer removeFromSuperlayer];
  _backgroundColorLayer = nil;
  [_borderLayer removeFromSuperlayer];
  _borderLayer = nil;
  [_outlineLayer removeFromSuperlayer];
  _outlineLayer = nil;
  [_filterLayer removeFromSuperlayer];
  _filterLayer = nil;
  [self clearExistingBackgroundImageLayers];
  _backgroundImageURLLoader = nil;

  // Drop the clipping container of the previous owner. Fabric mounts a view's
  // children before it applies that view's props, so a container left in place
  // would receive the next owner's children. With the flag cleared, this getter
  // moves any remaining subviews out and removes the container.
  _useCustomContainerView = NO;
  [self currentContainerView];

#if !TARGET_OS_OSX // [macOS]
  [self _setLastSentSafeAreaInsets:nil];
#endif // [macOS]
  _propKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN = nil;
  _eventEmitter.reset();
  _isJSResponder = NO;
  _removeClippedSubviews = NO;
  _reactSubviews = [NSMutableArray new];
  _layoutMetrics = EmptyLayoutMetrics;
}

- (void)setPropKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN:(NSSet<NSString *> *_Nullable)props
{
  _propKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN = props;
}

- (NSSet<NSString *> *_Nullable)propKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN
{
  return _propKeysManagedByAnimated_DO_NOT_USE_THIS_IS_BROKEN;
}

- (RCTPlatformView *)betterHitTest:(CGPoint)point withEvent:(UIEvent *)event // [macOS]
{
  // This is a classic textbook implementation of `hitTest:` with a couple of improvements:
  //   * It does not stop algorithm if some touch is outside the view
  //     which does not have `clipToBounds` enabled.
  //   * Taking `layer.zIndex` field into an account is not required because
  //     lists of `ShadowView`s are already sorted based on `zIndex` prop.

#if !TARGET_OS_OSX // [macOS]
  if (!self.userInteractionEnabled || self.hidden || self.alpha < 0.01) {
#else // [macOS
  if (!self.userInteractionEnabled || self.hidden || self.alphaValue < 0.01 ) {
#endif // macOS]
    return nil;
  }

  BOOL isPointInside = [self pointInside:point withEvent:event];

  RCTPlatformView *currentContainerView = self.currentContainerView; // [macOS]

  BOOL clipsToBounds = false;

  clipsToBounds = clipsToBounds || _layoutMetrics.overflowInset == EdgeInsets{};

  if (clipsToBounds && !isPointInside) {
    return nil;
  }

  for (RCTPlatformView *subview in [currentContainerView.subviews reverseObjectEnumerator]) { // [macOS]
    RCTPlatformView *hitView = RCTUIViewHitTestWithEvent(subview, point, self, event); // [macOS]
    if (hitView) {
      return hitView;
    }
  }

  return isPointInside ? self : nil;
}

- (RCTPlatformView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event // [macOS]
{
  switch (_props->pointerEvents) {
    case PointerEventsMode::Auto:
      return [self betterHitTest:point withEvent:event];
    case PointerEventsMode::None:
      return nil;
    case PointerEventsMode::BoxOnly:
      return [self pointInside:point withEvent:event] ? self : nil;
    case PointerEventsMode::BoxNone:
      RCTPlatformView *view = [self betterHitTest:point withEvent:event]; // [macOS]
      return view != self ? view : nil;
  }
}

static RCTCornerRadii RCTCornerRadiiFromBorderRadii(BorderRadii borderRadii)
{
  return RCTCornerRadii{
      .topLeftHorizontal = (CGFloat)borderRadii.topLeft.horizontal,
      .topLeftVertical = (CGFloat)borderRadii.topLeft.vertical,
      .topRightHorizontal = (CGFloat)borderRadii.topRight.horizontal,
      .topRightVertical = (CGFloat)borderRadii.topRight.vertical,
      .bottomLeftHorizontal = (CGFloat)borderRadii.bottomLeft.horizontal,
      .bottomLeftVertical = (CGFloat)borderRadii.bottomLeft.vertical,
      .bottomRightHorizontal = (CGFloat)borderRadii.bottomRight.horizontal,
      .bottomRightVertical = (CGFloat)borderRadii.bottomRight.vertical};
}

static RCTCornerRadii
RCTCreateOutlineCornerRadiiFromBorderRadii(const BorderRadii &borderRadii, CGFloat outlineWidth, CGFloat outlineOffset)
{
  return RCTCornerRadii{
      borderRadii.topLeft.horizontal != 0 ? borderRadii.topLeft.horizontal + outlineWidth + outlineOffset : 0,
      borderRadii.topLeft.vertical != 0 ? borderRadii.topLeft.vertical + outlineWidth + outlineOffset : 0,
      borderRadii.topRight.horizontal != 0 ? borderRadii.topRight.horizontal + outlineWidth + outlineOffset : 0,
      borderRadii.topRight.vertical != 0 ? borderRadii.topRight.vertical + outlineWidth + outlineOffset : 0,
      borderRadii.bottomLeft.horizontal != 0 ? borderRadii.bottomLeft.horizontal + outlineWidth + outlineOffset : 0,
      borderRadii.bottomLeft.vertical != 0 ? borderRadii.bottomLeft.vertical + outlineWidth + outlineOffset : 0,
      borderRadii.bottomRight.horizontal != 0 ? borderRadii.bottomRight.horizontal + outlineWidth + outlineOffset : 0,
      borderRadii.bottomRight.vertical != 0 ? borderRadii.bottomRight.vertical + outlineWidth + outlineOffset : 0};
}

// To be used for CSS properties like `border` and `outline`.
static void RCTAddContourEffectToLayer(
    CALayer *layer,
    const RCTCornerRadii &cornerRadii,
    const RCTBorderColors &contourColors,
    const UIEdgeInsets &contourInsets,
    const RCTBorderStyle &contourStyle)
{
  RCTUIImage *image = RCTGetBorderImage( // [macOS]
      contourStyle, layer.bounds.size, cornerRadii, contourInsets, contourColors, [RCTPlatformColor clearColor], NO); // [macOS]

  if (image == nil) {
    layer.contents = nil;
  } else {
    CGSize imageSize = image.size;
    UIEdgeInsets imageCapInsets = image.capInsets;
    CGRect contentsCenter = CGRect{
        CGPoint{imageCapInsets.left / imageSize.width, imageCapInsets.top / imageSize.height},
        CGSize{(CGFloat)1.0 / imageSize.width, (CGFloat)1.0 / imageSize.height}};
    layer.contents = (id)image.CGImage;
    layer.contentsScale = image.scale;

    BOOL isResizable = !UIEdgeInsetsEqualToEdgeInsets(image.capInsets, UIEdgeInsetsZero);
    if (isResizable) {
      layer.contentsCenter = contentsCenter;
    } else {
      layer.contentsCenter = CGRect{CGPoint{0.0, 0.0}, CGSize{1.0, 1.0}};
    }
  }

  // If mutations are applied inside of Animation block, it may cause layer to be animated.
  // To stop that, imperatively remove all animations from layer.
  [layer removeAllAnimations];
}

static RCTBorderColors RCTCreateRCTBorderColorsFromBorderColors(BorderColors borderColors)
{
  return RCTBorderColors{
      .top = RCTUIColorFromSharedColor(borderColors.top),
      .left = RCTUIColorFromSharedColor(borderColors.left),
      .bottom = RCTUIColorFromSharedColor(borderColors.bottom),
      .right = RCTUIColorFromSharedColor(borderColors.right)};
}

static CALayerCornerCurve CornerCurveFromBorderCurve(BorderCurve borderCurve)
{
  // The constants are available only starting from iOS 13
  // CALayerCornerCurve is a typealias on NSString *
  switch (borderCurve) {
    case BorderCurve::Continuous:
      return @"continuous"; // kCACornerCurveContinuous;
    case BorderCurve::Circular:
      return @"circular"; // kCACornerCurveCircular;
  }
}

static RCTBorderStyle RCTBorderStyleFromBorderStyle(BorderStyle borderStyle)
{
  switch (borderStyle) {
    case BorderStyle::Solid:
      return RCTBorderStyleSolid;
    case BorderStyle::Dotted:
      return RCTBorderStyleDotted;
    case BorderStyle::Dashed:
      return RCTBorderStyleDashed;
  }
}

#if TARGET_OS_OSX // [macOS
static RCTCursor RCTCursorFromCursor(Cursor cursor)
{
  switch (cursor) {
    case Cursor::Auto:
      return RCTCursorAuto;
    case Cursor::Alias:
      return RCTCursorAlias;
    case Cursor::AllScroll:
      return RCTCursorAllScroll;
    case Cursor::Cell:
      return RCTCursorCell;
    case Cursor::ColResize:
      return RCTCursorColResize;
    case Cursor::ContextMenu:
      return RCTCursorContextMenu;
    case Cursor::Copy:
      return RCTCursorCopy;
    case Cursor::Crosshair:
      return RCTCursorCrosshair;
    case Cursor::Default:
      return RCTCursorDefault;
    case Cursor::EResize:
      return RCTCursorEResize;
    case Cursor::EWResize:
      return RCTCursorEWResize;
    case Cursor::Grab:
      return RCTCursorGrab;
    case Cursor::Grabbing:
      return RCTCursorGrabbing;
    case Cursor::Help:
      return RCTCursorHelp;
    case Cursor::Move:
      return RCTCursorMove;
    case Cursor::NEResize:
      return RCTCursorNEResize;
    case Cursor::NESWResize:
      return RCTCursorNESWResize;
    case Cursor::NResize:
      return RCTCursorNResize;
    case Cursor::NSResize:
      return RCTCursorNSResize;
    case Cursor::NWResize:
      return RCTCursorNWResize;
    case Cursor::NWSEResize:
      return RCTCursorNWSEResize;
    case Cursor::NoDrop:
      return RCTCursorNoDrop;
    case Cursor::None:
      return RCTCursorNone;
    case Cursor::NotAllowed:
      return RCTCursorNotAllowed;
    case Cursor::Pointer:
      return RCTCursorPointer;
    case Cursor::Progress:
      return RCTCursorProgress;
    case Cursor::RowResize:
      return RCTCursorRowResize;
    case Cursor::SResize:
      return RCTCursorSResize;
    case Cursor::SEResize:
      return RCTCursorSEResize;
    case Cursor::SWResize:
      return RCTCursorSWResize;
    case Cursor::Text:
      return RCTCursorText;
    case Cursor::Url:
      return RCTCursorUrl;
    case Cursor::VerticalText:
      return RCTCursorVerticalText;
    case Cursor::WResize:
      return RCTCursorWResize;
    case Cursor::Wait:
      return RCTCursorWait;
    case Cursor::ZoomIn:
      return RCTCursorZoomIn;
    case Cursor::ZoomOut:
      return RCTCursorZoomOut;
  }
}
#endif // macOS]

static RCTBorderStyle RCTBorderStyleFromOutlineStyle(OutlineStyle outlineStyle)
{
  switch (outlineStyle) {
    case OutlineStyle::Solid:
      return RCTBorderStyleSolid;
    case OutlineStyle::Dotted:
      return RCTBorderStyleDotted;
    case OutlineStyle::Dashed:
      return RCTBorderStyleDashed;
  }
}

- (BOOL)styleWouldClipOverflowInk
{
  const auto borderMetrics = _props->resolveBorderMetrics(_layoutMetrics);
  BOOL nonZeroBorderWidth = !(borderMetrics.borderWidths.isUniform() && borderMetrics.borderWidths.left == 0);
  BOOL clipToPaddingBox = ReactNativeFeatureFlags::enableIOSViewClipToPaddingBox();
  return _props->getClipsContentToBounds() &&
      ((!_props->boxShadow.empty() || (clipToPaddingBox && nonZeroBorderWidth)) || _props->outlineWidth != 0);
}

// The view that is used as the receiver for all styling (borders, background,
// etc.). Most of the time, this is just `self`. When a view has a filter like
// `blur` applied, we need to wrap it in a SwiftUI view to render the effect.
// In this case, `effectiveContentView` will be the content view inside the
// SwiftUI wrapper.
- (RCTPlatformView *)effectiveContentView // [macOS]
{
  if (!ReactNativeFeatureFlags::enableSwiftUIBasedFilters()) {
    return self;
  }

  RCTPlatformView *effectiveContentView = self; // [macOS]

  if (self.styleNeedsSwiftUIContainer) {
    if (_swiftUIWrapper == nullptr) {
      _swiftUIWrapper = [RCTSwiftUIContainerViewWrapper new];
      RCTPlatformView *swiftUIContentView = [[RCTPlatformView alloc] init]; // [macOS]
      for (RCTPlatformView *subview in self.subviews) { // [macOS]
        [swiftUIContentView addSubview:subview];
      }
      swiftUIContentView.clipsToBounds = self.clipsToBounds;
      self.clipsToBounds = NO;
      swiftUIContentView.layer.mask = self.layer.mask;
      self.layer.mask = nil;
      [_swiftUIWrapper updateContentView:swiftUIContentView];
      [_swiftUIWrapper updateLayoutWithBounds:self.bounds];
      [self addSubview:_swiftUIWrapper.hostingView];

      [self transferVisualPropertiesFromView:self toView:swiftUIContentView];
    }

    effectiveContentView = _swiftUIWrapper.contentView;
  } else {
    if (_swiftUIWrapper != nullptr) {
      RCTPlatformView *swiftUIContentView = _swiftUIWrapper.contentView; // [macOS]
      for (RCTPlatformView *subview in swiftUIContentView.subviews) { // [macOS]
        [self addSubview:subview];
      }
      self.clipsToBounds = swiftUIContentView.clipsToBounds;
      self.layer.mask = swiftUIContentView.layer.mask;

      [self transferVisualPropertiesFromView:swiftUIContentView toView:self];

      [_swiftUIWrapper.hostingView removeFromSuperview];
      _swiftUIWrapper = nil;
    }
  }

  return effectiveContentView;
}

// This UIView is the UIView that holds all subviews. It is sometimes not self
// because we want to render "overflow ink" that extends beyond the bounds of
// the view and is not affected by clipping.
- (RCTUIView *)currentContainerView // [macOS]
{
  RCTPlatformView *effectiveContentView = self.effectiveContentView; // [macOS]

  if (_useCustomContainerView) {
    if (!_containerView) {
      _containerView = [[RCTUIView alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, self.bounds.size.height)]; // [macOS]
      for (RCTPlatformView *subview in effectiveContentView.subviews) { // [macOS]
        [_containerView addSubview:subview];
      }
      _containerView.clipsToBounds = effectiveContentView.clipsToBounds;
      effectiveContentView.clipsToBounds = NO;
      _containerView.layer.mask = effectiveContentView.layer.mask;
      effectiveContentView.layer.mask = nil;
      [effectiveContentView addSubview:_containerView];
    }

    effectiveContentView = _containerView;
  } else {
    if (_containerView) {
      // Put the children back below the layers this view draws itself (box
      // shadows, outlines), where they sit when no container is used.
      // `insertSubview:atIndex:` counts sublayers, so appending them after
      // those layers would shift every later mount by one.
      NSArray<RCTPlatformView *> *subviews = _containerView.subviews; // [macOS]
      for (NSUInteger index = 0; index < subviews.count; index++) {
        [(RCTUIView *)effectiveContentView insertSubview:subviews[index] atIndex:index]; // [macOS]
      }
      effectiveContentView.clipsToBounds = _containerView.clipsToBounds;
      effectiveContentView.layer.mask = _containerView.layer.mask;
      [_containerView removeFromSuperview];
      _containerView = nil;
    }
  }
  return effectiveContentView;
}

- (void)invalidateLayer
{
  CALayer *layer = self.effectiveContentView.layer;

  if (CGSizeEqualToSize(layer.bounds.size, CGSizeZero)) {
    return;
  }

#if TARGET_OS_OSX // [macOS
  // On macOS, clipsToBounds doesn't automatically set layer.masksToBounds like iOS does.
  // When _useCustomContainerView is true (boxShadow + overflow:hidden), the container
  // view handles clipping children while the main layer stays unclipped for the shadow.
  // The container view's masksToBounds is set in currentContainerView getter.
  if (_useCustomContainerView) {
    layer.masksToBounds = NO;
  } else {
    layer.masksToBounds = _props->getClipsContentToBounds();
  }
#endif // macOS]

  const auto borderMetrics = _props->resolveBorderMetrics(_layoutMetrics);

  // Stage 1. Shadow Path
  BOOL const layerHasShadow = layer.shadowOpacity > 0 && CGColorGetAlpha(layer.shadowColor) > 0;
  if (layerHasShadow) {
    if (CGColorGetAlpha(_backgroundColor.CGColor) > 0.999) {
      // If view has a solid background color, calculate shadow path from border.
      const RCTCornerInsets cornerInsets =
          RCTGetCornerInsets(RCTCornerRadiiFromBorderRadii(borderMetrics.borderRadii), UIEdgeInsetsZero);
      CGPathRef shadowPath = RCTPathCreateWithRoundedRect(self.bounds, cornerInsets, nil, NO);
      layer.shadowPath = shadowPath;
      CGPathRelease(shadowPath);
    } else {
      // Can't accurately calculate box shadow, so fall back to pixel-based shadow.
      layer.shadowPath = nil;

      RCTLogAdvice(
          @"View #%ld of type %@ has a shadow set but cannot calculate "
           "shadow efficiently. Consider setting a solid background color to "
           "fix this or applying the shadow to a more specific component.",
          (long)self.tag,
          [self class]);
    }
  } else {
    layer.shadowPath = nil;
  }

#if !TARGET_OS_TV && defined(__IPHONE_OS_VERSION_MAX_ALLOWED) && \
    __IPHONE_OS_VERSION_MAX_ALLOWED >= 170000 /* __IPHONE_17_0 */
  // Stage 1.5. Cursor / Hover Effects
  if (@available(iOS 17.0, *)) {
    UIHoverStyle *hoverStyle = nil;
    if (_props->cursor == Cursor::Pointer) {
      const RCTCornerInsets cornerInsets =
          RCTGetCornerInsets(RCTCornerRadiiFromBorderRadii(borderMetrics.borderRadii), UIEdgeInsetsZero);
#if TARGET_OS_IOS
      // Due to an Apple bug, it seems on iOS, UIShapes made with `[UIShape shapeWithBezierPath:]`
      // evaluate their shape on the superviews' coordinate space. This leads to the hover shape
      // rendering incorrectly on iOS, iOS apps in compatibility mode on visionOS, but not on visionOS.
      // To work around this, for iOS, we can calculate the border path based on `view.frame` (the
      // superview's coordinate space) instead of view.bounds.
      CGPathRef borderPath = RCTPathCreateWithRoundedRect(self.frame, cornerInsets, NULL, NO);
#else // TARGET_OS_VISION
      CGPathRef borderPath = RCTPathCreateWithRoundedRect(self.bounds, cornerInsets, NULL, NO);
#endif
      UIBezierPath *bezierPath = [UIBezierPath bezierPathWithCGPath:borderPath];
      CGPathRelease(borderPath);
      UIShape *shape = [UIShape shapeWithBezierPath:bezierPath];

      hoverStyle = [UIHoverStyle styleWithEffect:[UIHoverAutomaticEffect effect] shape:shape];
    }
    [self setHoverStyle:hoverStyle];
  }
#endif
  const bool useCoreAnimationBorderRendering =
      borderMetrics.borderColors.isUniform() && borderMetrics.borderWidths.isUniform() &&
      borderMetrics.borderStyles.isUniform() && borderMetrics.borderStyles.left == BorderStyle::Solid &&
      areBorderRadiiCircular(borderMetrics.borderRadii) &&
      (
          // iOS draws borders in front of the content whereas CSS draws them behind
          // the content. For this reason, only use iOS border drawing when clipping
          // or when the border is hidden.
          borderMetrics.borderWidths.left == 0 || self.currentContainerView.clipsToBounds ||
          (colorComponentsFromColor(borderMetrics.borderColors.left).alpha == 0 &&
           (*borderMetrics.borderColors.left).getUIColor() != nullptr));

  // background color
#if !TARGET_OS_OSX // [macOS]
  RCTPlatformColor *backgroundColor = [_backgroundColor resolvedColorWithTraitCollection:self.traitCollection];
#else // [macOS
  RCTPlatformColor *backgroundColor = [_backgroundColor resolvedColorWithAppearance:self.effectiveAppearance];
#endif // macOS]
  // The reason we sometimes do not set self.layer's backgroundColor is because
  // we want to support non-uniform border radii, which apple does not natively
  // support. To get this behavior we need to create a CGPath in the shape that
  // we want. If we mask self.layer to this path, we would be clipping subviews
  // which we may not want to do. The generalized solution in this case is just
  // create a new layer
  if (useCoreAnimationBorderRendering) {
    [_backgroundColorLayer removeFromSuperlayer];
    _backgroundColorLayer = nil;
    layer.backgroundColor = backgroundColor.CGColor;
  } else {
    layer.backgroundColor = nil;
    if (!_backgroundColorLayer) {
      _backgroundColorLayer = [CALayer layer];
      _backgroundColorLayer.zPosition = BACKGROUND_COLOR_ZPOSITION;
      [layer addSublayer:_backgroundColorLayer];
    }
    [self shapeLayerToMatchView:_backgroundColorLayer borderMetrics:borderMetrics];
    _backgroundColorLayer.backgroundColor = backgroundColor.CGColor;
    [_backgroundColorLayer removeAllAnimations];
  }

  // borders
  if (useCoreAnimationBorderRendering) {
    [_borderLayer removeFromSuperlayer];
    _borderLayer = nil;

    layer.borderWidth = (CGFloat)borderMetrics.borderWidths.left;
    RCTPlatformColor *borderColor = RCTUIColorFromSharedColor(borderMetrics.borderColors.left); // [macOS]
#if TARGET_OS_OSX // [macOS
    borderColor = [borderColor resolvedColorWithAppearance:self.effectiveAppearance];
#endif // macOS]
    layer.borderColor = borderColor.CGColor;
    layer.cornerRadius = (CGFloat)borderMetrics.borderRadii.topLeft.horizontal;

    layer.cornerCurve = CornerCurveFromBorderCurve(borderMetrics.borderCurves.topLeft);

    layer.backgroundColor = backgroundColor.CGColor;
  } else {
    if (!_borderLayer) {
      CALayer *borderLayer = [CALayer new];
      borderLayer.zPosition = BACKGROUND_COLOR_ZPOSITION + 1;
      borderLayer.frame = layer.bounds;
      borderLayer.magnificationFilter = kCAFilterNearest;
      [layer addSublayer:borderLayer];
      _borderLayer = borderLayer;
    }

    layer.borderWidth = 0;
    layer.borderColor = nil;
    layer.cornerRadius = 0;

    RCTBorderColors borderColors = RCTCreateRCTBorderColorsFromBorderColors(borderMetrics.borderColors);
#if TARGET_OS_OSX // [macOS
    borderColors.top = [borderColors.top resolvedColorWithAppearance:self.effectiveAppearance];
    borderColors.left = [borderColors.left resolvedColorWithAppearance:self.effectiveAppearance];
    borderColors.bottom = [borderColors.bottom resolvedColorWithAppearance:self.effectiveAppearance];
    borderColors.right = [borderColors.right resolvedColorWithAppearance:self.effectiveAppearance];
#endif // macOS]

    RCTAddContourEffectToLayer(
        _borderLayer,
        RCTCornerRadiiFromBorderRadii(borderMetrics.borderRadii),
        borderColors,
        RCTUIEdgeInsetsFromEdgeInsets(borderMetrics.borderWidths),
        RCTBorderStyleFromBorderStyle(borderMetrics.borderStyles.left));
  }

  // outline
  [_outlineLayer removeFromSuperlayer];
  _outlineLayer = nil;
  if (_props->outlineWidth != 0) {
    if (!_outlineLayer) {
      CALayer *outlineLayer = [CALayer new];
      outlineLayer.magnificationFilter = kCAFilterNearest;
      outlineLayer.zPosition = BACKGROUND_COLOR_ZPOSITION + 2;

      [layer addSublayer:outlineLayer];
      _outlineLayer = outlineLayer;
    }
    _outlineLayer.frame = CGRectInset(
        layer.bounds, -_props->outlineOffset - _props->outlineWidth, -_props->outlineOffset - _props->outlineWidth);

    // Core Animation can only draw solid contours, so dotted and dashed outlines
    // have to be drawn with Core Graphics, the same way non-solid borders are.
    if (_props->outlineStyle == OutlineStyle::Solid && areBorderRadiiCircular(borderMetrics.borderRadii) &&
        borderMetrics.borderRadii.topLeft.horizontal == 0) {
      RCTPlatformColor *outlineColor = RCTUIColorFromSharedColor(_props->outlineColor); // [macOS]
#if TARGET_OS_OSX // [macOS
      outlineColor = [outlineColor resolvedColorWithAppearance:self.effectiveAppearance];
#endif // macOS]
      _outlineLayer.borderWidth = _props->outlineWidth;
      _outlineLayer.borderColor = outlineColor.CGColor;
    } else {
      RCTPlatformColor *outlineColor = RCTUIColorFromSharedColor(_props->outlineColor); // [macOS]
#if TARGET_OS_OSX // [macOS
      outlineColor = [outlineColor resolvedColorWithAppearance:self.effectiveAppearance];
#endif // macOS]

      RCTAddContourEffectToLayer(
          _outlineLayer,
          RCTCreateOutlineCornerRadiiFromBorderRadii(
              borderMetrics.borderRadii, _props->outlineWidth, _props->outlineOffset),
          RCTBorderColors{outlineColor, outlineColor, outlineColor, outlineColor},
          UIEdgeInsets{_props->outlineWidth, _props->outlineWidth, _props->outlineWidth, _props->outlineWidth},
          RCTBorderStyleFromOutlineStyle(_props->outlineStyle));
    }
  }

  // filter
  [_filterLayer removeFromSuperlayer];
  _filterLayer = nil;
  if (_swiftUIWrapper != nullptr) {
    [_swiftUIWrapper beginFilterUpdates];
    [_swiftUIWrapper resetStyles];
  }
  self.layer.opacity = (float)_props->opacity;
  if (!_props->filter.empty()) {
    float multiplicativeBrightness = 1;
    bool hasBrightnessFilter = false;
    for (const auto &primitive : _props->filter) {
      if (primitive.type == FilterType::DropShadow) {
        if (_swiftUIWrapper != nullptr && std::holds_alternative<DropShadowParams>(primitive.parameters)) {
          const auto &dropShadowParams = std::get<DropShadowParams>(primitive.parameters);
          RCTPlatformColor *shadowColor = RCTUIColorFromSharedColor(dropShadowParams.color); // [macOS]
          [_swiftUIWrapper addDropShadow:@(dropShadowParams.standardDeviation)
                                       x:@(dropShadowParams.offsetX)
                                       y:@(dropShadowParams.offsetY)
                                   color:shadowColor];
        }
      } else if (std::holds_alternative<Float>(primitive.parameters)) {
        if (primitive.type == FilterType::Brightness) {
          multiplicativeBrightness *= std::get<Float>(primitive.parameters);
          hasBrightnessFilter = true;
        } else if (primitive.type == FilterType::Opacity) {
          self.layer.opacity *= std::get<Float>(primitive.parameters);
        } else if (primitive.type == FilterType::Blur) {
          if (_swiftUIWrapper != nullptr) {
            Float blurRadius = std::get<Float>(primitive.parameters);
            [_swiftUIWrapper addBlurRadius:@(blurRadius)];
          }
        } else if (primitive.type == FilterType::Grayscale) {
          if (_swiftUIWrapper != nullptr) {
            Float grayscale = std::get<Float>(primitive.parameters);
            [_swiftUIWrapper addGrayscale:@(grayscale)];
          }
        } else if (primitive.type == FilterType::Saturate) {
          if (_swiftUIWrapper != nullptr) {
            Float saturation = std::get<Float>(primitive.parameters);
            [_swiftUIWrapper addSaturation:@(saturation)];
          }
        } else if (primitive.type == FilterType::Contrast) {
          if (_swiftUIWrapper != nullptr) {
            Float contrast = std::get<Float>(primitive.parameters);
            [_swiftUIWrapper addContrast:@(contrast)];
          }
        } else if (primitive.type == FilterType::HueRotate) {
          if (_swiftUIWrapper != nullptr) {
            Float hueRotateDegrees = std::get<Float>(primitive.parameters);
            [_swiftUIWrapper addHueRotate:@(hueRotateDegrees)];
          }
        }
      }
    }

    if (hasBrightnessFilter) {
      _filterLayer = [CALayer layer];
      [self shapeLayerToMatchView:_filterLayer borderMetrics:borderMetrics];
      _filterLayer.compositingFilter = @"multiplyBlendMode";
      _filterLayer.backgroundColor = [RCTPlatformColor colorWithRed:multiplicativeBrightness // [macOS]
                                                     green:multiplicativeBrightness
                                                      blue:multiplicativeBrightness
                                                     alpha:self.layer.opacity]
                                         .CGColor;
      // So that this layer is always above any potential sublayers this view may
      // add
      _filterLayer.zPosition = CGFLOAT_MAX;
      [layer addSublayer:_filterLayer];
    }
  }
  if (_swiftUIWrapper != nullptr) {
    [_swiftUIWrapper commitFilterUpdates];
  }

  // background image
  [self clearExistingBackgroundImageLayers];
  if (!_props->backgroundImage.empty()) {
    const auto borderMetricsBI = _props->resolveBorderMetrics(_layoutMetrics);

    // background-origin: padding-box
    CGRect backgroundPositioningArea = RCTCGRectFromRect(_layoutMetrics.getPaddingFrame());
    // background-clip: border-box
    CGRect backgroundPaintingArea = self.layer.bounds;

    size_t imageIndex = _props->backgroundImage.size() - 1;
    // iterate in reverse to match CSS specification
    for (const auto &backgroundImage : std::ranges::reverse_view(_props->backgroundImage)) {
      BackgroundSize backgroundSize = BackgroundSizeLengthPercentage{};
      if (!_props->backgroundSize.empty()) {
        backgroundSize = _props->backgroundSize[imageIndex % _props->backgroundSize.size()];
      }

      BackgroundPosition backgroundPosition;
      if (!_props->backgroundPosition.empty()) {
        backgroundPosition = _props->backgroundPosition[imageIndex % _props->backgroundPosition.size()];
      }

      BackgroundRepeat backgroundRepeat;
      if (!_props->backgroundRepeat.empty()) {
        backgroundRepeat = _props->backgroundRepeat[imageIndex % _props->backgroundRepeat.size()];
      }

      CGSize itemIntrinsicSize = backgroundPositioningArea.size;
      BOOL itemHasIntrinsicRatio = NO;
      RCTPlatformImage *urlImage = nil; // [macOS]
      if (const auto *urlBackgroundImage = std::get_if<URLBackgroundImage>(&backgroundImage)) {
        urlImage = [_backgroundImageURLLoader imageForURI:urlBackgroundImage->uri];
        // Bundled assets send their natural size in layout units. A plain url
        // has none, so use the size of the decoded image.
        if (urlBackgroundImage->intrinsicWidth > 0 && urlBackgroundImage->intrinsicHeight > 0) {
          itemIntrinsicSize = CGSizeMake(urlBackgroundImage->intrinsicWidth, urlBackgroundImage->intrinsicHeight);
          itemHasIntrinsicRatio = YES;
        } else if (urlImage != nil) {
          itemIntrinsicSize = urlImage.size;
          itemHasIntrinsicRatio = YES;
        }
      }

      CGSize backgroundImageSize = [RCTBackgroundImageUtils calculateBackgroundImageSize:backgroundPositioningArea
                                                                       itemIntrinsicSize:itemIntrinsicSize
                                                                   itemHasIntrinsicRatio:itemHasIntrinsicRatio
                                                                          backgroundSize:backgroundSize
                                                                        backgroundRepeat:backgroundRepeat];

      CALayer *itemLayer = nil;

      if (std::holds_alternative<ConicGradient>(backgroundImage)) {
        const auto &conicGradient = std::get<ConicGradient>(backgroundImage);
        itemLayer = [RCTConicGradient gradientLayerWithSize:backgroundImageSize gradient:conicGradient];
      } else if (std::holds_alternative<LinearGradient>(backgroundImage)) {
        const auto &linearGradient = std::get<LinearGradient>(backgroundImage);
        itemLayer = [RCTLinearGradient gradientLayerWithSize:backgroundImageSize gradient:linearGradient];
      } else if (std::holds_alternative<RadialGradient>(backgroundImage)) {
        const auto &radialGradient = std::get<RadialGradient>(backgroundImage);
        itemLayer = [RCTRadialGradient gradientLayerWithSize:backgroundImageSize gradient:radialGradient];
      } else if (urlImage != nil) {
        itemLayer = [RCTBackgroundImageUtils createURLImageLayerWithImage:urlImage size:backgroundImageSize];
      }

      if (itemLayer != nil) {
        CALayer *backgroundImageLayer =
            [RCTBackgroundImageUtils createBackgroundImageLayerWithSize:backgroundPositioningArea
                                                           paintingArea:backgroundPaintingArea
                                                               itemSize:backgroundImageSize
                                                     backgroundPosition:backgroundPosition
                                                       backgroundRepeat:backgroundRepeat
                                                              itemLayer:itemLayer];
        [self shapeLayerToMatchView:backgroundImageLayer borderMetrics:borderMetricsBI];
        backgroundImageLayer.masksToBounds = YES;
        backgroundImageLayer.zPosition = BACKGROUND_COLOR_ZPOSITION;
        [layer addSublayer:backgroundImageLayer];
        [_backgroundImageLayers addObject:backgroundImageLayer];
      }

      imageIndex--;
    }
  }

  // box shadow
  for (CALayer *boxShadowLayer in _boxShadowLayers) {
    [boxShadowLayer removeFromSuperlayer];
  }
  [_boxShadowLayers removeAllObjects];
  if (!_props->boxShadow.empty()) {
    if (!_boxShadowLayers) {
      _boxShadowLayers = [NSMutableArray new];
    }
    for (auto it = _props->boxShadow.rbegin(); it != _props->boxShadow.rend(); ++it) {
      CALayer *shadowLayer = RCTGetBoxShadowLayer(
          *it,
          RCTCornerRadiiFromBorderRadii(borderMetrics.borderRadii),
          RCTUIEdgeInsetsFromEdgeInsets(borderMetrics.borderWidths),
          self.layer.bounds.size);
      // Below the border and the children, as CSS paints box shadows
      // (https://drafts.csswg.org/css-backgrounds-3/#shadow-layers). Outset shadows sit above the
      // background, unlike CSS, but are masked to outside the border box.
      shadowLayer.zPosition = BACKGROUND_COLOR_ZPOSITION + 0.5;
      [layer addSublayer:shadowLayer];
      [_boxShadowLayers addObject:shadowLayer];
    }
  }

  // clipping
  self.currentContainerView.layer.mask = nil;
  if (self.currentContainerView.clipsToBounds) {
    BOOL clipToPaddingBox = ReactNativeFeatureFlags::enableIOSViewClipToPaddingBox();
    if (!clipToPaddingBox) {
      if (areBorderRadiiCircular(borderMetrics.borderRadii)) {
        self.currentContainerView.layer.cornerRadius = borderMetrics.borderRadii.topLeft.horizontal;
      } else {
        CALayer *maskLayer =
            [self createMaskLayer:self.bounds
                     cornerInsets:RCTGetCornerInsets(
                                      RCTCornerRadiiFromBorderRadii(borderMetrics.borderRadii), UIEdgeInsetsZero)];
        self.currentContainerView.layer.mask = maskLayer;
      }

      for (RCTPlatformView *subview in self.currentContainerView.subviews) { // [macOS]
        if ([subview isKindOfClass:[RCTUIImageView class]]) { // [macOS]
          RCTCornerInsets cornerInsets = RCTGetCornerInsets(
              RCTCornerRadiiFromBorderRadii(borderMetrics.borderRadii),
              RCTUIEdgeInsetsFromEdgeInsets(borderMetrics.borderWidths));

          // If the subview is an image view, we have to apply the mask directly to the image view's layer,
          // otherwise the image might overflow with the border radius.
          subview.layer.mask = [self createMaskLayer:subview.bounds cornerInsets:cornerInsets];
        }
      }
    } else if (
        !borderMetrics.borderWidths.isUniform() || borderMetrics.borderWidths.left != 0 ||
        !areBorderRadiiCircular(borderMetrics.borderRadii)) {
      CALayer *maskLayer = [self createMaskLayer:RCTCGRectFromRect(_layoutMetrics.getPaddingFrame())
                                    cornerInsets:RCTGetCornerInsets(
                                                     RCTCornerRadiiFromBorderRadii(borderMetrics.borderRadii),
                                                     RCTUIEdgeInsetsFromEdgeInsets(borderMetrics.borderWidths))];
      self.currentContainerView.layer.mask = maskLayer;
    } else {
      self.currentContainerView.layer.cornerRadius = borderMetrics.borderRadii.topLeft.horizontal;
    }
  }
}

// Shapes the given layer to match the shape of this View's layer. This is
// basically just accounting for size, position, and border radius.
- (void)shapeLayerToMatchView:(CALayer *)layer borderMetrics:(BorderMetrics)borderMetrics
{
  // Bounds is needed here to account for scaling transforms properly and ensure
  // we do not scale twice
  layer.frame = CGRectMake(0, 0, self.layer.bounds.size.width, self.layer.bounds.size.height);
  if (areBorderRadiiCircular(borderMetrics.borderRadii)) {
    layer.mask = nil;
    layer.cornerRadius = borderMetrics.borderRadii.topLeft.horizontal;
    layer.cornerCurve = CornerCurveFromBorderCurve(borderMetrics.borderCurves.topLeft);
  } else {
    CAShapeLayer *maskLayer = [self
        createMaskLayer:self.bounds
           cornerInsets:RCTGetCornerInsets(RCTCornerRadiiFromBorderRadii(borderMetrics.borderRadii), UIEdgeInsetsZero)];
    layer.mask = maskLayer;
    layer.cornerRadius = 0;
  }
}

- (CAShapeLayer *)createMaskLayer:(CGRect)bounds cornerInsets:(RCTCornerInsets)cornerInsets
{
  CGPathRef path = RCTPathCreateWithRoundedRect(bounds, cornerInsets, nil, NO);
  CAShapeLayer *maskLayer = [CAShapeLayer layer];
  maskLayer.path = path;
  CGPathRelease(path);
  return maskLayer;
}

- (void)setBackgroundImageManager:(std::shared_ptr<ImageManager>)imageManager
{
  _imageManager = std::move(imageManager);
}

- (void)updateBackgroundImageURLRequests
{
  bool hasURLBackgroundImage = std::ranges::any_of(_props->backgroundImage, [](const auto &backgroundImage) {
    return std::holds_alternative<URLBackgroundImage>(backgroundImage);
  });
  if (!hasURLBackgroundImage || !_imageManager) {
    // Releasing it cancels all loads
    _backgroundImageURLLoader = nil;
    return;
  }

  if (_backgroundImageURLLoader == nil) {
    __weak RCTViewComponentView *weakSelf = self;
    _backgroundImageURLLoader = [[RCTBackgroundImageURLLoader alloc] initWithImageManager:_imageManager
                                                                                   onLoad:^{
                                                                                     [weakSelf invalidateLayer];
                                                                                   }];
  }

  const auto &eventTarget = _eventEmitter ? _eventEmitter->getEventTarget() : nullptr;
  [_backgroundImageURLLoader loadBackgroundImages:_props->backgroundImage
                                        surfaceId:eventTarget ? eventTarget->getSurfaceId() : -1];
}

- (void)clearExistingBackgroundImageLayers
{
  if (_backgroundImageLayers == nil) {
    _backgroundImageLayers = [NSMutableArray new];
    return;
  }
  for (CALayer *backgroundImageLayer in _backgroundImageLayers) {
    [backgroundImageLayer removeFromSuperlayer];
  }
  [_backgroundImageLayers removeAllObjects];
}

#pragma mark - Accessibility

#if !TARGET_OS_OSX // [macOS]
- (NSObject *)accessibilityElement
#else // [macOS
- (NSView *)accessibilityElement // [macOS]
#endif // macOS]
{
  return self;
}

- (void)didMoveToSuperview
{
  // At this point we are guaranteed to have subviews, if we are going to have them
  if (ReactNativeFeatureFlags::enableAccessibilityOrder()) {
    [self updateAccessibilityElements];
  }
}

- (void)updateAccessibilityElements
{
  if ([_accessibilityOrderNativeIDs count] == 0) {
    self.accessibilityElements = nil;
    return;
  }

  NSMutableDictionary<NSString *, RCTPlatformView *> *nativeIdToView = [NSMutableDictionary new]; // [macOS]

  [RCTViewComponentView collectAccessibilityElements:self
                                      intoDictionary:nativeIdToView
                                           nativeIds:_accessibilityOrderNativeIDs];

  NSMutableArray *accessibilityElements = [NSMutableArray new];
  for (const auto &childId : _props->accessibilityOrder) {
    NSString *nsStringChildId = RCTNSStringFromString(childId);

#if TARGET_OS_OSX // [macOS
    if ([nsStringChildId isEqualToString:self.nativeId]) {
      if (_axElementDescribingSelf == nil) {
        _axElementDescribingSelf = [[RCTViewAccessibilityElement alloc] initWithView:self];
      }
      _axElementDescribingSelf.isAccessibilityElement = [super isAccessibilityElement];
      [self updateAXElementDescribingSelfFromProps:*_props toProps:*_props];
      [accessibilityElements addObject:_axElementDescribingSelf];
      continue;
    }
#endif // macOS]

    RCTPlatformView *viewWithMatchingNativeId = [nativeIdToView objectForKey:nsStringChildId]; // [macOS]
    if (viewWithMatchingNativeId != nil) {
      [accessibilityElements addObject:viewWithMatchingNativeId];
    }
  }

  self.accessibilityElements = accessibilityElements;
}

#if TARGET_OS_OSX // [macOS
// Copies the role and the states that JS provides, or just stopped providing, from the view.
- (void)updateAXElementDescribingSelfFromProps:(const ViewProps &)oldProps toProps:(const ViewProps &)newProps
{
  NSView *element = self.accessibilityElement;
  _axElementDescribingSelf.accessibilityRole = element.accessibilityRole;
  if (RCTViewPropsProvideAccessibilityEnabled(newProps) || RCTViewPropsProvideAccessibilityEnabled(oldProps)) {
    _axElementDescribingSelf.accessibilityEnabled = element.isAccessibilityEnabled;
  }
  if (RCTViewPropsProvideAccessibilitySelected(newProps) || RCTViewPropsProvideAccessibilitySelected(oldProps)) {
    _axElementDescribingSelf.accessibilitySelected = element.isAccessibilitySelected;
  }
  if (RCTViewPropsProvideAccessibilityExpanded(newProps) || RCTViewPropsProvideAccessibilityExpanded(oldProps)) {
    _axElementDescribingSelf.accessibilityExpanded = element.isAccessibilityExpanded;
  }
}
#endif // macOS]

+ (void)collectAccessibilityElements:(RCTPlatformView *)view // [macOS]
                      intoDictionary:(NSMutableDictionary<NSString *, RCTPlatformView *> *)dict // [macOS]
                           nativeIds:(NSSet<NSString *> *)nativeIds
{
  for (RCTPlatformView *subview in view.subviews) { // [macOS]
    if ([subview isKindOfClass:[RCTViewComponentView class]] &&
        [nativeIds containsObject:((RCTViewComponentView *)subview).nativeId]) {
      [dict setObject:subview forKey:((RCTViewComponentView *)subview).nativeId];
    }
    [RCTViewComponentView collectAccessibilityElements:subview intoDictionary:dict nativeIds:nativeIds];
  }
}

static NSString *RCTRecursiveAccessibilityLabel(RCTUIView *view) // [macOS]
{
  // Result string is initialized lazily to prevent useless but costly allocations.
  NSMutableString *result = nil;
  for (RCTUIView *subview in view.subviews) { // [macOS]
#if !TARGET_OS_OSX // [macOS]
    // Skip subviews that have accessibilityElementsHidden set to YES
    if (subview.accessibilityElementsHidden) {
      continue;
    }
#endif // [macOS]
    NSString *label = subview.accessibilityLabel;
    if (!label) {
      label = RCTRecursiveAccessibilityLabel(subview);
    }
    if (label && label.length > 0) {
      if (result == nil) {
        result = [NSMutableString string];
      }
      if (result.length > 0) {
        [result appendString:@", "];
      }
      [result appendString:label];
    }
  }
  return result;
}

- (NSString *)accessibilityLabel
{
  NSString *label = super.accessibilityLabel;
  if (label) {
    return label;
  }

  if (self.isAccessibilityElement) {
    return RCTRecursiveAccessibilityLabel(self.currentContainerView);
  }
  return nil;
}

- (NSString *)accessibilityLabelForCoopting
{
  return super.accessibilityLabel;
}

- (BOOL)wantsToCooptLabel
{
  return !super.accessibilityLabel && super.isAccessibilityElement;
}

- (BOOL)canBecomeFocused
{
#if !TARGET_OS_TV && !TARGET_OS_OSX // [macOS]
  return _focusable || RCTViewIsInteractiveAccessibilityElement(self, static_cast<const ViewProps &>(*_props));
#else
  return _focusable;
#endif
}

- (BOOL)isAccessibilityElement
{
  if (self.contentView != nil) {
    return self.contentView.isAccessibilityElement;
  }

  return [super isAccessibilityElement];
}

#if TARGET_OS_OSX // [macOS
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector
{
  const auto &props = static_cast<const ViewProps &>(*_props);
  if (selector == @selector(isAccessibilityEnabled)) {
    return RCTViewPropsProvideAccessibilityEnabled(props);
  }
  if (selector == @selector(isAccessibilitySelected)) {
    return RCTViewPropsProvideAccessibilitySelected(props);
  }
  if (selector == @selector(isAccessibilityExpanded)) {
    return RCTViewPropsProvideAccessibilityExpanded(props);
  }
  return [super isAccessibilitySelectorAllowed:selector];
}
#endif // macOS]

- (NSString *)accessibilityValue
{
  const auto &props = static_cast<const ViewProps &>(*_props);
  const auto accessibilityState = props.accessibilityState.value_or(AccessibilityState{});

  // Handle Switch.
#if !TARGET_OS_OSX // [macOS]
  if ((self.accessibilityTraits & AccessibilityTraitSwitch) == AccessibilityTraitSwitch) {
    if (accessibilityState.checked == AccessibilityState::Checked) {
      return @"1";
    } else if (accessibilityState.checked == AccessibilityState::Unchecked) {
      return @"0";
    }
  }
#endif // [macOS]

  NSMutableArray *valueComponents = [NSMutableArray new];
  NSString *roleString = (props.role.value_or(Role::None) != Role::None)
      ? [NSString stringWithUTF8String:toString(*props.role).c_str()]
      : [NSString stringWithUTF8String:props.accessibilityRole.c_str()];

  // In iOS, checkbox and radio buttons aren't recognized as traits. However,
  // because our apps use checkbox and radio buttons often, we should announce
  // these to screenreader users.  (They should already be familiar with them
  // from using web).
  if ([roleString isEqualToString:@"checkbox"]) {
    [valueComponents addObject:RCTLocalizedString("checkbox", "checkable interactive control")];
  }

  if ([roleString isEqualToString:@"radio"]) {
    [valueComponents
        addObject:
            RCTLocalizedString(
                "radio button",
                "a checkable input that when associated with other radio buttons, only one of which can be checked at a time")];
  }

  // Handle states which haven't already been handled.
  if (accessibilityState.checked == AccessibilityState::Checked) {
    [valueComponents
        addObject:RCTLocalizedString("checked", "a checkbox, radio button, or other widget which is checked")];
  }
  if (accessibilityState.checked == AccessibilityState::Unchecked) {
    [valueComponents
        addObject:RCTLocalizedString("unchecked", "a checkbox, radio button, or other widget which is unchecked")];
  }
  if (accessibilityState.checked == AccessibilityState::Mixed) {
    [valueComponents
        addObject:RCTLocalizedString(
                      "mixed", "a checkbox, radio button, or other widget which is both checked and unchecked")];
  }
  if (const auto expanded = accessibilityState.expanded; expanded.has_value()) {
    if (expanded.value()) {
      [valueComponents addObject:RCTLocalizedString(
                                     "expanded", "a menu, dialog, accordian panel, or other widget which is expanded")];
    } else {
      [valueComponents
          addObject:RCTLocalizedString(
                        "collapsed", "a menu, dialog, accordian panel, or other widget which is collapsed")];
    }
  }

  if (accessibilityState.busy) {
    [valueComponents addObject:RCTLocalizedString("busy", "an element currently being updated or modified")];
  }

  // Using super.accessibilityValue:
  // 1. to access the value that is set to accessibilityValue in updateProps
  // 2. can't access from self.accessibilityElement because it resolves to self
  if (super.accessibilityValue) {
    [valueComponents addObject:super.accessibilityValue];
  }

  if (valueComponents.count > 0) {
    return [valueComponents componentsJoinedByString:@", "];
  }

  return nil;
}

#pragma mark - Accessibility Events

- (BOOL)shouldGroupAccessibilityChildren
{
  return YES;
}

- (NSArray<UIAccessibilityCustomAction *> *)accessibilityCustomActions
{
  const auto &accessibilityActions = _props->accessibilityActions;

  if (accessibilityActions.empty()) {
    return nil;
  }

  NSMutableArray<UIAccessibilityCustomAction *> *customActions = [NSMutableArray array];
  for (const auto &accessibilityAction : accessibilityActions) {
    NSString *actionName = RCTNSStringFromString(accessibilityAction.name);
    NSString *actionLabel = actionName;

    if (accessibilityAction.label.has_value()) {
      actionLabel = RCTNSStringFromString(accessibilityAction.label.value());
    }

    [customActions
        addObject:[[UIAccessibilityCustomAction alloc] initWithName:actionLabel
                                                             target:self
                                                           selector:@selector(didActivateAccessibilityCustomAction:)]];
  }

  return [customActions copy];
}

- (BOOL)accessibilityActivate
{
  if (_eventEmitter && _props->onAccessibilityTap) {
    _eventEmitter->onAccessibilityTap();
    return YES;
  } else {
    return NO;
  }
}

- (BOOL)accessibilityPerformMagicTap
{
  if (_eventEmitter && _props->onAccessibilityMagicTap) {
    _eventEmitter->onAccessibilityMagicTap();
    return YES;
  } else {
    return NO;
  }
}

- (BOOL)accessibilityPerformEscape
{
  if (_eventEmitter && _props->onAccessibilityEscape) {
    _eventEmitter->onAccessibilityEscape();
    return YES;
  } else {
    return NO;
  }
}

- (void)accessibilityIncrement
{
  if (_eventEmitter && _props->onAccessibilityAction) {
    _eventEmitter->onAccessibilityAction("increment");
  }
}

- (void)accessibilityDecrement
{
  if (_eventEmitter && _props->onAccessibilityAction) {
    _eventEmitter->onAccessibilityAction("decrement");
  }
}

- (BOOL)didActivateAccessibilityCustomAction:(UIAccessibilityCustomAction *)action
{
  if (_eventEmitter && _props->onAccessibilityAction) {
    // iOS defines the name as the localized label, so iterate through accessibilityActions to find the matching
    // non-localized action name when passing to JS. This allows for standard action names across platforms.
    NSString *actionName = action.name;
    for (const auto &accessibilityAction : _props->accessibilityActions) {
      if (accessibilityAction.label.has_value() &&
          [RCTNSStringFromString(accessibilityAction.label.value()) isEqualToString:action.name]) {
        actionName = RCTNSStringFromString(accessibilityAction.name);
        break;
      }
    }
    _eventEmitter->onAccessibilityAction(RCTStringFromNSString(actionName));
    return YES;
  } else {
    return NO;
  }
}

#if TARGET_OS_OSX // [macOS
- (void)handleCommand:(const NSString *)commandName args:(const NSArray *)args
{
  if ([commandName isEqualToString:@"focus"]) {
    [self focus];
    return;
  }

  if ([commandName isEqualToString:@"blur"]) {
    [self blur];
    return;
  }
}

# pragma mark - Focus Ring

- (CGRect)focusRingMaskBounds
{
  return [self bounds];
}

- (void)drawFocusRingMask
{
  if (_props->enableFocusRing) {
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;

    const auto borderMetrics = _props->resolveBorderMetrics(_layoutMetrics);
    const RCTCornerInsets cornerInsets =
        RCTGetCornerInsets(RCTCornerRadiiFromBorderRadii(borderMetrics.borderRadii), UIEdgeInsetsZero);
    CGPathRef path = RCTPathCreateWithRoundedRect(self.bounds, cornerInsets, NULL, NO); // [macOS]

    CGContextAddPath(context, path);
    CGContextFillPath(context);
    CGPathRelease(path);
  }
}


#pragma mark - Focus Events

- (void)focus
{
  [[self window] makeFirstResponder:self];
}

- (void)blur
{
  if ([[self window] firstResponder] == self) {
    [[self window] makeFirstResponder:nil];
  }
}

- (BOOL)needsPanelToBecomeKey
{
	// We need to override this so that mouse clicks don't move keyboard focus on focusable views by default.
	return false;
}

- (BOOL)acceptsFirstResponder
{
  return _props->focusable || [super acceptsFirstResponder];
}

- (BOOL)becomeFirstResponder
{
  if (![super becomeFirstResponder]) {
    return NO;
  }

  if (_eventEmitter) {
    _eventEmitter->onFocus();
  }

  return YES;
}

-  (BOOL)resignFirstResponder
{
  if (![super resignFirstResponder]) {
    return NO;
  }

  if (_eventEmitter) {
    _eventEmitter->onBlur();
  }

  return YES;
}

#pragma mark - Keyboard Events

- (BOOL)handleKeyboardEvent:(NSEvent *)event {
  RCTAssert(
    event.type == NSEventTypeKeyDown || event.type == NSEventTypeKeyUp,
    @"Keyboard event must be keyDown, keyUp. Got type: %ld", (long)event.type);

  // Convert the event to a KeyEvent
  NSEventModifierFlags modifierFlags = event.modifierFlags;
  facebook::react::KeyEvent keyEvent = {
    .key = [[RCTViewKeyboardEvent keyFromEvent:event] UTF8String],
    .altKey = static_cast<bool>(modifierFlags & NSEventModifierFlagOption),
    .ctrlKey = static_cast<bool>(modifierFlags & NSEventModifierFlagControl),
    .shiftKey = static_cast<bool>(modifierFlags & NSEventModifierFlagShift),
    .metaKey = static_cast<bool>(modifierFlags & NSEventModifierFlagCommand),
    .capsLockKey = static_cast<bool>(modifierFlags & NSEventModifierFlagCapsLock),
    .numericPadKey = static_cast<bool>(modifierFlags & NSEventModifierFlagNumericPad),
    .helpKey = static_cast<bool>(modifierFlags & NSEventModifierFlagHelp),
    .functionKey = static_cast<bool>(modifierFlags & NSEventModifierFlagFunction),
  };

  if (_eventEmitter) {
    // Emit the event to JS only once. By default, events, will bubble up the respnder chain
    // when we call super, so let's emit the event only at the first responder. It would be
    // simpler to check `if (self == self.window.firstResponder), however, that does not account
    // for cases like TextInputComponentView, where the first responder may be a subview.
    static const char kRCTViewKeyboardEventEmittedKey = 0;
    NSNumber *emitted = objc_getAssociatedObject(event, &kRCTViewKeyboardEventEmittedKey);
    BOOL alreadyEmitted = [emitted boolValue];
    if (!alreadyEmitted) {
      if (event.type == NSEventTypeKeyDown) {
        _eventEmitter->onKeyDown(keyEvent);
      } else {
        _eventEmitter->onKeyUp(keyEvent);
      }
      objc_setAssociatedObject(event, &kRCTViewKeyboardEventEmittedKey, @(YES), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
  }

  // If keyDownEvents or keyUpEvents specifies the event, block native handling of the event
  auto const& handledKeyEvents = event.type == NSEventTypeKeyDown ? _props->keyDownEvents : _props->keyUpEvents;
  return std::find(handledKeyEvents.cbegin(), handledKeyEvents.cend(), keyEvent) != handledKeyEvents.cend();
}

- (void)keyDown:(NSEvent *)event {
  if (![self handleKeyboardEvent:event]) {
    [super keyDown:event];
  }
}

- (void)keyUp:(NSEvent *)event {
  if (![self handleKeyboardEvent:event]) {
    [super keyUp:event];
  }
}


#pragma mark - Drag and Drop Events

enum DragEventType {
  DragEnter,
  DragLeave,
  Drop,
};

- (DataTransfer)dataTransferForPasteboard:(NSPasteboard *)pasteboard {
  DataTransfer dataTransfer{};
  auto &files = dataTransfer.files;
  auto &items = dataTransfer.items;
  auto &types = dataTransfer.types;

  NSArray *fileNames = [pasteboard propertyListForType:NSFilenamesPboardType] ?: @[];
  for (NSString *file in fileNames) {
    NSURL *fileURL = [NSURL fileURLWithPath:file];
    BOOL isDir = NO;
    BOOL isValid = [[NSFileManager defaultManager] fileExistsAtPath:fileURL.path isDirectory:&isDir] && !isDir;
    if (isValid) {

      NSString *MIMETypeString = nil;
      if (fileURL.pathExtension) {
        CFStringRef fileExtension = (__bridge CFStringRef)fileURL.pathExtension;
        CFStringRef UTI = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, fileExtension, NULL);
        if (UTI != NULL) {
          CFStringRef MIMEType = UTTypeCopyPreferredTagWithClass(UTI, kUTTagClassMIMEType);
          CFRelease(UTI);
          MIMETypeString = (__bridge_transfer NSString *)MIMEType;
        }
      }

      NSNumber *fileSizeValue = nil;
      NSError *fileSizeError = nil;
      BOOL success = [fileURL getResourceValue:&fileSizeValue
                                        forKey:NSURLFileSizeKey
                                         error:&fileSizeError];

      std::string typeString = MIMETypeString != nil ? [MIMETypeString UTF8String] : "";

      DataTransferFile fileEntry = {
        .name = fileURL.lastPathComponent ? fileURL.lastPathComponent.UTF8String : "",
        .type = typeString,
        .uri = fileURL.path ? fileURL.path.UTF8String : "",
      };

      if (success) {
        fileEntry.size = fileSizeValue.intValue;
      }

      if ([MIMETypeString hasPrefix:@"image/"]) {
        NSImage *image = [[NSImage alloc] initWithContentsOfURL:fileURL];
        CGImageRef cgImage = [image CGImageForProposedRect:nil context:nil hints:nil];
        fileEntry.width = static_cast<int>(CGImageGetWidth(cgImage));
        fileEntry.height = static_cast<int>(CGImageGetHeight(cgImage));
      }

      files.push_back(fileEntry);
      items.push_back({
          .kind = "file",
          .type = typeString,
      });
      types.push_back(typeString);
    }
  }

  NSPasteboardType imageType = [pasteboard availableTypeFromArray:@[NSPasteboardTypePNG, NSPasteboardTypeTIFF]];
  if (imageType && fileNames.count == 0) {
    NSString *MIMETypeString = imageType == NSPasteboardTypePNG ?[UTTypePNG preferredMIMEType] : [UTTypeTIFF preferredMIMEType];
    NSData *imageData = [pasteboard dataForType:imageType];
    NSImage *image = [[NSImage alloc] initWithData:imageData];
    CGImageRef cgImage = [image CGImageForProposedRect:nil context:nil hints:nil];

    NSString *dataURLString = RCTDataURL(MIMETypeString, imageData).absoluteString;
    std::string typeString = MIMETypeString != nil ? [MIMETypeString UTF8String] : "";

    DataTransferFile fileEntry = {
      .name = "",
      .type = typeString,
      .uri = dataURLString ? dataURLString.UTF8String : "",
    };

    fileEntry.size = static_cast<int>(imageData.length);
    fileEntry.width = static_cast<int>(CGImageGetWidth(cgImage));
    fileEntry.height = static_cast<int>(CGImageGetHeight(cgImage));

    files.push_back(fileEntry);
    items.push_back({
        .kind = "image",
        .type = typeString,
    });
    types.push_back(typeString);
  }
  return dataTransfer;
}

- (void)emitDragEvent:(DragEventType)eventType draggingInfo:(id<NSDraggingInfo>)sender {
  if (!_eventEmitter) {
    return;
  }

  NSPoint locationInWindow = sender.draggingLocation;
  NSPasteboard *pasteboard = sender.draggingPasteboard;

  DataTransfer dataTransfer = [self dataTransferForPasteboard:pasteboard];

  NSPoint locationInView = [self convertPoint:locationInWindow fromView:nil];
  NSEventModifierFlags modifierFlags = self.window.currentEvent.modifierFlags;

  DragEvent dragEvent = {
    {
      .clientX = locationInView.x,
      .clientY = locationInView.y,
      .screenX = locationInWindow.x,
      .screenY = locationInWindow.y,
      .altKey = static_cast<bool>(modifierFlags & NSEventModifierFlagOption),
      .ctrlKey = static_cast<bool>(modifierFlags & NSEventModifierFlagControl),
      .shiftKey = static_cast<bool>(modifierFlags & NSEventModifierFlagShift),
      .metaKey = static_cast<bool>(modifierFlags & NSEventModifierFlagCommand),
    },
    .dataTransfer = dataTransfer,
  };

  switch (eventType) {
    case DragEnter:
      _eventEmitter->onDragEnter(dragEvent);
      break;

    case DragLeave:
      _eventEmitter->onDragLeave(dragEvent);
      break;

    case Drop:
      _eventEmitter->onDrop(dragEvent);
      break;
  }
}

- (NSDragOperation)draggingEntered:(id <NSDraggingInfo>)sender
{
  NSPasteboard *pboard = sender.draggingPasteboard;
  NSDragOperation sourceDragMask = sender.draggingSourceOperationMask;

  [self emitDragEvent:DragEnter draggingInfo:sender];

  if ([pboard availableTypeFromArray:self.registeredDraggedTypes]) {
    if (sourceDragMask & NSDragOperationLink) {
      return NSDragOperationLink;
    } else if (sourceDragMask & NSDragOperationCopy) {
      return NSDragOperationCopy;
    }
  }
  return NSDragOperationNone;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender
{
  [self emitDragEvent:DragLeave draggingInfo:sender];
}

- (BOOL)performDragOperation:(id <NSDraggingInfo>)sender
{
  [self emitDragEvent:Drop draggingInfo:sender];
  return YES;
}


#pragma mark - Mouse Events

enum MouseEventType {
  MouseEnter,
  MouseLeave,
  Click,
  DoubleClick,
  AuxClick,
};

- (void)emitMouseEvent:(MouseEventType)eventType button:(int)button
{
  if (!_eventEmitter) {
    return;
  }

  NSPoint locationInWindow = self.window.mouseLocationOutsideOfEventStream;
  NSPoint locationInView = [self convertPoint:locationInWindow fromView:nil];

  NSEventModifierFlags modifierFlags = self.window.currentEvent.modifierFlags;

  MouseEvent mouseEvent = {
    .clientX = locationInView.x,
    .clientY = locationInView.y,
    .screenX = locationInWindow.x,
    .screenY = locationInWindow.y,
    .altKey = static_cast<bool>(modifierFlags & NSEventModifierFlagOption),
    .ctrlKey = static_cast<bool>(modifierFlags & NSEventModifierFlagControl),
    .shiftKey = static_cast<bool>(modifierFlags & NSEventModifierFlagShift),
    .metaKey = static_cast<bool>(modifierFlags & NSEventModifierFlagCommand),
    .button = button,
  };

  switch (eventType) {
    case MouseEnter:
      _eventEmitter->onMouseEnter(mouseEvent);
      break;

    case MouseLeave:
      _eventEmitter->onMouseLeave(mouseEvent);
      break;

    case Click:
      _eventEmitter->onClick(mouseEvent);
      break;

    case DoubleClick:
      _eventEmitter->onDoubleClick(mouseEvent);
      break;

    case AuxClick:
      _eventEmitter->onAuxClick(mouseEvent);
      break;
  }
}

- (void)emitMouseEvent:(MouseEventType)eventType
{
  [self emitMouseEvent:eventType button:0];
}

- (void)updateMouseOverIfNeeded
{
  // When an enclosing scrollview is scrolled using the scrollWheel or trackpad,
  // the mouseExited: event does not get called on the view where mouseEntered: was previously called.
  // This creates an unnatural pairing of mouse enter and exit events and can cause problems.
  // We therefore explicitly check for this here and handle them by calling the appropriate callbacks.

  BOOL hasMouseOver = _hasMouseOver;
  NSPoint locationInWindow = self.window.mouseLocationOutsideOfEventStream;
  NSPoint locationInView = [self convertPoint:locationInWindow fromView:nil];
  BOOL insideBounds = NSPointInRect(locationInView, self.visibleRect);

  // On macOS 14+ visibleRect can be larger than the view bounds
  insideBounds &= NSPointInRect(locationInView, self.bounds);

  if (hasMouseOver && !insideBounds) {
    hasMouseOver = NO;
  } else if (!hasMouseOver && insideBounds) {
    // The window's frame view must be used for hit testing against `locationInWindow`
    NSView *hitView = [self.window.contentView.superview hitTest:locationInWindow];
    hasMouseOver = [hitView isDescendantOf:self];
  }

  if (hasMouseOver != _hasMouseOver) {
    _hasMouseOver = hasMouseOver;
    [self emitMouseEvent:hasMouseOver ? MouseEnter : MouseLeave];
  }
}

- (void)updateClipViewBoundsObserverIfNeeded
{
  // Subscribe to view bounds changed notification so that the view can be notified when a
  // scroll event occurs either due to trackpad/gesture based scrolling or a scrollwheel event
  // both of which would not cause the mouseExited to be invoked.

  NSClipView *clipView = self.window ? self.enclosingScrollView.contentView : nil;

  BOOL hasMouseEventHandler =
    _props->hostPlatformEvents[HostPlatformViewEvents::Offset::MouseEnter] ||
    _props->hostPlatformEvents[HostPlatformViewEvents::Offset::MouseLeave];

  if (_hasClipViewBoundsObserver && (!clipView || !hasMouseEventHandler)) {
    _hasClipViewBoundsObserver = NO;
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:NSViewBoundsDidChangeNotification
                                                  object:nil];
  } else if (!_hasClipViewBoundsObserver && clipView && hasMouseEventHandler) {
    _hasClipViewBoundsObserver = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateMouseOverIfNeeded)
                                                 name:NSViewBoundsDidChangeNotification
                                               object:clipView];
    [self updateMouseOverIfNeeded];
  }
}

- (void)viewDidMoveToWindow
{
  [self updateClipViewBoundsObserverIfNeeded];
  [super viewDidMoveToWindow];
}

#pragma mark - Inverted ScrollView content

// AppKit hit-tests, tracks the pointer and scrolls in view coordinates, which leave out layer
// transforms, so an inverted list can't be flipped with scaleY(-1) as on iOS. Its ScrollView lays
// the content out from the bottom instead (RCTScrollViewComponentView), and the cells' flips are
// left off. The flips stay in the props, so layout and measurement see what iOS sees.

static BOOL RCTIsVerticalFlip(CATransform3D transform)
{
  return CATransform3DEqualToTransform(transform, CATransform3DMakeScale(1, -1, 1));
}

static BOOL RCTIsHorizontalFlip(CATransform3D transform)
{
  return CATransform3DEqualToTransform(transform, CATransform3DMakeScale(-1, 1, 1));
}

// AppKit works out where a view's layer goes, flipped or not, when the view's frame is set.
static void RCTRelayoutLayer(RCTPlatformView *view)
{
  NSPoint origin = view.frame.origin;
  [view setFrameOrigin:NSMakePoint(origin.x + 1, origin.y)];
  [view setFrameOrigin:origin];
}

- (BOOL)isFlipped
{
  return !_invertsSubviewsVertically;
}

- (void)setInvertsSubviewsVertically:(BOOL)invertsSubviewsVertically
{
  if (_invertsSubviewsVertically == invertsSubviewsVertically) {
    return;
  }
  _invertsSubviewsVertically = invertsSubviewsVertically;
  RCTRelayoutLayer(self);
  for (RCTPlatformView *subview in self.subviews) {
    if ([subview isKindOfClass:[RCTViewComponentView class]]) {
      [(RCTViewComponentView *)subview applyTransform3DForSuperview];
    }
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
      [(RCTViewComponentView *)subview applyTransform3DForSuperview];
      [(RCTViewComponentView *)subview applyFrameForSuperview];
    }
  }
}

- (void)updateSubviewFramesForHorizontalInversion
{
  for (RCTPlatformView *subview in self.subviews) {
    if ([subview isKindOfClass:[RCTViewComponentView class]]) {
      [(RCTViewComponentView *)subview applyFrameForSuperview];
    }
  }
}

- (void)applyFrameForSuperview
{
  if (_layoutMetrics == EmptyLayoutMetrics) {
    return;
  }
  CGRect frame = RCTCGRectFromRect(_layoutMetrics.frame);
  if ([self.superview respondsToSelector:@selector(invertsSubviewsHorizontally)] &&
      [(id)self.superview invertsSubviewsHorizontally]) {
    frame.origin.x = self.superview.bounds.size.width - frame.origin.x - frame.size.width;
  }
  if (!CGRectEqualToRect(self.frame, frame)) {
    self.frame = frame;
  }
}

- (void)setTransform3D:(CATransform3D)transform3D
{
  _requestedTransform3D = transform3D;
  [super setTransform3D:[self transform3DForSuperview]];
}

- (CATransform3D)transform3DForSuperview
{
  if ([self.superview isKindOfClass:[RCTViewComponentView class]]) {
    RCTViewComponentView *superview = (RCTViewComponentView *)self.superview;
    if ((RCTIsVerticalFlip(_requestedTransform3D) && superview.invertsSubviewsVertically) ||
        (RCTIsHorizontalFlip(_requestedTransform3D) && superview.invertsSubviewsHorizontally)) {
      return CATransform3DIdentity;
    }
  }
  return _requestedTransform3D;
}

- (void)applyTransform3DForSuperview
{
  if (RCTIsVerticalFlip(_requestedTransform3D) || RCTIsHorizontalFlip(_requestedTransform3D)) {
    [super setTransform3D:[self transform3DForSuperview]];
  }
}

- (void)viewDidMoveToSuperview
{
  [super viewDidMoveToSuperview];
  [self applyTransform3DForSuperview];
  [self applyFrameForSuperview];
}

- (void)updateTrackingAreas
{
  BOOL hasMouseEventHandler =
    _props->hostPlatformEvents[HostPlatformViewEvents::Offset::MouseEnter] ||
    _props->hostPlatformEvents[HostPlatformViewEvents::Offset::MouseLeave];
  BOOL wouldRecreateIdenticalTrackingArea =
    hasMouseEventHandler && _trackingArea && NSEqualRects(self.bounds, [_trackingArea rect]);

  if (!wouldRecreateIdenticalTrackingArea) {
    [self removeTrackingArea:_trackingArea];
    if (hasMouseEventHandler) {
      _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                   options:NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited
                                                     owner:self
                                                  userInfo:nil];
      [self addTrackingArea:_trackingArea];
      [self updateMouseOverIfNeeded];
    }
  }

  [super updateTrackingAreas];
}

- (void)mouseEntered:(NSEvent *)event
{
  if (_hasMouseOver) {
    return;
  }

  // The window's frame view must be used for hit testing against `locationInWindow`
  NSView *hitView = [self.window.contentView.superview hitTest:event.locationInWindow];
  if (![hitView isDescendantOf:self]) {
    return;
  }

  _hasMouseOver = YES;
  [self emitMouseEvent:MouseEnter];
}

- (void)mouseExited:(NSEvent *)event
{
  if (!_hasMouseOver) {
    return;
  }

  _hasMouseOver = NO;
  [self emitMouseEvent:MouseLeave];
}

- (void)mouseDown:(NSEvent *)event
{
  if (self.mouseDownCanMoveWindow) {
    [super mouseDown:event];
  }
}

- (void)mouseUp:(NSEvent *)event
{
  BOOL hasDoubleClickEventHandler = _props->hostPlatformEvents[HostPlatformViewEvents::Offset::DoubleClick];
  BOOL hasClickEventHandler = _props->hostPlatformEvents[HostPlatformViewEvents::Offset::Click];
  if (hasDoubleClickEventHandler && event.clickCount == 2) {
    [self emitMouseEvent:DoubleClick];
  } else if (hasClickEventHandler && event.clickCount == 1) {
    [self emitMouseEvent:Click];
  } else {
    [super mouseUp:event];
  }
}

- (void)rightMouseDown:(NSEvent *)event
{
  // Accept rightMouseDown to prevent the default NSView behavior of passing it
  // up the responder chain (which can trigger a context menu modal loop that
  // consumes rightMouseUp).
  BOOL hasAuxClickEventHandler = _props->hostPlatformEvents[HostPlatformViewEvents::Offset::AuxClick];
  if (!hasAuxClickEventHandler) {
    [super rightMouseDown:event];
  }
}

- (void)rightMouseUp:(NSEvent *)event
{
  BOOL hasAuxClickEventHandler = _props->hostPlatformEvents[HostPlatformViewEvents::Offset::AuxClick];
  if (hasAuxClickEventHandler) {
    [self emitMouseEvent:AuxClick button:2];
  } else {
    [super rightMouseUp:event];
  }
}

- (void)otherMouseDown:(NSEvent *)event
{
  // Accept otherMouseDown so that otherMouseUp is delivered to this view.
  BOOL hasAuxClickEventHandler = _props->hostPlatformEvents[HostPlatformViewEvents::Offset::AuxClick];
  if (!hasAuxClickEventHandler) {
    [super otherMouseDown:event];
  }
}

- (void)otherMouseUp:(NSEvent *)event
{
  BOOL hasAuxClickEventHandler = _props->hostPlatformEvents[HostPlatformViewEvents::Offset::AuxClick];
  if (hasAuxClickEventHandler) {
    [self emitMouseEvent:AuxClick button:1];
  } else {
    [super otherMouseUp:event];
  }
}
#endif // macOS]

- (SharedTouchEventEmitter)touchEventEmitterAtPoint:(CGPoint)point
{
  return _eventEmitter;
}

- (NSString *)componentViewName_DO_NOT_USE_THIS_IS_BROKEN
{
  return RCTNSStringFromString([[self class] componentDescriptorProvider].name);
}

- (BOOL)wantsUpdateLayer
{
  return YES;
}

- (BOOL)styleNeedsSwiftUIContainer
{
  if (_props->filter.empty()) {
    return NO;
  }

  // A filter must not affect layout, but UIHostingController insets its content by the safe area.
  // To disable the insets we use `safeAreaRegions` which is only available in iOS 16.4 and tvOS 16.4.
  if (@available(iOS 16.4, tvOS 16.4, *)) {
    for (const auto &primitive : _props->filter) {
      if (primitive.type == FilterType::Blur || primitive.type == FilterType::Grayscale ||
          primitive.type == FilterType::DropShadow || primitive.type == FilterType::Saturate ||
          primitive.type == FilterType::Contrast || primitive.type == FilterType::HueRotate) {
        return YES;
      }
    }
  }

  return NO;
}

- (void)transferVisualPropertiesFromView:(RCTPlatformView *)sourceView toView:(RCTPlatformView *)destinationView // [macOS]
{
  // shadow
  destinationView.layer.shadowColor = sourceView.layer.shadowColor;
  sourceView.layer.shadowColor = nil;
  destinationView.layer.shadowOffset = sourceView.layer.shadowOffset;
  sourceView.layer.shadowOffset = CGSizeZero;
  destinationView.layer.shadowOpacity = sourceView.layer.shadowOpacity;
  sourceView.layer.shadowOpacity = 0;
  destinationView.layer.shadowRadius = sourceView.layer.shadowRadius;
  sourceView.layer.shadowRadius = 0;

  // background
  destinationView.layer.backgroundColor = sourceView.layer.backgroundColor;
  sourceView.layer.backgroundColor = nil;
  if (_backgroundColorLayer != nullptr) {
    [destinationView.layer addSublayer:_backgroundColorLayer];
  }

  // border
  destinationView.layer.borderColor = sourceView.layer.borderColor;
  sourceView.layer.borderColor = nil;
  destinationView.layer.borderWidth = sourceView.layer.borderWidth;
  sourceView.layer.borderWidth = 0;

  // corner
  destinationView.layer.cornerRadius = sourceView.layer.cornerRadius;
  sourceView.layer.cornerRadius = 0;
  destinationView.layer.cornerCurve = sourceView.layer.cornerCurve;

  // custom layers
  if (_borderLayer != nullptr) {
    [destinationView.layer addSublayer:_borderLayer];
  }
  if (_outlineLayer != nullptr) {
    [destinationView.layer addSublayer:_outlineLayer];
  }
  if (_filterLayer != nullptr) {
    [destinationView.layer addSublayer:_filterLayer];
  }
  for (CALayer *layer in _backgroundImageLayers) {
    [destinationView.layer addSublayer:layer];
  }
  for (CALayer *layer in _boxShadowLayers) {
    [destinationView.layer addSublayer:layer];
  }
}

#if !TARGET_OS_OSX // [macOS] macOS provides its own focus/blur implementation in the TARGET_OS_OSX block above
#pragma mark - Focus Events

- (BOOL)canBecomeFirstResponder
{
  return ReactNativeFeatureFlags::enableImperativeFocus();
}

- (void)handleCommand:(const NSString *)commandName args:(const NSArray *)args
{
  if ([commandName isEqualToString:@"focus"]) {
    [self focus];
    return;
  }

  if ([commandName isEqualToString:@"blur"]) {
    [self blur];
    return;
  }
}

#if TARGET_OS_TV
/// Finds the containing RCTSurfaceHostingProxyRootView by walking up the view
/// hierarchy.
- (RCTSurfaceHostingProxyRootView *)containingRootView
{
  UIView *view = self;
  while (view != nil) {
    if ([view isKindOfClass:[RCTSurfaceHostingProxyRootView class]]) {
      return (RCTSurfaceHostingProxyRootView *)view;
    }
    view = view.superview;
  }
  return nil;
}
#endif

- (RCTPlatformView *)viewToFocus // [macOS]
{
  return self;
}

- (void)focus
{
  RCTPlatformView *viewToFocus = [self viewToFocus]; // [macOS]

#if TARGET_OS_TV
  RCTSurfaceHostingProxyRootView *rootView = [self containingRootView];
  if (rootView == nil) {
    return;
  }

  rootView.reactPreferredFocusedView = viewToFocus;
  [rootView setNeedsFocusUpdate];
  [rootView updateFocusIfNeeded];
#else
  [viewToFocus becomeFirstResponder];
#endif
}

- (void)blur
{
  [self resignFirstResponder];
}

- (BOOL)becomeFirstResponder
{
  if (![super becomeFirstResponder]) {
    return NO;
  }

  if (_eventEmitter && ReactNativeFeatureFlags::enableImperativeFocus()) {
    _eventEmitter->onFocus();
  }

  return YES;
}

- (BOOL)resignFirstResponder
{
  if (![super resignFirstResponder]) {
    return NO;
  }

  if (_eventEmitter && ReactNativeFeatureFlags::enableImperativeFocus()) {
    _eventEmitter->onBlur();
  }

  return YES;
}
#endif // [macOS]

#if TARGET_OS_TV

- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context
       withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator
{
  if (context.previouslyFocusedView == context.nextFocusedView) {
    return;
  }

  // Do not resignFirstRespodner if we lost focus, let whoever took focus
  // becomeFirstResponder thereby resigning for us. If we resign here,
  // first responder will be assigned to some ancestor view and they
  // can temporarily call onFocus/onBlur
  if (context.nextFocusedView == self) {
    [self becomeFirstResponder];
  } else if (context.previouslyFocusedView == self && context.nextFocusedView == nil) {
    [self resignFirstResponder];
  }

  [super didUpdateFocusInContext:context withAnimationCoordinator:coordinator];
}

#endif

@end

#ifdef __cplusplus
extern "C" {
#endif

// Can't the import generated Plugin.h because plugins are not in this BUCK target
Class<RCTComponentViewProtocol> RCTViewCls(void);

#ifdef __cplusplus
}
#endif

Class<RCTComponentViewProtocol> RCTViewCls(void)
{
  return RCTViewComponentView.class;
}

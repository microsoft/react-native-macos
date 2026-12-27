/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#import <React/RCTUIKit.h> // [macOS]

#import <React/RCTComponentViewProtocol.h>
#import <React/RCTConstants.h>
#import <React/RCTTouchableComponentViewProtocol.h>
#import <React/RendererCore.h>
#import <React/UIView+ComponentViewProtocol.h>
#import <React/View.h>

#if TARGET_OS_OSX // [macOS
#include <react/renderer/components/view/MouseEvent.h>
#endif // macOS]

#include <memory>

namespace facebook::react {
class ImageManager;
} // namespace facebook::react

NS_ASSUME_NONNULL_BEGIN

/**
 * UIView class for <View> component.
 */
@interface RCTViewComponentView : RCTUIView <RCTComponentViewProtocol, RCTTouchableComponentViewProtocol> {
 @protected
  facebook::react::LayoutMetrics _layoutMetrics;
  facebook::react::SharedViewProps _props;
  facebook::react::SharedViewEventEmitter _eventEmitter;
} // [macOS]

/**
 * Represents the `UIView` instance that is being automatically attached to
 * the component view and laid out using on `layoutMetrics` (especially `size`
 * and `padding`) of the component.
 * This view must not be a component view; it's just a convenient way
 * to embed/bridge pure native views as component views.
 * Defaults to `nil`. Assign `nil` to remove view as subview.
 */
@property (nonatomic, strong, nullable) RCTPlatformView *contentView; // [macOS]

/**
 * Provides access to `nativeId` prop of the component.
 * It might be used by subclasses (which need to refer to the view from
 * other platform-specific external views or systems by some id) or
 * by debugging/inspection tools.
 * Defaults to `nil`.
 */
@property (nonatomic, strong, nullable) NSString *nativeId;

/**
 * Returns the object - usually (sub)view - which represents this
 * component view in terms of accessibility.
 * All accessibility properties will be applied to this object.
 * May be overridden in subclass which needs to be accessiblitywise
 * transparent in favour of some subview.
 * Defaults to `self`.
 */
#if !TARGET_OS_OSX // [macOS]
@property (nonatomic, strong, nullable, readonly) NSObject *accessibilityElement;
#else // [macOS
@property (nonatomic, strong, nullable, readonly) NSView *accessibilityElement;
#endif // macOS]

/**
 * Insets used when hit testing inside this view.
 */
@property (nonatomic, assign) UIEdgeInsets hitTestEdgeInsets;

/**
 * Used to load the `url()` entries of `backgroundImage`.
 * Set by `RCTComponentViewRegistry` when it creates the view.
 */
- (void)setBackgroundImageManager:(std::shared_ptr<facebook::react::ImageManager>)imageManager;

/**
 * Enforcing `call super` semantic for overridden methods from `RCTComponentViewProtocol`.
 * The methods update the instance variables.
 */
- (void)updateProps:(const facebook::react::Props::Shared &)props
           oldProps:(const facebook::react::Props::Shared &)oldProps NS_REQUIRES_SUPER;
- (void)updateEventEmitter:(const facebook::react::EventEmitter::Shared &)eventEmitter NS_REQUIRES_SUPER;
- (void)updateLayoutMetrics:(const facebook::react::LayoutMetrics &)layoutMetrics
           oldLayoutMetrics:(const facebook::react::LayoutMetrics &)oldLayoutMetrics NS_REQUIRES_SUPER;
- (void)finalizeUpdates:(RNComponentViewUpdateMask)updateMask NS_REQUIRES_SUPER;
- (void)prepareForRecycle NS_REQUIRES_SUPER;
- (RCTPlatformView *)betterHitTest:(CGPoint)point withEvent:(UIEvent *)event; // [macOS]
#if TARGET_OS_TV
- (UIView *)viewToFocus;
- (void)focus;
- (void)blur;
#endif

/*
 * This is the label that would be coopted by another element
 */
- (NSString *)accessibilityLabelForCoopting;

/*
 * This View has no label and will look to coopt something below it
 */
- (BOOL)wantsToCooptLabel;

#if TARGET_OS_OSX // [macOS
- (BOOL)handleKeyboardEvent:(NSEvent *)event;
- (facebook::react::DataTransfer)dataTransferForPasteboard:(NSPasteboard *)pasteboard;

/*
 * Lays the subviews out from the bottom (or mirrored horizontally), for an inverted ScrollView's
 * content. A subview's own scaleY(-1) / scaleX(-1), which an inverted list gives each cell, is
 * then left off.
 */
@property (nonatomic, assign) BOOL invertsSubviewsVertically;
@property (nonatomic, assign) BOOL invertsSubviewsHorizontally;
- (void)applyFrameForSuperview;
#endif // macOS]

/*
 * This is a fragment of temporary workaround that we need only temporary and will get rid of soon.
 */
- (NSString *)componentViewName_DO_NOT_USE_THIS_IS_BROKEN;

@end

NS_ASSUME_NONNULL_END

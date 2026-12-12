/*
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 */

// [macOS]

#import <TargetConditionals.h>

#if TARGET_OS_OSX
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface NSView (RCTDesktopFocus)
@property (nonatomic, copy, nullable) NSString *desktopFocusMount;
@property (nonatomic, strong, nullable) NSObject *reactDesktopFocusTicket;
- (NSResponder *)reactDesktopFocusResponder;
- (BOOL)reactOwnsDesktopFocus;
- (void)reactDidRequestFocus;
- (void)reactSetDesktopFocusListener:(nullable void (^)(NSDictionary *state))listener;
- (void)reactDesktopFocusWindowChanged;
- (void)reactDesktopFocusChanged:(BOOL)focused;
@end

@interface NSWindow (RCTDesktopFocus)
@property (nonatomic, strong, nullable) NSObject *reactDesktopFocusTicket;
@end

FOUNDATION_EXPORT NSDictionary *RCTDesktopFocusState(NSWindow *_Nullable window, BOOL focused);
FOUNDATION_EXPORT void RCTWithFocusScrollPolicy(NSResponder *target, BOOL preventScroll, dispatch_block_t focus);
FOUNDATION_EXPORT BOOL RCTFocusPreventsScroll(NSResponder *target);

NS_ASSUME_NONNULL_END
#endif

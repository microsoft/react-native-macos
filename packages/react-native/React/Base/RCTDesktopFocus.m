/*
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 */

// [macOS]

#import "RCTDesktopFocus.h"

#if TARGET_OS_OSX
#import <objc/runtime.h>

static char RCTFocusScrollPolicyKey;

BOOL RCTFocusPreventsScroll(NSResponder *target)
{
  return objc_getAssociatedObject(target, &RCTFocusScrollPolicyKey) != nil;
}

void RCTWithFocusScrollPolicy(NSResponder *target, BOOL preventScroll, dispatch_block_t focus)
{
  id previous = objc_getAssociatedObject(target, &RCTFocusScrollPolicyKey);
  objc_setAssociatedObject(
      target, &RCTFocusScrollPolicyKey, preventScroll ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  @try {
    focus();
  } @finally {
    objc_setAssociatedObject(target, &RCTFocusScrollPolicyKey, previous, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
}

NSDictionary *RCTDesktopFocusState(NSWindow *window, BOOL focused)
{
  // AppKit recommends a cue for the focused control even when the app
  // paints its own ring, or the window retains its responder while inactive.
  return @{
    @"focused" : @(focused),
    @"visibility" : focused ? @"visible" : @"hidden",
    @"windowActive" : window ? @(window.keyWindow) : @"unknown",
  };
}

@interface RCTDesktopFocusObserver : NSObject
@property (nonatomic, weak) NSView *view;
@property (nonatomic, copy) void (^listener)(NSDictionary *);
@property (nonatomic, copy) NSDictionary *lastState;
@end

@implementation RCTDesktopFocusObserver
- (void)publish:(BOOL)focused
{
  if (!_view.window) {
    return;
  }
  NSDictionary *state = RCTDesktopFocusState(_view.window, focused);
  if (![state isEqual:_lastState]) {
    _lastState = state;
    _listener(state);
  }
}

- (void)refresh:(NSNotification *)notification
{
  [self publish:_view.reactOwnsDesktopFocus];
}

- (void)attach
{
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  [center removeObserver:self];
  _lastState = nil;
  if (_view.window) {
    for (NSString *name in @[ NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification ]) {
      [center addObserver:self selector:@selector(refresh:) name:name object:_view.window];
    }
    [self refresh:nil];
  }
}
@end

@implementation NSView (RCTDesktopFocus)
- (void)setReactDesktopFocusTicket:(NSObject *)ticket
{
  objc_setAssociatedObject(self, @selector(reactDesktopFocusTicket), ticket, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (NSObject *)reactDesktopFocusTicket
{
  return objc_getAssociatedObject(self, _cmd);
}
- (void)setDesktopFocusMount:(NSString *)mount
{
  objc_setAssociatedObject(self, @selector(desktopFocusMount), mount, OBJC_ASSOCIATION_COPY_NONATOMIC);
}
- (NSString *)desktopFocusMount
{
  return objc_getAssociatedObject(self, _cmd);
}
- (NSResponder *)reactDesktopFocusResponder
{
  return self;
}
- (void)reactDidRequestFocus
{
  // Text inputs apply their existing clear/select-on-focus behavior here.
}
- (BOOL)reactOwnsDesktopFocus
{
  NSResponder *owner = self.window.firstResponder;
  NSResponder *target = self.reactDesktopFocusResponder;
  return owner &&
      (owner == target || ([target isKindOfClass:NSTextField.class] && [(NSTextField *)target currentEditor] == owner));
}
- (void)reactSetDesktopFocusListener:(void (^)(NSDictionary *))listener
{
  RCTDesktopFocusObserver *observer = nil;
  if (listener) {
    observer = [RCTDesktopFocusObserver new];
    observer.view = self;
    observer.listener = listener;
  }
  objc_setAssociatedObject(
      self, @selector(reactDesktopFocusWindowChanged), observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [observer attach];
}
- (void)reactDesktopFocusWindowChanged
{
  if (self.reactDesktopFocusTicket) {
    self.reactDesktopFocusTicket = nil;
  }
  RCTDesktopFocusObserver *observer = objc_getAssociatedObject(self, _cmd);
  [observer attach];
}
- (void)reactDesktopFocusChanged:(BOOL)focused
{
  // An intervening native decision wins even if focus returns to its
  // earlier owner before the queued request executes.
  if (self.window.reactDesktopFocusTicket) {
    self.window.reactDesktopFocusTicket = nil;
  }
  RCTDesktopFocusObserver *observer = objc_getAssociatedObject(self, @selector(reactDesktopFocusWindowChanged));
  [observer publish:focused];
}
@end

@implementation NSWindow (RCTDesktopFocus)
- (void)setReactDesktopFocusTicket:(NSObject *)ticket
{
  objc_setAssociatedObject(self, @selector(reactDesktopFocusTicket), ticket, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (NSObject *)reactDesktopFocusTicket
{
  return objc_getAssociatedObject(self, _cmd);
}
@end
#endif

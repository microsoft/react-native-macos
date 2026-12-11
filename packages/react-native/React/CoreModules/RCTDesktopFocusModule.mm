/*
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 */

#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <FBReactNativeSpec/FBReactNativeSpec.h>
#import <React/RCTDesktopFocus.h>
#import <React/RCTInvalidating.h>
#import "CoreModulesPlugins.h"

using namespace facebook::react;

static NSDictionary *failed(NSString *reason)
{
  return @{@"status" : @"failed", @"reason" : reason, @"effect" : @"none"};
}

@interface RCTDesktopFocusModule : NSObject <NativeDesktopFocusSpec, RCTInvalidating>
@end

@implementation RCTDesktopFocusModule {
  NSMutableDictionary<NSString *, dispatch_block_t> *_pending;
  BOOL _invalidated;
}
RCT_EXPORT_MODULE(DesktopFocus)
@synthesize viewRegistry_DEPRECATED = _viewRegistry_DEPRECATED;

+ (BOOL)requiresMainQueueSetup
{
  return NO;
}
- (dispatch_queue_t)methodQueue
{
  return dispatch_get_main_queue();
}

- (facebook::react::ModuleConstants<JS::NativeDesktopFocus::Constants>)getConstants
{
  return typedConstants<JS::NativeDesktopFocus::Constants>({
      .supportsDesktopFocusEvent = true,
      .supportsViewRequestFocus = true,
      .supportsTextInputRequestFocus = true,
  });
}
- (NSDictionary *)constantsToExport
{
  return [self getConstants];
}

RCT_EXPORT_BLOCKING_SYNCHRONOUS_METHOD(monotonicTime)
{
  return @(NSProcessInfo.processInfo.systemUptime * 1000);
}

RCT_EXPORT_METHOD(
    request : (double)tag mount : (NSString *)mount id : (NSString *)requestId deadline : (double)
        deadline hideCue : (BOOL)hideCue preventScroll : (BOOL)preventScroll resolve : (RCTPromiseResolveBlock)
            resolve reject : (RCTPromiseRejectBlock)reject)
{
  NSView *view = [self.viewRegistry_DEPRECATED viewForReactTag:@(tag)];
  if (_invalidated || ![view.desktopFocusMount isEqualToString:mount]) {
    resolve(failed(@"not-mounted"));
    return;
  }
  NSWindow *window = view.window;
  if (!window) {
    resolve(failed(@"not-ready"));
    return;
  }

  // Admission and commit run on the window's UI executor. A window, not a
  // React root or module instance, owns the pending slot.
  NSObject *ticket = [NSObject new];
  window.reactDesktopFocusTicket = ticket;
  view.reactDesktopFocusTicket = ticket;
  NSResponder *previous = window.firstResponder;
  id previousDelegate = [previous isKindOfClass:NSTextView.class] ? [(NSTextView *)previous delegate] : nil;
  if (!_pending) {
    _pending = [NSMutableDictionary new];
  }
  _pending[requestId] = ^{
    resolve(failed(@"cancelled"));
  };

  dispatch_async(dispatch_get_main_queue(), ^{
    if (!self->_pending[requestId]) {
      return;
    }
    [self->_pending removeObjectForKey:requestId];
    if (view != [self.viewRegistry_DEPRECATED viewForReactTag:@(tag)] ||
        ![view.desktopFocusMount isEqualToString:mount] || view.window != window || !view.reactDesktopFocusTicket) {
      resolve(failed(@"not-mounted"));
      return;
    }
    if (window.reactDesktopFocusTicket != ticket || previous != window.firstResponder ||
        ([previous isKindOfClass:NSTextView.class] && [(NSTextView *)previous delegate] != previousDelegate)) {
      resolve(failed(@"superseded"));
      return;
    }
    window.reactDesktopFocusTicket = nil;
    view.reactDesktopFocusTicket = nil;
    if (NSProcessInfo.processInfo.systemUptime * 1000 >= deadline) {
      resolve(failed(@"timed-out"));
      return;
    }
    BOOL retained = view.reactOwnsDesktopFocus;
    if (!retained) {
      NSResponder *target = view.reactDesktopFocusResponder;
      if (NSIsEmptyRect(view.bounds)) {
        resolve(failed(@"not-ready"));
        return;
      }
      if (view.hiddenOrHasHiddenAncestor || !target.acceptsFirstResponder) {
        resolve(failed(@"not-focusable"));
        return;
      }
      if (window.attachedSheet || (NSApp.modalWindow && NSApp.modalWindow != window && !window.worksWhenModal)) {
        resolve(failed(@"host-blocked"));
        return;
      }
      if (hideCue || preventScroll) {
        // AppKit may reveal a field editor or enforce a system focus ring.
        // Never attempt the move and then try to undo these effects.
        resolve(failed(@"unsupported"));
        return;
      }
      if (NSProcessInfo.processInfo.systemUptime * 1000 >= deadline) {
        resolve(failed(@"timed-out"));
        return;
      }
      [window makeFirstResponder:target];
      if (view.window == window && [view.desktopFocusMount isEqualToString:mount] && view.reactOwnsDesktopFocus) {
        [view reactDidRequestFocus];
      }
    }
    if (view.window == window && [view.desktopFocusMount isEqualToString:mount] && view.reactOwnsDesktopFocus) {
      resolve(@{
        @"status" : @"focused",
        @"effect" : retained ? @"none" : @"focused",
        @"state" : RCTDesktopFocusState(window, YES)
      });
    } else {
      BOOL changed = previous != window.firstResponder ||
          ([previous isKindOfClass:NSTextView.class] && [(NSTextView *)previous delegate] != previousDelegate);
      resolve(@{@"status" : @"refused", @"effect" : changed ? @"changed" : @"none"});
    }
  });
}

RCT_EXPORT_METHOD(cancel : (NSString *)requestId)
{
  dispatch_block_t cancel = _pending[requestId];
  if (cancel) {
    [_pending removeObjectForKey:requestId];
    cancel();
  }
}

- (void)invalidate
{
  _invalidated = YES;
  [_pending removeAllObjects];
}

- (std::shared_ptr<TurboModule>)getTurboModule:(const ObjCTurboModule::InitParams &)params
{
  return std::make_shared<NativeDesktopFocusSpecJSI>(params);
}
@end

Class RCTDesktopFocusCls(void)
{
  return RCTDesktopFocusModule.class;
}
#endif

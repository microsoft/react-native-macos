//
//  RNTesterUnitTests_macOS.m
//  RNTesterUnitTests-macOS
//
//  Created by Jeff Cruikshank on 6/5/17.
//  Copyright © 2017 Facebook. All rights reserved.
//

// [macOS]

#import <React/RCTBridge.h>
#import <React/RCTBridgeModule.h>
#import <React/RCTDesktopFocus.h>
#import <React/RCTMultilineTextInputView.h>
#import <React/RCTSinglelineTextInputView.h>
#import <React/RCTUIKit.h>
#import <React/RCTUtils.h>
#import <React/RCTView.h>
#import <React/UIView+React.h>
#import <XCTest/XCTest.h>
#import "OCMock/OCMock.h"

@interface RCTSafeAreaObservingView : RCTUIView
@property (nonatomic, assign) NSUInteger safeAreaChangeCount;
@property (nonatomic, assign) NSEdgeInsets observedSafeAreaInsets;
@end

@implementation RCTSafeAreaObservingView

- (void)safeAreaInsetsDidChange
{
  [super safeAreaInsetsDidChange];
  self.safeAreaChangeCount++;
  self.observedSafeAreaInsets = self.safeAreaInsets;
}

@end

@interface RNTesterUnitTests_macOS : XCTestCase

@end

// Exercise the ObjC selectors used by both the bridge and generated TurboModule.
@protocol DesktopFocusModuleForTest <RCTBridgeModule>
- (void)request:(double)tag
            mount:(NSString *)mount
               id:(NSString *)requestId
         deadline:(double)deadline
          hideCue:(BOOL)hideCue
    preventScroll:(BOOL)preventScroll
          resolve:(RCTPromiseResolveBlock)resolve
           reject:(RCTPromiseRejectBlock)reject;
- (void)cancel:(NSString *)requestId;
@end

@implementation RNTesterUnitTests_macOS

- (void)testDesktopFocusReceiptsUseTheLocalResponder
{
  RCTUnsafeExecuteOnMainQueueSync(^{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 80)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    @try {
      RCTView *view = [[RCTView alloc] initWithFrame:window.contentView.bounds];
      view.focusable = YES;
      view.reactTag = @1;
      view.desktopFocusMount = @"original";
      [window.contentView addSubview:view];
      RCTBridge *bridge = OCMClassMock(RCTBridge.class);
      __block NSView *input = [[RCTSinglelineTextInputView alloc] initWithBridge:bridge];
      input.frame = NSMakeRect(5, 5, 100, 25);
      input.reactTag = @2;
      input.desktopFocusMount = @"field";
      [view addSubview:input];
      NSTextField *field = (NSTextField *)input.reactDesktopFocusResponder;
      ((RCTSinglelineTextInputView *)input).clearTextOnFocus = YES;
      field.stringValue = @"before focus";
      RCTViewRegistry *registry = [RCTViewRegistry new];
      [registry setBridgelessComponentViewProvider:^NSView *(NSNumber *tag) {
        return tag.integerValue == 1 ? view : input;
      }];
      id<DesktopFocusModuleForTest> module = [NSClassFromString(@"RCTDesktopFocusModule") new];
      XCTAssertNotNil(module);
      module.viewRegistry_DEPRECATED = registry;
      NSMutableArray *states = [NSMutableArray new];
      view.onDesktopFocusChange = ^(NSDictionary *event) {
        [states addObject:event[@"desktopFocus"]];
      };
      XCTAssertEqualObjects(states.lastObject[@"focused"], @NO);
      double deadline = NSProcessInfo.processInfo.systemUptime * 1000 + 5000;
      NSDictionary * (^request)(NSInteger, NSString *, double, BOOL, void (^)(NSString *)) = ^NSDictionary *(
          NSInteger tag, NSString *mount, double budget, BOOL hideCue, void (^beforeCommit)(NSString *)) {
        NSString *requestID = NSUUID.UUID.UUIDString;
        XCTestExpectation *done = [self expectationWithDescription:@"native focus verdict"];
        __block NSDictionary *receipt;
        [module request:tag
                    mount:mount
                       id:requestID
                 deadline:budget
                  hideCue:hideCue
            preventScroll:NO
                  resolve:^(id value) {
                    receipt = value;
                    [done fulfill];
                  }
                   reject:nil];
        if (beforeCommit) {
          beforeCommit(requestID);
        }
        [self waitForExpectations:@[ done ] timeout:2];
        return receipt;
      };

      NSDictionary *focused = request(1, @"original", deadline, YES, nil);
      XCTAssertEqualObjects(focused[@"effect"], @"focused");
      XCTAssertEqual(window.firstResponder, view);
      XCTAssertEqualObjects(focused[@"state"], states.lastObject);
      XCTAssertEqualObjects(focused[@"state"][@"visibility"], @"visible");
      XCTAssertEqualObjects(focused[@"state"][@"windowActive"], @NO);
      XCTAssertEqualObjects(request(1, @"original", deadline, YES, nil)[@"effect"], @"none");
      XCTAssertEqualObjects(request(2, @"field", 0, NO, nil)[@"reason"], @"timed-out");
      XCTAssertEqualObjects(
          request(
              2,
              @"field",
              deadline,
              NO,
              ^(NSString *requestID) {
                [module cancel:requestID];
              })[@"reason"],
          @"cancelled");
      XCTAssertEqual(window.firstResponder, view);

      XCTAssertEqualObjects(
          request(
              2,
              @"field",
              deadline,
              NO,
              ^(NSString *requestID) {
                [module request:1
                            mount:@"original"
                               id:NSUUID.UUID.UUIDString
                         deadline:deadline
                          hideCue:NO
                    preventScroll:NO
                          resolve:^(id value) {
                            XCTAssertEqualObjects(value[@"effect"], @"none");
                          }
                           reject:nil];
              })[@"reason"],
          @"superseded");
      XCTAssertEqualObjects(request(2, @"field", deadline, NO, nil)[@"status"], @"focused");
      XCTAssertEqual(window.firstResponder, field.currentEditor);
      XCTAssertTrue(input.reactOwnsDesktopFocus);
      XCTAssertEqualObjects(field.stringValue, @"");
      field.stringValue = @"retained";
      XCTAssertEqualObjects(request(2, @"field", deadline, NO, nil)[@"effect"], @"none");
      XCTAssertEqualObjects(field.stringValue, @"retained");
      XCTAssertFalse(view.reactOwnsDesktopFocus);
      XCTAssertEqualObjects(states.lastObject[@"visibility"], @"hidden");
      XCTAssertEqualObjects(
          request(
              1,
              @"original",
              deadline,
              NO,
              ^(NSString *requestID) {
                view.desktopFocusMount = @"replacement";
              })[@"reason"],
          @"not-mounted");
      XCTAssertEqual(window.firstResponder, field.currentEditor);
      Class fabricInput = NSClassFromString(@"RCTTextInputComponentView");
      if (fabricInput) {
        input = [[fabricInput alloc] initWithFrame:NSMakeRect(5, 35, 100, 25)];
        input.desktopFocusMount = @"fabric";
        [view addSubview:input];
        NSTextField *fabricField = (NSTextField *)input.reactDesktopFocusResponder;
        XCTAssertEqualObjects(request(2, @"fabric", deadline, NO, nil)[@"effect"], @"focused");
        XCTAssertEqual(window.firstResponder, fabricField.currentEditor);
        XCTAssertTrue(input.reactOwnsDesktopFocus);
        XCTAssertFalse(field.reactOwnsDesktopFocus);
      }
    } @finally {
      [window close];
    }
  });
}

- (void)testDesktopFocusPreventsOnlyTheRequestedReveal
{
  RCTUnsafeExecuteOnMainQueueSync(^{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 240, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSMutableArray *observers = [NSMutableArray new];
    @try {
      NSScrollView * (^scroller)(NSView *, NSRect) = ^NSScrollView *(NSView *parent, NSRect frame) {
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:frame];
        scroll.documentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1000, 100)];
        [parent addSubview:scroll];
        return scroll;
      };
      NSScrollView *outer = scroller(window.contentView, window.contentView.bounds);
      NSScrollView *inner = scroller(outer.documentView, NSMakeRect(500, 0, 240, 100));
      RCTBridge *bridge = OCMClassMock(RCTBridge.class);
      RCTView *view = [RCTView new];
      view.focusable = YES;
      RCTSinglelineTextInputView *field = [[RCTSinglelineTextInputView alloc] initWithBridge:bridge];
      RCTMultilineTextInputView *text = [[RCTMultilineTextInputView alloc] initWithBridge:bridge];
      text.selectTextOnFocus = YES;
      NSMutableArray<NSView *> *targets = [@[ view, field, text ] mutableCopy];
      Class fabricInput = NSClassFromString(@"RCTTextInputComponentView");
      if (fabricInput) {
        [targets addObject:[fabricInput new]];
      }
      for (NSView *target in targets) {
        target.reactTag = @([targets indexOfObjectIdenticalTo:target] + 1);
        target.desktopFocusMount = target.reactTag.stringValue;
        target.frame = NSMakeRect(600, 0, 120, 40);
        [inner.documentView addSubview:target];
      }
      NSTextView *editor = (NSTextView *)text.reactDesktopFocusResponder;
      editor.string = @"select on focus";
      RCTViewRegistry *registry = [RCTViewRegistry new];
      [registry setBridgelessComponentViewProvider:^NSView *(NSNumber *tag) {
        return targets[tag.unsignedIntegerValue - 1];
      }];
      id<DesktopFocusModuleForTest> module = [NSClassFromString(@"RCTDesktopFocusModule") new];
      module.viewRegistry_DEPRECATED = registry;
      void (^request)(NSView *, BOOL) = ^(NSView *target, BOOL preventScroll) {
        XCTestExpectation *done = [self expectationWithDescription:@"focus and subsequent layout"];
        [module request:target.reactTag.doubleValue
                    mount:target.desktopFocusMount
                       id:NSUUID.UUID.UUIDString
                 deadline:NSProcessInfo.processInfo.systemUptime * 1000 + 5000
                  hideCue:YES
            preventScroll:preventScroll
                  resolve:^(id receipt) {
                    XCTAssertEqualObjects(receipt[@"status"], @"focused");
                    XCTAssertEqualObjects(receipt[@"state"][@"visibility"], @"visible");
                    dispatch_async(dispatch_get_main_queue(), ^{
                      [window.contentView layoutSubtreeIfNeeded];
                      [done fulfill];
                    });
                  }
                   reject:nil];
        [self waitForExpectations:@[ done ] timeout:2];
        XCTAssertTrue(target.reactOwnsDesktopFocus);
      };

      [window.contentView layoutSubtreeIfNeeded];
      __block BOOL moved = NO;
      for (NSClipView *clip in @[ outer.contentView, inner.contentView ]) {
        [clip scrollToPoint:NSMakePoint(20, 0)];
        NSPoint start = clip.bounds.origin;
        clip.postsBoundsChangedNotifications = YES;
        [observers
            addObject:[NSNotificationCenter.defaultCenter addObserverForName:NSViewBoundsDidChangeNotification
                                                                      object:clip
                                                                       queue:nil
                                                                  usingBlock:^(NSNotification *note) {
                                                                    moved |= !NSEqualPoints(clip.bounds.origin, start);
                                                                  }]];
      }
      for (NSView *target in targets) {
        XCTAssertTrue(NSIsEmptyRect(target.visibleRect));
        request(target, YES);
        XCTAssertFalse(moved, @"%@ moved an ancestor during preventScroll", target.class);
        if (target == text) {
          XCTAssertTrue(NSEqualRanges(editor.selectedRange, NSMakeRange(0, editor.string.length)));
        }
      }
      request(field, NO);
      XCTAssertTrue(moved);
      XCTAssertGreaterThan(inner.contentView.bounds.origin.x, 20);
    } @finally {
      for (id observer in observers) {
        [NSNotificationCenter.defaultCenter removeObserver:observer];
      }
      [window close];
    }
  });
}

- (void)testSafeAreaCallbackSupportsSuperclassCalls
{
  RCTUnsafeExecuteOnMainQueueSync(^{
    [NSApplication sharedApplication];
    RCTSafeAreaObservingView *view = [RCTSafeAreaObservingView new];
    XCTAssertNoThrow([view safeAreaInsetsDidChange]);
    XCTAssertEqual(view.safeAreaChangeCount, 1u);
  });
}

- (void)testLayoutReportsChangedSafeAreaInsetsOnce
{
  RCTUnsafeExecuteOnMainQueueSync(^{
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    @try {
      RCTSafeAreaObservingView *view = [[RCTSafeAreaObservingView alloc] initWithFrame:window.contentView.bounds];
      window.contentView = view;
      [view layoutSubtreeIfNeeded];
      NSUInteger originalCount = view.safeAreaChangeCount;

      view.additionalSafeAreaInsets = NSEdgeInsetsMake(5, 7, 11, 13);
      view.needsLayout = YES;
      [view layoutSubtreeIfNeeded];
      XCTAssertEqual(view.safeAreaChangeCount, originalCount + 1);
      XCTAssertTrue(NSEdgeInsetsEqual(view.observedSafeAreaInsets, view.safeAreaInsets));

      view.needsLayout = YES;
      [view layoutSubtreeIfNeeded];
      XCTAssertEqual(view.safeAreaChangeCount, originalCount + 1);

      view.additionalSafeAreaInsets = NSEdgeInsetsMake(7, 11, 13, 17);
      view.needsLayout = YES;
      [view layoutSubtreeIfNeeded];
      XCTAssertEqual(view.safeAreaChangeCount, originalCount + 2);
      XCTAssertTrue(NSEdgeInsetsEqual(view.observedSafeAreaInsets, view.safeAreaInsets));
    } @finally {
      [window close];
    }
  });
}

@end

/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#import <React/RCTActionSheetManager.h>

#import <React/RCTBridge.h>
#import <React/RCTConvert.h>
#import <React/RCTLog.h>
#import <React/RCTUIManager.h>
#import <React/RCTUtils.h>

#import <FBReactNativeSpec/FBReactNativeSpec.h>
#import <RCTTypeSafety/RCTConvertHelpers.h>

#import "CoreModulesPlugins.h"

using namespace facebook::react;

#if !TARGET_OS_OSX
@interface RCTActionSheetManager () <NativeActionSheetManagerSpec>
#else // [macOS
@interface RCTActionSheetManager () <NativeActionSheetManagerSpec>
#endif // macOS]

#if !TARGET_OS_OSX // [macOS] Unlike iOS, we will only ever have one NSMenu present at a time
@property (nonatomic, strong) NSMutableArray<UIAlertController *> *alertControllers;
#endif // [macOS]

@end

#if TARGET_OS_OSX // [macOS
// One share: the picker's delegate and its chosen service's, so each share's outcome settles its own
// callbacks even when shares overlap (one still open in Mail while another starts).
@interface RCTSharingSession : NSObject <NSSharingServicePickerDelegate, NSSharingServiceDelegate>
- (instancetype)initWithSubject:(NSString *)subject
             excludedActivities:(NSArray<NSSharingService *> *)excludedActivities
                successCallback:(RCTResponseSenderBlock)successCallback
                failureCallback:(RCTResponseSenderBlock)failureCallback
                       onFinish:(void (^)(RCTSharingSession *session))onFinish;
- (void)finishWithSuccess:(NSArray *)successArguments failure:(NSArray *)failureArguments;
@end

@implementation RCTSharingSession {
  NSString *_subject;
  NSArray<NSSharingService *> *_excludedActivities;
  RCTResponseSenderBlock _successCallback;
  RCTResponseSenderBlock _failureCallback;
  void (^_onFinish)(RCTSharingSession *session);
}

- (instancetype)initWithSubject:(NSString *)subject
             excludedActivities:(NSArray<NSSharingService *> *)excludedActivities
                successCallback:(RCTResponseSenderBlock)successCallback
                failureCallback:(RCTResponseSenderBlock)failureCallback
                       onFinish:(void (^)(RCTSharingSession *session))onFinish
{
  if (self = [super init]) {
    _subject = [subject copy];
    _excludedActivities = [excludedActivities copy];
    _successCallback = successCallback;
    _failureCallback = failureCallback;
    _onFinish = onFinish;
  }
  return self;
}

// A callback may be called once: the first outcome settles the share, and any later one is dropped.
- (void)finishWithSuccess:(NSArray *)successArguments failure:(NSArray *)failureArguments
{
  RCTResponseSenderBlock success = _successCallback;
  RCTResponseSenderBlock failure = _failureCallback;
  void (^onFinish)(RCTSharingSession *) = _onFinish;
  _successCallback = nil;
  _failureCallback = nil;
  _onFinish = nil;
  if (failureArguments != nil && failure != nil) {
    failure(failureArguments);
  } else if (successArguments != nil && success != nil) {
    success(successArguments);
  }
  if (onFinish != nil) {
    onFinish(self);
  }
}

- (void)sharingServicePicker:(NSSharingServicePicker *)sharingServicePicker didChooseSharingService:(NSSharingService *)service
{
  if (service) {
    service.subject = _subject;
  } else {
    // The menu was dismissed without a choice: nothing was shared, as iOS reports a cancel.
    [self finishWithSuccess:@[@NO, (id)kCFNull] failure:nil];
  }
}

// The chosen service reports to its own delegate, not the picker's: without this, neither of the
// two methods below is ever called and the share never settles.
- (id<NSSharingServiceDelegate>)sharingServicePicker:(__unused NSSharingServicePicker *)sharingServicePicker
                           delegateForSharingService:(__unused NSSharingService *)sharingService
{
  return self;
}

- (NSArray<NSSharingService *> *)sharingServicePicker:(__unused NSSharingServicePicker *)sharingServicePicker
                              sharingServicesForItems:(__unused NSArray *)items
                              proposedSharingServices:(NSArray<NSSharingService *> *)proposedServices
{
  NSArray<NSSharingService *> *excluded = _excludedActivities;
  return [proposedServices filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSSharingService *service, __unused NSDictionary<NSString *,id> * _Nullable bindings) {
    return ![excluded containsObject:service];
  }]];
}

- (void)sharingService:(NSSharingService *)sharingService didFailToShareItems:(NSArray *)items error:(NSError *)error
{
  [self finishWithSuccess:nil failure:@[RCTJSErrorFromNSError(error)]];
}

- (void)sharingService:(NSSharingService *)sharingService didShareItems:(NSArray *)items
{
  NSRange range = [sharingService.description rangeOfString:@"\\[com.apple.share.*\\]" options:NSRegularExpressionSearch];
  if (range.location == NSNotFound) {
    [self finishWithSuccess:@[@NO, (id)kCFNull] failure:nil];
    return;
  }
  range.location++; // Start after [
  range.length -= 2; // Remove both [ and ]
  NSString *activityType = [sharingService.description substringWithRange:range];
  [self finishWithSuccess:@[@YES, RCTNullIfNil(activityType)] failure:nil];
}
@end
#endif // macOS]

@implementation RCTActionSheetManager
#if TARGET_OS_OSX // [macOS
{
  /* Unlike UIAlertAction (which takes a block for it's action), NSMenuItem takes a selector.
   * That selector no longer has has access to the method argument `callback`, so we must save it
   * as an instance variable, that we can access in `menuItemDidTap`. We must do this as well for
   * `failureCallback` and `successCallback`.
   */
  NSMapTable *_callbacks;
  // The pickers hold their delegates weakly: each share is kept here until it settles.
  NSMutableSet<RCTSharingSession *> *_sharingSessions;

}
#endif // macOS]

- (instancetype)init
{
  self = [super init];
  if (self != nullptr) {
#if !TARGET_OS_OSX // [macOS]
    _alertControllers = [NSMutableArray new];
#else // [macOS
    _callbacks = [NSMapTable new];
    _sharingSessions = [NSMutableSet new];
#endif // macOS]

  }
  return self;
}

+ (BOOL)requiresMainQueueSetup
{
  return NO;
}

RCT_EXPORT_MODULE()

@synthesize viewRegistry_DEPRECATED = _viewRegistry_DEPRECATED;

#if !TARGET_OS_OSX // [macOS]
- (void)presentViewController:(UIViewController *)alertController
       onParentViewController:(UIViewController *)parentViewController
                anchorViewTag:(NSNumber *)anchorViewTag
{
  alertController.modalPresentationStyle = UIModalPresentationPopover;
  UIView *sourceView = parentViewController.view;

  if (anchorViewTag != nullptr) {
    sourceView = [self.viewRegistry_DEPRECATED viewForReactTag:anchorViewTag];
  } else {
    alertController.popoverPresentationController.permittedArrowDirections = 0;
  }

  if ([UIDevice.currentDevice userInterfaceIdiom] == UIUserInterfaceIdiomPad) {
    // These information only make sense for iPad, where the action sheet needs
    // to be presented from a specific anchor point.
    // Before iOS 26, if these information were passed on an iOS app, the action sheet
    // was ignoring them. after iOS 26, they are took into consideration and the
    // sheet behavior changes, for example the user can interact with the background
    // By applying these informations only to the iPad use case, we revert to the previous
    // behavior.
    alertController.popoverPresentationController.sourceView = sourceView;
    alertController.popoverPresentationController.sourceRect = sourceView.bounds;
  }
  [parentViewController presentViewController:alertController animated:YES completion:nil];
}
#else // [macOS
- (void)presentMenu:(NSMenu *)menu
      anchorViewTag:(NSNumber *)anchorViewTag
{
    NSView *sourceView = nil;
    if (anchorViewTag) {
      sourceView = [self.viewRegistry_DEPRECATED viewForReactTag:anchorViewTag];
    }

    NSPoint location = CGPointZero;
    if (sourceView != nil) {
      // Display under the anchorview
      CGRect bounds = [sourceView bounds];

      CGFloat originX = [sourceView userInterfaceLayoutDirection] == NSUserInterfaceLayoutDirectionRightToLeft ? NSMaxX(bounds) : NSMinX(bounds);
      location = NSMakePoint(originX, NSMaxY(bounds));
    } else {
      // Display at mouse location if no anchorView provided
      location = [NSEvent mouseLocation];
    }
    [menu popUpMenuPositioningItem:menu.itemArray.firstObject atLocation:location inView:sourceView];
}

// The window to show a share menu in: the key one, else the main one, else the app's frontmost
// ordinary window. With focus elsewhere (another app, a system dialog) no window is key, and a
// picker shown from no view never appears and never reports back.
static NSWindow *RCTSharingWindow(void)
{
  NSWindow *keyWindow = NSApp.keyWindow;
  if (keyWindow.isVisible && ![keyWindow isKindOfClass:NSPanel.class]) {
    return keyWindow;
  }
  if (NSApp.mainWindow.isVisible) {
    return NSApp.mainWindow;
  }
  for (NSWindow *candidate in NSApp.orderedWindows) {
    if (candidate.isVisible && candidate.level == NSNormalWindowLevel &&
        ![candidate isKindOfClass:NSPanel.class] && candidate.sheetParent == nil) {
      return candidate;
    }
  }
  return nil;
}

- (void)presentSharingServicePicker:(NSSharingServicePicker *)picker
                      anchorViewTag:(NSNumber *)anchorViewTag
                            session:(RCTSharingSession *)session
{
    NSView *sourceView = nil;
    if (anchorViewTag) {
      sourceView = [self.viewRegistry_DEPRECATED viewForReactTag:anchorViewTag];
    }
    if (sourceView != nil) {
      [picker showRelativeToRect:sourceView.bounds ofView:sourceView preferredEdge:NSRectEdgeMinY];
      return;
    }

    NSWindow *window = RCTSharingWindow();
    NSView *contentView = window.contentView;
    if (contentView == nil) {
      NSError *error = [NSError errorWithDomain:@"RCTActionSheetManager"
                                           code:0
                                       userInfo:@{NSLocalizedDescriptionKey : @"No window to show the share menu in"}];
      [session finishWithSuccess:nil failure:@[RCTJSErrorFromNSError(error)]];
      return;
    }
    // At the pointer, as presentMenu does with no anchor: whatever asked for the menu was just
    // clicked. The whole content view's edge can be off screen in a wide window.
    NSPoint pointer = [contentView convertPoint:[window convertPointFromScreen:NSEvent.mouseLocation] fromView:nil];
    NSRect rect = NSPointInRect(pointer, contentView.bounds) ? NSMakeRect(pointer.x, pointer.y, 1, 1)
                                                             : contentView.bounds;
    [picker showRelativeToRect:rect ofView:contentView preferredEdge:NSRectEdgeMinY];
}
#endif // [macOS]

RCT_EXPORT_METHOD(
    showActionSheetWithOptions : (JS::NativeActionSheetManager::SpecShowActionSheetWithOptionsOptions &)
        options callback : (RCTResponseSenderBlock)callback)
{
#if !TARGET_OS_OSX // [macOS]
  if (RCTRunningInAppExtension()) {
    RCTLogError(@"Unable to show action sheet from app extension");
    return;
  }
#endif // [macOS]

  NSString *title = options.title();
#if !TARGET_OS_OSX // [macOS] Unused on macOS
  NSString *message = options.message();
#endif // [macOS]
  NSArray<NSString *> *buttons = RCTConvertOptionalVecToArray(options.options(), ^id(NSString *element) {
    return element;
  });
  NSArray<NSNumber *> *disabledButtonIndices;
  NSInteger cancelButtonIndex =
      options.cancelButtonIndex() ? [RCTConvert NSInteger:@(*options.cancelButtonIndex())] : -1;
  NSArray<NSNumber *> *destructiveButtonIndices;
  if (options.disabledButtonIndices()) {
    disabledButtonIndices = RCTConvertVecToArray(*options.disabledButtonIndices(), ^id(double element) {
      return @(element);
    });
  }
#if !TARGET_OS_OSX // [macOS] NSMenu doesn't have an equivalent of destructive buttons
  if (options.destructiveButtonIndices()) {
    destructiveButtonIndices = RCTConvertVecToArray(*options.destructiveButtonIndices(), ^id(double element) {
      return @(element);
    });
  } else {
    NSNumber *destructiveButtonIndex = @-1;
    destructiveButtonIndices = @[ destructiveButtonIndex ];
  }
#endif // [macOS]
  NSNumber *anchor = [RCTConvert NSNumber:options.anchor() ? @(*options.anchor()) : nil];
#if !TARGET_OS_OSX // [macOS]
  UIColor *tintColor = [RCTConvert UIColor:options.tintColor() ? @(*options.tintColor()) : nil];
  UIColor *cancelButtonTintColor =
      [RCTConvert UIColor:options.cancelButtonTintColor() ? @(*options.cancelButtonTintColor()) : nil];
  UIColor *disabledButtonTintColor =
      [RCTConvert UIColor:options.disabledButtonTintColor() ? @(*options.disabledButtonTintColor()) : nil];
#endif // [macOS]
  NSString *userInterfaceStyle = [RCTConvert NSString:options.userInterfaceStyle()];

  dispatch_async(dispatch_get_main_queue(), ^{
#if !TARGET_OS_OSX // [macOS]
    UIViewController *controller = RCTPresentedViewController();

    if (controller == nil) {
      // [macOS nil check our dict values before inserting them or we may crash
      RCTLogError(
          @"Tried to display action sheet but there is no application window. options: %@", @{
            @"title" : title ?: @"(null)",
            @"message" : message ?: @"(null)",
            @"options" : buttons,
            @"cancelButtonIndex" : @(cancelButtonIndex),
            @"destructiveButtonIndices" : destructiveButtonIndices,
            @"anchor" : anchor ?: @"(null)",
            @"tintColor" : tintColor ?: @"(null)",
            @"cancelButtonTintColor" : cancelButtonTintColor ?: @"(null)",
            @"disabledButtonTintColor" : disabledButtonTintColor ?: @"(null)",
            @"disabledButtonIndices" : disabledButtonIndices ?: @"(null)",
          });
      // macOS]
      return;
    }
#endif // [macOS]

    /*
     * The `anchor` option takes a view to set as the anchor for the share
     * popup to point to, on iPads running iOS 8. If it is not passed, it
     * defaults to centering the share popup on screen without any arrows.
     */
    NSNumber *anchorViewTag = anchor;

#if !TARGET_OS_OSX // [macOS]
    UIAlertController *alertController = [UIAlertController alertControllerWithTitle:title
                                                                             message:message
                                                                      preferredStyle:UIAlertControllerStyleActionSheet];
#else // [macOS
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title ?: @""];
    [menu setAutoenablesItems:NO];
    [self->_callbacks setObject:callback forKey:menu];
#endif // macOS]

    NSInteger index = 0;
#if !TARGET_OS_OSX // [macOS]
    bool isCancelButtonIndex = false;
    // The handler for a button might get called more than once when tapping outside
    // the action sheet on iPad. RCTResponseSenderBlock can only be called once so
    // keep track of callback invocation here.
    __block bool callbackInvoked = false;
#endif  // [macOS]
    for (NSString *option in buttons) {
#if !TARGET_OS_OSX // [macOS]
      UIAlertActionStyle style = UIAlertActionStyleDefault;
      if ([destructiveButtonIndices containsObject:@(index)]) {
        style = UIAlertActionStyleDestructive;
      } else if (index == cancelButtonIndex) {
        style = UIAlertActionStyleCancel;
        isCancelButtonIndex = true;
      }

      NSInteger localIndex = index;
      UIAlertAction *actionButton = [UIAlertAction actionWithTitle:option
                                                             style:style
                                                           handler:^(__unused UIAlertAction *action) {
                                                             if (!callbackInvoked) {
                                                               callbackInvoked = true;
                                                               [self->_alertControllers removeObject:alertController];
                                                               callback(@[ @(localIndex) ]);
                                                             }
                                                           }];
      if (isCancelButtonIndex && cancelButtonTintColor != NULL) {
        [actionButton setValue:cancelButtonTintColor forKey:@"titleTextColor"];
      } else if (style != UIAlertActionStyleDestructive) {
        // iOS 26 does not apply the tint color automatically to all the buttons.
        // So we ca forcibly apply the tint color to all the buttons that are not
        // destructive (which usually have a different tint color) nor they are
        // cancel buttons (which might have a different tint color).
        // This makes the Action Sheet behave as in iOS < 26.
        [actionButton setValue:tintColor forKey:@"titleTextColor"];
      }
      [alertController addAction:actionButton];
#else // [macOS
      if (index == cancelButtonIndex) {
        // NSMenu doesn't need a cancel button, you can just click outside the menu
        continue;
      }

      NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:option action:@selector(menuItemDidTap:) keyEquivalent:@""];
      [item setTag:index];
      [item setTarget:self];
      [menu addItem:item];
#endif // macOS]
      index++;
    }

    if (disabledButtonIndices != nullptr) {
      for (NSNumber *disabledButtonIndex in disabledButtonIndices) {
        if ([disabledButtonIndex integerValue] < buttons.count) {
#if !TARGET_OS_OSX // [macOS]
          UIAlertAction *action = alertController.actions[[disabledButtonIndex integerValue]];
          [action setEnabled:false];
          if (disabledButtonTintColor != nullptr) {
            [action setValue:disabledButtonTintColor forKey:@"titleTextColor"];
          }
#else // [macOS
          NSMenuItem *menuItem = [[menu itemArray] objectAtIndex:[disabledButtonIndex integerValue]];
          [menuItem setEnabled:NO];
#endif // macOS]
        } else {
          RCTLogError(
              @"Index %@ from `disabledButtonIndices` is out of bounds. Maximum index value is %@.",
              @([disabledButtonIndex integerValue]),
              @(buttons.count - 1));
          return;
        }
      }
    }

#if !TARGET_OS_OSX // [macOS]
    alertController.view.tintColor = tintColor;

    if (userInterfaceStyle == nil || [userInterfaceStyle isEqualToString:@""]) {
      alertController.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    } else if ([userInterfaceStyle isEqualToString:@"dark"]) {
      alertController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    } else if ([userInterfaceStyle isEqualToString:@"light"]) {
      alertController.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    }
#endif // [macOS]

#if !TARGET_OS_OSX // [macOS]
    [self->_alertControllers addObject:alertController];
    [self presentViewController:alertController onParentViewController:controller anchorViewTag:anchorViewTag];
#else // [macOS
    [self presentMenu:menu anchorViewTag:anchorViewTag];
#endif // macOS]
  });
}

RCT_EXPORT_METHOD(dismissActionSheet)
{
#if !TARGET_OS_OSX // [macOS]
  if (_alertControllers.count == 0) {
    RCTLogWarn(@"Unable to dismiss action sheet");
  }

  UIAlertController *alertController = [_alertControllers lastObject];
  dispatch_async(dispatch_get_main_queue(), ^{
    [alertController dismissViewControllerAnimated:YES completion:nil];
    [self->_alertControllers removeLastObject];
  });
#endif // [macOS]
}

RCT_EXPORT_METHOD(
    showShareActionSheetWithOptions : (JS::NativeActionSheetManager::SpecShowShareActionSheetWithOptionsOptions &)
        options failureCallback : (RCTResponseSenderBlock)failureCallback successCallback : (RCTResponseSenderBlock)
            successCallback)
{
#if !TARGET_OS_OSX // [macOS]
  if (RCTRunningInAppExtension()) {
    RCTLogError(@"Unable to show action sheet from app extension");
    return;
  }
#endif // [macOS]

  NSMutableArray<id> *items = [NSMutableArray array];
  NSString *message = options.message();
  NSURL *URL = [RCTConvert NSURL:options.url()];
  NSString *subject = options.subject();
  NSArray *excludedActivityTypes =
      RCTConvertOptionalVecToArray(options.excludedActivityTypes(), ^id(NSString *element) {
        return element;
      });
  NSString *userInterfaceStyle = [RCTConvert NSString:options.userInterfaceStyle()];
  NSNumber *anchorViewTag = [RCTConvert NSNumber:options.anchor() ? @(*options.anchor()) : nil];
  RCTPlatformColor *tintColor = [RCTConvert UIColor:options.tintColor() ? @(*options.tintColor()) : nil]; // [macOS]

  dispatch_async(dispatch_get_main_queue(), ^{
    if (message != nullptr) {
      [items addObject:message];
    }
    if (URL != nullptr) {
      if ([URL.scheme.lowercaseString isEqualToString:@"data"]) {
        NSError *error;
        NSData *data = [NSData dataWithContentsOfURL:URL options:(NSDataReadingOptions)0 error:&error];
        if (data == nullptr) {
          failureCallback(@[ RCTJSErrorFromNSError(error) ]);
          return;
        }
        [items addObject:data];
      } else {
        [items addObject:URL];
      }
    }
    if (items.count == 0) {
      RCTLogError(@"No `url` or `message` to share");
#if TARGET_OS_OSX // [macOS
      // The JS side waits on one callback or the other.
      failureCallback(@[ RCTJSErrorFromNSError([NSError errorWithDomain:@"RCTActionSheetManager"
                                                                   code:0
                                                               userInfo:@{NSLocalizedDescriptionKey : @"Nothing to share"}]) ]);
#endif // macOS]
      return;
    }

#if !TARGET_OS_OSX // [macOS]
    UIActivityViewController *shareController = [[UIActivityViewController alloc] initWithActivityItems:items
                                                                                  applicationActivities:nil];
#else // [macOS
    NSSharingServicePicker *picker = [[NSSharingServicePicker alloc] initWithItems:items];
    NSArray<NSSharingService *> *excludedActivities = nil;
#endif // macOS]

    if (subject != nullptr) {
#if !TARGET_OS_OSX // [macOS]
      [shareController setValue:subject forKey:@"subject"];
#endif // [macOS]
    }
    if (excludedActivityTypes != nullptr) {
#if !TARGET_OS_OSX // [macOS]
      shareController.excludedActivityTypes = excludedActivityTypes;
#else // [macOS
      NSMutableArray<NSSharingService*> *excludedTypes = [NSMutableArray array];
      for (NSString *excludeActivityType in excludedActivityTypes) {
        NSSharingService *sharingService = [NSSharingService sharingServiceNamed:excludeActivityType];
        if (sharingService) {
          [excludedTypes addObject:sharingService];
        }
      }
      excludedActivities = excludedTypes.copy;
#endif // macOS]
    }

#if !TARGET_OS_OSX // [macOS]
    UIViewController *controller = RCTPresentedViewController();
    shareController.completionWithItemsHandler =
        ^(NSString *activityType, BOOL completed, __unused NSArray *returnedItems, NSError *activityError) {
          if (activityError != nullptr) {
            failureCallback(@[ RCTJSErrorFromNSError(activityError) ]);
          } else if (completed || activityType == nil) {
            successCallback(@[ @(completed), RCTNullIfNil(activityType) ]);
          }
        };
#else // [macOS
    __weak __typeof(self) weakSelf = self;
    RCTSharingSession *session = [[RCTSharingSession alloc] initWithSubject:subject
                                                         excludedActivities:excludedActivities
                                                            successCallback:successCallback
                                                            failureCallback:failureCallback
                                                                   onFinish:^(RCTSharingSession *finished) {
                                                                     __typeof(self) strongSelf = weakSelf;
                                                                     if (strongSelf != nil) {
                                                                       [strongSelf->_sharingSessions removeObject:finished];
                                                                     }
                                                                   }];
    [self->_sharingSessions addObject:session];
    picker.delegate = session;
#endif // macOS]

#if !TARGET_OS_OSX // [macOS]
    shareController.view.tintColor = tintColor;

    if (userInterfaceStyle == nil || [userInterfaceStyle isEqualToString:@""]) {
      shareController.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    } else if ([userInterfaceStyle isEqualToString:@"dark"]) {
      shareController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    } else if ([userInterfaceStyle isEqualToString:@"light"]) {
      shareController.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    }
#endif // macOS]

#if !TARGET_OS_OSX // [macOS]
    [self presentViewController:shareController onParentViewController:controller anchorViewTag:anchorViewTag];
#else // [macOS
    [self presentSharingServicePicker:picker anchorViewTag:anchorViewTag session:session];
#endif // macOS]
  });
}

#if TARGET_OS_OSX // [macOS

#pragma mark - NSMenu actions

- (void)menuItemDidTap:(NSMenuItem*)menuItem
{
  NSMenu *menu = menuItem.menu;
  NSInteger buttonIndex = menuItem.tag;
  RCTResponseSenderBlock callback = [_callbacks objectForKey:menu];
  if (callback) {
    callback(@[@(buttonIndex)]);
    [_callbacks removeObjectForKey:menu];
  } else {
    RCTLogWarn(@"No callback registered for menu: %@", menu.title);
  }
}
#endif // macOS]

- (std::shared_ptr<TurboModule>)getTurboModule:(const ObjCTurboModule::InitParams &)params
{
  return std::make_shared<NativeActionSheetManagerSpecJSI>(params);
}

@end

Class RCTActionSheetManagerCls(void)
{
  return RCTActionSheetManager.class;
}
/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#import <React/RCTDevMenu.h>

#import <FBReactNativeSpec/FBReactNativeSpec.h>
#import <React/RCTBridge+Private.h>
#import <React/RCTBundleURLProvider.h>
#import <React/RCTDefines.h>
#import <React/RCTDevSettings.h>
#if !TARGET_OS_OSX // [macOS]
#import <React/RCTKeyCommands.h>
#endif // [macOS]
#import <React/RCTLog.h>
#import <React/RCTReloadCommand.h>
#import <React/RCTUtils.h>
#import "CoreModulesPlugins.h"

#if RCT_DEV_MENU
#if RCT_ENABLE_INSPECTOR
#import <React/RCTInspectorDevServerHelper.h>
#endif
#if defined(WITH_PERFETTO) && TARGET_OS_IOS
#import <reactperflogger/ReactPerfettoTraceRecorder.h>
#endif

@protocol RCTDevMenuItemProvider
- (RCTDevMenuItem *)devMenuItem;
@end

NSString *const RCTShowDevMenuNotification = @"RCTShowDevMenuNotification";

#if !TARGET_OS_OSX // [macOS]
// The bundler the app uses now, to prefill Configure Bundler: the host of the bundle URL, then the saved
// jsLocation, then ip.txt (written by react-native-xcode.sh for devices), then localhost.
static void RCTDevMenuGetCurrentBundler(NSURL *bundleURL, NSString **host, NSNumber **port)
{
  NSString *currentHost = bundleURL.host;
  NSNumber *currentPort = bundleURL.port;
  RCTBundleURLProvider *bundleURLProvider = [RCTBundleURLProvider sharedSettings];

  NSString *jsLocation = bundleURLProvider.jsLocation;
  if (currentHost.length == 0 && jsLocation.length > 0) {
    NSString *jsLocationURLString = [jsLocation containsString:@"://"]
        ? jsLocation
        : [NSString stringWithFormat:@"%@://%@", bundleURLProvider.packagerScheme, jsLocation];
    NSURLComponents *jsLocationComponents = [NSURLComponents componentsWithString:jsLocationURLString];
    currentHost = jsLocationComponents.host;
    currentPort = jsLocationComponents.port;
  }

  if (currentHost.length == 0) {
    NSString *ipPath = [[NSBundle mainBundle] pathForResource:@"ip" ofType:@"txt"];
    if (ipPath != nil) {
      currentHost = [[NSString stringWithContentsOfFile:ipPath encoding:NSUTF8StringEncoding error:nil]
          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
  }

  *host = currentHost.length > 0 ? currentHost : @"localhost";
  *port = currentPort ?: @(RCT_METRO_PORT);
}
#endif // [macOS]

@implementation RCTDevMenuConfiguration
- (instancetype)initWithDevMenuEnabled:(BOOL)devMenuEnabled
                   shakeGestureEnabled:(BOOL)shakeGestureEnabled
              keyboardShortcutsEnabled:(BOOL)keyboardShortcutsEnabled
{
  if (self = [super init]) {
    _devMenuEnabled = devMenuEnabled;
    _shakeGestureEnabled = shakeGestureEnabled;
    _keyboardShortcutsEnabled = keyboardShortcutsEnabled;
  }
  return self;
}

+ (instancetype)defaultConfiguration
{
  return [[self alloc] initWithDevMenuEnabled:RCT_DEV_MENU
                          shakeGestureEnabled:RCT_DEV_MENU
                     keyboardShortcutsEnabled:RCT_DEV_MENU];
}
@end

#if !TARGET_OS_OSX // [macOS]

// [macOS
typedef void (*MotionEndedWithEventImpType)(id self, SEL selector, UIEventSubtype motion, UIEvent *event);
static MotionEndedWithEventImpType RCTOriginalUIWindowMotionEndedWithEventImp = nil;
// macOS]

@implementation UIWindow (RCTDevMenu)

- (void)RCT_motionEnded:(__unused UIEventSubtype)motion withEvent:(UIEvent *)event
{
  RCTOriginalUIWindowMotionEndedWithEventImp(self, @selector(motionEnded:withEvent:), motion, event); // [macOS]
  if (event.subtype == UIEventSubtypeMotionShake) {
    [[NSNotificationCenter defaultCenter] postNotificationName:RCTShowDevMenuNotification object:nil];
  }
}

@end

#endif // [macOS]

@implementation RCTDevMenuItem {
  RCTDevMenuItemTitleBlock _titleBlock;
  dispatch_block_t _handler;
}

- (instancetype)initWithTitleBlock:(RCTDevMenuItemTitleBlock)titleBlock handler:(dispatch_block_t)handler
{
  if ((self = [super init]) != nullptr) {
    _titleBlock = [titleBlock copy];
    _handler = [handler copy];
  }
  return self;
}

RCT_NOT_IMPLEMENTED(-(instancetype)init)

+ (instancetype)buttonItemWithTitleBlock:(NSString * (^)(void))titleBlock handler:(dispatch_block_t)handler
{
  return [[self alloc] initWithTitleBlock:titleBlock handler:handler];
}

+ (instancetype)buttonItemWithTitle:(NSString *)title handler:(dispatch_block_t)handler
{
  return [[self alloc]
      initWithTitleBlock:^NSString * {
        return title;
      }
                 handler:handler];
}

- (void)callHandler
{
  if (_handler != nullptr) {
    _handler();
  }
}

- (NSString *)title
{
  if (_titleBlock != nullptr) {
    return _titleBlock();
  }
  return nil;
}

@end

#if !TARGET_OS_OSX // [macOS]
typedef void (^RCTDevMenuAlertActionHandler)(UIAlertAction *action);
#else // [macOS
typedef void (^RCTDevMenuAlertActionHandler)(NSModalResponse response);
#endif // macOS]

@interface RCTDevMenu () <RCTBridgeModule, RCTInvalidating, NativeDevMenuSpec>

@end

#if defined(WITH_PERFETTO) && TARGET_OS_IOS
static void RCTSharePerfettoTrace(NSString *filePath)
{
  UIViewController *presentingViewController = RCTPresentedViewController();
  UIActivityViewController *activityViewController =
      [[UIActivityViewController alloc] initWithActivityItems:@[ [NSURL fileURLWithPath:filePath] ]
                                        applicationActivities:nil];
  // iPad presents the share sheet as a popover, which needs an anchor.
  UIPopoverPresentationController *popover = activityViewController.popoverPresentationController;
  CGRect bounds = presentingViewController.view.bounds;
  popover.sourceView = presentingViewController.view;
  popover.sourceRect = CGRectMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds), 0, 0);
  popover.permittedArrowDirections = 0;
  [presentingViewController presentViewController:activityViewController animated:YES completion:nil];
}

static void RCTTogglePerfettoTrace(void)
{
  // Starting blocks until the tracing session has started, and stopping until the trace is written.
  static dispatch_queue_t queue;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    queue = dispatch_queue_create("com.facebook.react.PerfettoTrace", DISPATCH_QUEUE_SERIAL);
  });
  BOOL shouldStop = facebook::react::ReactPerfettoTraceRecorder::getInstance().isRecording();
  dispatch_async(queue, ^{
    auto &recorder = facebook::react::ReactPerfettoTraceRecorder::getInstance();
    if (!shouldStop) {
      if (!recorder.isRecording() && !recorder.startRecording()) {
        RCTLogWarn(@"Failed to start recording a Perfetto trace");
      }
      return;
    }
    if (!recorder.isRecording()) {
      return;
    }

    NSString *fileName =
        [NSString stringWithFormat:@"react-native-%lld.pftrace", (long long)[NSDate date].timeIntervalSince1970];
    NSString *filePath = [NSTemporaryDirectory() stringByAppendingPathComponent:fileName];
    if (!recorder.stopRecording(filePath.UTF8String)) {
      RCTLogWarn(@"Failed to write the Perfetto trace to %@", filePath);
      return;
    }
    RCTLogInfo(@"Wrote the Perfetto trace to %@", filePath);
    dispatch_async(dispatch_get_main_queue(), ^{
      RCTSharePerfettoTrace(filePath);
    });
  });
}
#endif

@implementation RCTDevMenu {
#if !TARGET_OS_OSX // [macOS]
  UIAlertController *_actionSheet;
#else // [macOS
  NSAlert *_alert;
#endif // [macOS]
  NSMutableArray<RCTDevMenuItem *> *_extraMenuItems;
}

@synthesize moduleRegistry = _moduleRegistry;
@synthesize callableJSModules = _callableJSModules;
@synthesize bundleManager = _bundleManager;

RCT_EXPORT_MODULE()

+ (void)initialize
{
#if !TARGET_OS_OSX // [macOS]
  // We're swizzling here because it's poor form to override methods in a category,
  RCTOriginalUIWindowMotionEndedWithEventImp = (MotionEndedWithEventImpType) RCTSwapInstanceMethods([UIWindow class], @selector(motionEnded:withEvent:), @selector(RCT_motionEnded:withEvent:)); // [macOS]
#endif // [macOS]
}

+ (BOOL)requiresMainQueueSetup
{
  return YES;
}

- (instancetype)init
{
  if ((self = [super init]) != nullptr) {
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(showOnShake)
                                                 name:RCTShowDevMenuNotification
                                               object:nil];
    _extraMenuItems = [NSMutableArray new];

    _keyboardShortcutsEnabled = true;
    _devMenuEnabled = true;
    [self registerHotkeys];
  }
  return self;
}

- (void)registerHotkeys
{
#if TARGET_OS_SIMULATOR || TARGET_OS_MACCATALYST
  RCTKeyCommands *commands = [RCTKeyCommands sharedInstance];
  __weak __typeof(self) weakSelf = self;

  // Toggle debug menu
  [commands registerKeyCommandWithInput:@"d"
                          modifierFlags:UIKeyModifierCommand
                                 action:^(__unused UIKeyCommand *command) {
                                   [weakSelf toggle];
                                 }];

  // Toggle element inspector
  [commands registerKeyCommandWithInput:@"i"
                          modifierFlags:UIKeyModifierCommand
                                 action:^(__unused UIKeyCommand *command) {
                                   [(RCTDevSettings *)[weakSelf.moduleRegistry moduleForName:"DevSettings"]
                                       toggleElementInspector];
                                 }];
#endif
}

- (void)unregisterHotkeys
{
#if TARGET_OS_SIMULATOR || TARGET_OS_MACCATALYST
  RCTKeyCommands *commands = [RCTKeyCommands sharedInstance];

  [commands unregisterKeyCommandWithInput:@"d" modifierFlags:UIKeyModifierCommand];
  [commands unregisterKeyCommandWithInput:@"i" modifierFlags:UIKeyModifierCommand];
#endif
}

- (BOOL)isHotkeysRegistered
{
#if TARGET_OS_SIMULATOR || TARGET_OS_MACCATALYST
  RCTKeyCommands *commands = [RCTKeyCommands sharedInstance];

  return [commands isKeyCommandRegisteredForInput:@"d" modifierFlags:UIKeyModifierCommand] &&
      [commands isKeyCommandRegisteredForInput:@"i" modifierFlags:UIKeyModifierCommand];
#else
  return NO;
#endif
}

- (BOOL)isReloadCommandRegistered
{
#if TARGET_OS_SIMULATOR || TARGET_OS_MACCATALYST
  RCTKeyCommands *commands = [RCTKeyCommands sharedInstance];
  return [commands isKeyCommandRegisteredForInput:@"r" modifierFlags:UIKeyModifierCommand];
#else
  return NO;
#endif
}

- (void)unregisterReloadCommand
{
#if TARGET_OS_SIMULATOR || TARGET_OS_MACCATALYST
  RCTKeyCommands *commands = [RCTKeyCommands sharedInstance];
  [commands unregisterKeyCommandWithInput:@"r" modifierFlags:UIKeyModifierCommand];
#endif
}

- (dispatch_queue_t)methodQueue
{
  return dispatch_get_main_queue();
}

- (void)invalidate
{
  _presentedItems = nil;
#if !TARGET_OS_OSX // [macOS]
  [_actionSheet dismissViewControllerAnimated:YES
                                   completion:^(void){
                                   }];
#endif // [macOS]
}

- (void)showOnShake
{
  if ([((RCTDevSettings *)[_moduleRegistry moduleForName:"DevSettings"]) isShakeToShowDevMenuEnabled]) {
    NSMutableArray<RCTPlatformWindow *> *windows = [NSMutableArray new]; // [macOS]
#if !TARGET_OS_OSX // [macOS]
    for (UIWindowScene *scene in RCTSharedApplication().connectedScenes) {
      [windows addObjectsFromArray:scene.windows];
    }
#endif // [macOS]
    // Look for a React Native root view (RCTSurfaceHostingView, RCTSurfaceView or RCTRootView), not only for
    // mounted content. When the bundle fails to load no RCTView is ever mounted, and the dev menu is how the
    // developer points the app at a reachable bundler.
    NSArray<NSString *> *reactViewClassNamePrefixes = @[ @"RCTView", @"RCTSurface", @"RCTRootView" ];
    for (RCTPlatformWindow *window in windows) { // [macOS]
      NSString *recursiveDescription = [window valueForKey:@"recursiveDescription"];
      for (NSString *classNamePrefix in reactViewClassNamePrefixes) {
        if ([recursiveDescription containsString:classNamePrefix]) {
          [self show];
          return;
        }
      }
    }
  }
}

#if !TARGET_OS_OSX // [macOS]
- (void)toggle
{
  if (_actionSheet.isBeingPresented || _actionSheet.beingDismissed) {
    return;
  }
  if (_actionSheet != nullptr) {
    [_actionSheet dismissViewControllerAnimated:YES
                                     completion:^(void) {
                                       self->_actionSheet = nil;
                                     }];

  } else {
    [self show];
  }
}
#endif // macOS]

- (BOOL)isActionSheetShown
{
#if !TARGET_OS_OSX // [macOS]
  return _actionSheet != nil;
#else // [macOS
  return _alert != nil;
#endif // macOS]
}

- (void)addItem:(NSString *)title handler:(void (^)(void))handler
{
  [self addItem:[RCTDevMenuItem buttonItemWithTitle:title handler:handler]];
}

- (void)addItem:(RCTDevMenuItem *)item
{
  [_extraMenuItems addObject:item];
}

- (void)setKeyboardShortcutsEnabled:(BOOL)keyboardShortcutsEnabled
{
  if (_keyboardShortcutsEnabled != keyboardShortcutsEnabled) {
    [self setHotkeysEnabled:keyboardShortcutsEnabled];

    if (!keyboardShortcutsEnabled) {
      [self disableReloadCommand];
    }
  }
}

- (void)setDefaultJSBundle
{
  [[RCTBundleURLProvider sharedSettings] resetToDefaults];
  self->_bundleManager.bundleURL = [[RCTBundleURLProvider sharedSettings] jsBundleURLForFallbackExtension:nil];
  RCTTriggerReloadCommandListeners(@"Dev menu - reset to default");
}

- (NSArray<RCTDevMenuItem *> *)_menuItemsToPresent
{
  NSMutableArray<RCTDevMenuItem *> *items = [NSMutableArray new];

  // Add built-in items
  __weak RCTDevSettings *devSettings = [_moduleRegistry moduleForName:"DevSettings"];
  __weak RCTDevMenu *weakSelf = self;
  __weak RCTBundleManager *bundleManager = _bundleManager;

  [items addObject:[RCTDevMenuItem buttonItemWithTitle:@"Reload"
                                               handler:^{
                                                 RCTTriggerReloadCommandListeners(@"Dev menu - reload");
                                               }]];

  if (!devSettings.isProfilingEnabled) {
#if RCT_ENABLE_INSPECTOR
    if (devSettings.isDeviceDebuggingAvailable) {
      // On-device JS debugging (CDP). Render action to open debugger frontend.
      BOOL isDisconnected = RCTInspectorDevServerHelper.isPackagerDisconnected;
      NSString *title = isDisconnected
          ? [NSString stringWithFormat:@"Connect to %@ to debug JavaScript", RCT_PACKAGER_NAME]
          : @"Open DevTools";
      RCTDevMenuItem *item = [RCTDevMenuItem
          buttonItemWithTitle:title
                      handler:^{
                        [RCTInspectorDevServerHelper
                                openDebugger:bundleManager.bundleURL
                            withErrorMessage:
                                @"Failed to open debugger. Please check that the dev server is running and reload the app."];
                      }];
      [item setDisabled:isDisconnected];
      [items addObject:item];
    }
#endif
  }

  [items addObject:[RCTDevMenuItem
                       buttonItemWithTitleBlock:^NSString * {
                         return @"Toggle Element Inspector";
                       }
                       handler:^{
                         [devSettings toggleElementInspector];
                       }]];

  if (devSettings.isHotLoadingAvailable) {
    [items addObject:[RCTDevMenuItem
                         buttonItemWithTitleBlock:^NSString * {
                           // Previously known as "Hot Reloading". We won't use this term anymore.
                           return devSettings.isHotLoadingEnabled ? @"Disable Fast Refresh" : @"Enable Fast Refresh";
                         }
                         handler:^{
                           devSettings.isHotLoadingEnabled = !devSettings.isHotLoadingEnabled;
                         }]];
  }

  id perfMonitorItemOpaque = [_moduleRegistry moduleForName:"PerfMonitor"];
  SEL devMenuItem = @selector(devMenuItem);
  if ([perfMonitorItemOpaque respondsToSelector:devMenuItem]) {
    RCTDevMenuItem *perfMonitorItem = [perfMonitorItemOpaque devMenuItem];
    [items addObject:perfMonitorItem];
  }

#if defined(WITH_PERFETTO) && TARGET_OS_IOS
  [items addObject:[RCTDevMenuItem
                       buttonItemWithTitleBlock:^NSString * {
                         return facebook::react::ReactPerfettoTraceRecorder::getInstance().isRecording()
                             ? @"Stop Perfetto Trace"
                             : @"Start Perfetto Trace";
                       }
                       handler:^{
                         RCTTogglePerfettoTrace();
                       }]];
#endif

  [items
      addObject:[RCTDevMenuItem
                    buttonItemWithTitleBlock:^NSString * {
                      return @"Configure Bundler";
                    }
                    handler:^{
#if !TARGET_OS_OSX // [macOS]
                      NSString *currentHost = nil;
                      NSNumber *currentPort = nil;
                      RCTDevMenuGetCurrentBundler(bundleManager.bundleURL, &currentHost, &currentPort);

                      UIAlertController *alertController = [UIAlertController
                          alertControllerWithTitle:@"Configure Bundler"
                                           message:@"Provide a custom bundler address, port, and entrypoint."
                                    preferredStyle:UIAlertControllerStyleAlert];
                      [alertController addTextFieldWithConfigurationHandler:^(UITextField *textField) {
                        textField.placeholder = @"0.0.0.0";
                        textField.text = currentHost;
                      }];
                      [alertController addTextFieldWithConfigurationHandler:^(UITextField *textField) {
                        textField.placeholder = @"8081";
                        textField.text = currentPort.stringValue;
                      }];
                      [alertController addTextFieldWithConfigurationHandler:^(UITextField *textField) {
                        textField.placeholder = @"index";
                      }];
                      [alertController
                          addAction:[UIAlertAction
                                        actionWithTitle:@"Apply Changes"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
                                                  NSArray *textfields = alertController.textFields;
                                                  UITextField *ipTextField = textfields[0];
                                                  UITextField *portTextField = textfields[1];
                                                  UITextField *bundleRootTextField = textfields[2];
                                                  NSString *bundleRoot = bundleRootTextField.text;
                                                  if (ipTextField.text.length == 0 && portTextField.text.length == 0) {
                                                    [weakSelf setDefaultJSBundle];
                                                    return;
                                                  }
                                                  NSNumberFormatter *formatter = [NSNumberFormatter new];
                                                  formatter.numberStyle = NSNumberFormatterDecimalStyle;
                                                  NSNumber *portNumber =
                                                      [formatter numberFromString:portTextField.text];
                                                  if (portNumber == nil) {
                                                    portNumber = [NSNumber numberWithInt:RCT_METRO_PORT];
                                                  }
                                                  [RCTBundleURLProvider sharedSettings].jsLocation = [NSString
                                                      stringWithFormat:@"%@:%d", ipTextField.text, portNumber.intValue];
                                                  if (bundleRoot.length == 0) {
                                                    [bundleManager resetBundleURL];
                                                  } else {
                                                    bundleManager.bundleURL = [[RCTBundleURLProvider sharedSettings]
                                                        jsBundleURLForBundleRoot:bundleRoot];
                                                  }

                                                  RCTTriggerReloadCommandListeners(@"Dev menu - apply changes");
                                                }]];
                      [alertController addAction:[UIAlertAction actionWithTitle:@"Reset to Default"
                                                                          style:UIAlertActionStyleDefault
                                                                        handler:^(__unused UIAlertAction *action) {
                                                                          [weakSelf setDefaultJSBundle];
                                                                        }]];
                      UIAlertAction *configCancelAction =
                          [UIAlertAction actionWithTitle:@"Cancel"
                                                   style:UIAlertActionStyleCancel
                                                 handler:^(__unused UIAlertAction *action) {
                                                   return;
                                                 }];
                      [configCancelAction setValue:[UIColor systemRedColor] forKey:@"titleTextColor"];
                      [alertController addAction:configCancelAction];
                      [RCTPresentedViewController() presentViewController:alertController animated:YES completion:NULL];
#else // [macOS
                      NSAlert *alert = [NSAlert new];
                      [alert setMessageText:@"Change packager location"];
                      [alert setInformativeText:@"Input packager IP, port and entrypoint"];

                      // Create accessory view with text fields
                      NSView *accessoryView = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 300.0, 90.0)];

                      // IP Address text field
                      NSTextField *ipTextField = [[NSTextField alloc] initWithFrame:NSMakeRect(0.0, 60.0, 300.0, 22.0)];
                      ipTextField.placeholderString = @"0.0.0.0";
                      ipTextField.cell.scrollable = YES;
                      [accessoryView addSubview:ipTextField];

                      // Port text field
                      NSTextField *portTextField =
                          [[NSTextField alloc] initWithFrame:NSMakeRect(0.0, 30.0, 300.0, 22.0)];
                      portTextField.placeholderString = @"8081";
                      portTextField.cell.scrollable = YES;
                      [accessoryView addSubview:portTextField];

                      // Entrypoint text field
                      NSTextField *entrypointTextField =
                          [[NSTextField alloc] initWithFrame:NSMakeRect(0.0, 0.0, 300.0, 22.0)];
                      entrypointTextField.placeholderString = @"index";
                      entrypointTextField.cell.scrollable = YES;
                      [accessoryView addSubview:entrypointTextField];

                      alert.accessoryView = accessoryView;

                      [alert addButtonWithTitle:@"Apply Changes"];
                      [alert addButtonWithTitle:@"Reset to Default"];
                      [alert addButtonWithTitle:@"Cancel"];
                      [alert setAlertStyle:NSAlertStyleWarning];

                      NSModalResponse response = [alert runModal];

                      if (response == NSAlertFirstButtonReturn) {
                        // Apply Changes
                        NSString *ipAddress = ipTextField.stringValue;
                        NSString *port = portTextField.stringValue;
                        NSString *bundleRoot = entrypointTextField.stringValue;

                        if (ipAddress.length == 0 && port.length == 0) {
                          [weakSelf setDefaultJSBundle];
                          return;
                        }

                        NSNumberFormatter *formatter = [NSNumberFormatter new];
                        formatter.numberStyle = NSNumberFormatterDecimalStyle;
                        NSNumber *portNumber = [formatter numberFromString:port];
                        if (portNumber == nil) {
                          portNumber = [NSNumber numberWithInt:RCT_METRO_PORT];
                        }

                        [RCTBundleURLProvider sharedSettings].jsLocation =
                            [NSString stringWithFormat:@"%@:%d", ipAddress, portNumber.intValue];

                        if (bundleRoot.length == 0) {
                          [bundleManager resetBundleURL];
                        } else {
                          bundleManager.bundleURL = [[RCTBundleURLProvider sharedSettings]
                              jsBundleURLForBundleRoot:bundleRoot];
                        }

                        RCTTriggerReloadCommandListeners(@"Dev menu - apply changes");
                      } else if (response == NSAlertSecondButtonReturn) {
                        // Reset to Default
                        [weakSelf setDefaultJSBundle];
                      }
                      // Cancel - do nothing
#endif // macOS]
                    }]];

  [items addObjectsFromArray:_extraMenuItems];
  return items;
}

- (void)show
{
#if !TARGET_OS_OSX // [macOS]
  if ((_actionSheet != nullptr) || RCTRunningInAppExtension() || !_devMenuEnabled) {
    return;
  }
#else // [macOS
  if (_alert) {
    return;
  }
#endif // [macOS]

#if !TARGET_OS_OSX // [macOS]
  // On larger devices we don't have an anchor point for the action sheet
  UIAlertControllerStyle style = [[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPhone
      ? UIAlertControllerStyleActionSheet
      : UIAlertControllerStyleAlert;
#else // [macOS
  NSAlertStyle style = NSAlertStyleInformational;
#endif // macOS]

#if !TARGET_OS_OSX // [macOS]
  _actionSheet = [UIAlertController alertControllerWithTitle:@"React Native Dev Menu" message:nil preferredStyle:style];

  NSAttributedString *title =
      [[NSAttributedString alloc] initWithString:@"React Native Dev Menu"
                                      attributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:17]}];
  [_actionSheet setValue:title forKey:@"_attributedTitle"];

  NSArray<RCTDevMenuItem *> *items = [self _menuItemsToPresent];
  for (RCTDevMenuItem *item in items) {
    UIAlertAction *action = [UIAlertAction actionWithTitle:item.title
                                                     style:UIAlertActionStyleDefault
                                                   handler:[self alertActionHandlerForDevItem:item]];
    [action setEnabled:!item.isDisabled];
    [_actionSheet addAction:action];
  }

  UIAlertAction *cancelAction = [UIAlertAction actionWithTitle:@"Cancel"
                                                         style:UIAlertActionStyleCancel
                                                       handler:[self alertActionHandlerForDevItem:nil]];
  [cancelAction setValue:[UIColor systemRedColor] forKey:@"titleTextColor"];
  [_actionSheet addAction:cancelAction];

  _presentedItems = items;
  [RCTPresentedViewController() presentViewController:_actionSheet animated:YES completion:nil];
#else // [macOS
  _alert = [NSAlert new];
  [_alert setMessageText:@"React Native Dev Menu"];
  [_alert setAlertStyle:NSAlertStyleInformational];

  NSArray<RCTDevMenuItem *> *items = [self _menuItemsToPresent];
  for (RCTDevMenuItem *item in items) {
    [_alert addButtonWithTitle:item.title];
  }

  [_alert addButtonWithTitle:@"Cancel"];

  _presentedItems = items;

  // If Invoked from Metro, both the key window and main window may be nil, so we fallback to the first window in that case
  NSWindow *window = RCTKeyWindow() ?: [NSApp mainWindow] ?: [[NSApp windows] firstObject];


  [_alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
    // Button responses are NSAlertFirstButtonReturn, NSAlertSecondButtonReturn, etc.
    // The last button (Cancel) will have response = NSAlertFirstButtonReturn + menuItems.count
    NSInteger buttonIndex = response - NSAlertFirstButtonReturn;

    RCTDevMenuItem *selectedItem = nil;
    if (buttonIndex >= 0 && buttonIndex < self->_presentedItems.count) {
      // Execute the corresponding menu item
      selectedItem = self->_presentedItems[buttonIndex];
    }
    RCTDevMenuAlertActionHandler handler = [self alertActionHandlerForDevItem:selectedItem];
    handler(response);
  }];
#endif // macOS]

  [_callableJSModules invokeModule:@"RCTNativeAppEventEmitter" method:@"emit" withArgs:@[ @"RCTDevMenuShown" ]];
}

#if !TARGET_OS_OSX // [macOS]
- (RCTDevMenuAlertActionHandler)alertActionHandlerForDevItem:(RCTDevMenuItem *__nullable)item
{
  return ^(__unused UIAlertAction *action) {
    if (item != nullptr) {
      [item callHandler];
    }

    self->_actionSheet = nil;
  };
}
#else // [macOS
- (RCTDevMenuAlertActionHandler)alertActionHandlerForDevItem:(RCTDevMenuItem *__nullable)item
{
  return ^(NSModalResponse response) {
    if (item) {
      [item callHandler];
    }

    self->_alert = nil;
  };
}
#endif // [macOS]

#if TARGET_OS_OSX // [macOS
- (NSMenu *)menu
{
  if ([((RCTDevSettings *)[_moduleRegistry moduleForName:"DevSettings"]) isSecondaryClickToShowDevMenuEnabled]) {
    NSMenu *menu = [NSMenu new];

    [menu addItem:[NSMenuItem sectionHeaderWithTitle:@"React Native Dev Menu"]];

    NSArray<RCTDevMenuItem *> *items = [self _menuItemsToPresent];
    for (RCTDevMenuItem *item in items) {
      NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:[item title]
                                                        action:@selector(menuItemSelected:)
                                                 keyEquivalent:@""];
      [menuItem setTarget:self];
      [menuItem setRepresentedObject:item];
      [menu addItem:menuItem];
    }
    return menu;
  }
  return nil;
}

- (void)menuItemSelected:(id)sender
{
  NSMenuItem *menuItem = (NSMenuItem *)sender;
  RCTDevMenuItem *item = (RCTDevMenuItem *)[menuItem representedObject];
  [item callHandler];
}

- (void)setSecondaryClickToShow:(BOOL)secondaryClickToShow
{
  RCTDevSettings *devSettings = [_moduleRegistry moduleForName:"DevSettings"];
  devSettings.isSecondaryClickToShowDevMenuEnabled = secondaryClickToShow;
}
#endif // macOS]

#pragma mark - deprecated methods and properties

#define WARN_DEPRECATED_DEV_MENU_EXPORT() \
  RCTLogWarn(@"Using deprecated method %s, use RCTDevSettings instead", __func__)

- (void)setShakeToShow:(BOOL)shakeToShow
{
  [[_moduleRegistry moduleForName:"DevSettings"] setIsShakeToShowDevMenuEnabled:shakeToShow];
}

- (BOOL)shakeToShow
{
  return ((RCTDevSettings *)[_moduleRegistry moduleForName:"DevSettings"]).isShakeToShowDevMenuEnabled;
}

- (void)reload
{
  WARN_DEPRECATED_DEV_MENU_EXPORT();
  RCTTriggerReloadCommandListeners(@"Unknown from JS");
}

- (void)setProfilingEnabled:(BOOL)enabled
{
  WARN_DEPRECATED_DEV_MENU_EXPORT();
  ((RCTDevSettings *)[_moduleRegistry moduleForName:"DevSettings"]).isProfilingEnabled = enabled;
}

- (BOOL)profilingEnabled
{
  return ((RCTDevSettings *)[_moduleRegistry moduleForName:"DevSettings"]).isProfilingEnabled;
}

- (void)setHotLoadingEnabled:(BOOL)enabled
{
  WARN_DEPRECATED_DEV_MENU_EXPORT();
  ((RCTDevSettings *)[_moduleRegistry moduleForName:"DevSettings"]).isHotLoadingEnabled = enabled;
}

- (BOOL)hotLoadingEnabled
{
  return ((RCTDevSettings *)[_moduleRegistry moduleForName:"DevSettings"]).isHotLoadingEnabled;
}

- (void)setHotkeysEnabled:(BOOL)enabled
{
  if (enabled) {
    [self registerHotkeys];
  } else {
    [self unregisterHotkeys];
  }
}

- (BOOL)hotkeysEnabled
{
  return [self isHotkeysRegistered];
}

- (void)disableReloadCommand
{
  if ([self isReloadCommandRegistered]) {
    [self unregisterReloadCommand];
  }
}

- (std::shared_ptr<facebook::react::TurboModule>)getTurboModule:
    (const facebook::react::ObjCTurboModule::InitParams &)params
{
  return std::make_shared<facebook::react::NativeDevMenuSpecJSI>(params);
}

@end

#else // Unavailable when not in dev mode

@interface RCTDevMenu () <NativeDevMenuSpec>
@end

@implementation RCTDevMenuConfiguration

+ (instancetype)defaultConfiguration
{
  return nil;
}

@end

@implementation RCTDevMenu

- (void)show
{
}
- (void)reload
{
}
- (void)addItem:(NSString *)title handler:(dispatch_block_t)handler
{
}
- (void)addItem:(RCTDevMenu *)item
{
}

- (void)disableReloadCommand
{
}

- (BOOL)isActionSheetShown
{
  return NO;
}
+ (NSString *)moduleName
{
  return @"DevMenu";
}

- (std::shared_ptr<facebook::react::TurboModule>)getTurboModule:
    (const facebook::react::ObjCTurboModule::InitParams &)params
{
  return std::make_shared<facebook::react::NativeDevMenuSpecJSI>(params);
}

@end

@implementation RCTDevMenuItem

+ (instancetype)buttonItemWithTitle:(NSString *)title handler:(void (^)(void))handler
{
  return nil;
}
+ (instancetype)buttonItemWithTitleBlock:(NSString * (^)(void))titleBlock handler:(void (^)(void))handler
{
  return nil;
}

@end

#endif

@implementation RCTBridgeProxy (RCTDevMenu)

- (RCTDevMenu *)devMenu
{
#if RCT_DEV_MENU
  return [self moduleForClass:[RCTDevMenu class]];
#else
  return nil;
#endif
}

@end

Class RCTDevMenuCls(void)
{
  return RCTDevMenu.class;
}

/**
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @flow strict-local
 * @format
 */

import type {DialogOptions} from '../NativeModules/specs/NativeDialogManagerAndroid';

import Platform from '../Utilities/Platform';
import {alertWithArgs} from './RCTAlertManager';

/**
 * @platform ios
 */
export type AlertType =
  'default' | 'plain-text' | 'secure-text' | 'login-password';

/**
 * @platform ios
 */
export type AlertButtonStyle = 'default' | 'cancel' | 'destructive';

export type AlertButton = {
  text?: string,
  // $FlowFixMe[unclear-type]
  onPress?: ?((value?: string) => any) | ?LegacyFunction,
  isPreferred?: boolean,
  style?: AlertButtonStyle,
  ...
};

// [macOS
export type DefaultInputsArray = Array<{
  default?: string,
  placeholder?: string,
  style?: AlertButtonStyle,
}>;
// macOS]

export type AlertButtons = Array<AlertButton>;

export type AlertOptions = {
  /** @platform android */
  cancelable?: ?boolean,
  userInterfaceStyle?: 'unspecified' | 'light' | 'dark',
  /** @platform android */
  onDismiss?: ?() => void,
  // [macOS
  modal?: ?boolean,
  critical?: ?boolean,
  // macOS]
  ...
};

/**
 * Launches an alert dialog with the specified title and message.
 *
 * Optionally provide a list of buttons. Tapping any button will fire the
 * respective onPress callback and dismiss the alert. By default, the only
 * button will be an 'OK' button.
 *
 * This is an API that works both on iOS and Android and can show static
 * alerts. On iOS, you can show an alert that prompts the user to enter
 * some information.
 *
 * ## iOS
 *
 * On iOS you can specify any number of buttons. Each button can optionally
 * specify a style, which is one of 'default', 'cancel' or 'destructive'.
 *
 * ## Android
 *
 * On Android at most three buttons can be specified. Android has a concept
 * of a neutral, negative and a positive button:
 *
 *   - If you specify one button, it will be the 'positive' one (such as 'OK')
 *   - Two buttons mean 'negative', 'positive' (such as 'Cancel', 'OK')
 *   - Three buttons mean 'neutral', 'negative', 'positive' (such as 'Later', 'Cancel', 'OK')
 *
 * Example:
 *
 * ```tsx
 * // Works on both iOS and Android
 * Alert.alert(
 *   'Alert Title',
 *   'My Alert Msg',
 *   [
 *     {text: 'Ask me later', onPress: () => console.log('Ask me later pressed')},
 *     {text: 'Cancel', onPress: () => console.log('Cancel Pressed'), style: 'cancel'},
 *     {text: 'OK', onPress: () => console.log('OK Pressed')},
 *   ]
 * )
 * ```
 *
 * @see https://reactnative.dev/docs/alert
 */
class Alert {
  /**
   * Display an alert dialog with the specified title, message, and buttons.
   * On Android, at most three buttons can be specified. On iOS, any number of
   * buttons can be used.
   */
  static alert(
    title: ?string,
    message?: ?string,
    buttons?: AlertButtons,
    options?: AlertOptions,
  ): void {
    if (Platform.OS === 'ios') {
      Alert.prompt(
        title,
        message,
        buttons,
        'default',
        undefined,
        undefined,
        options,
      );
      // [macOS
    } else if (Platform.OS === 'macos') {
      Alert.promptMacOS(
        title,
        message,
        buttons,
        'default',
        undefined,
        options?.modal,
        options?.critical,
        options?.userInterfaceStyle,
      );
      // macOS]
    } else if (Platform.OS === 'android') {
      const NativeDialogManagerAndroid =
        require('../NativeModules/specs/NativeDialogManagerAndroid').default;
      if (!NativeDialogManagerAndroid) {
        return;
      }
      const constants = NativeDialogManagerAndroid.getConstants();

      const config: DialogOptions = {
        title: title || '',
        message: message || '',
        cancelable: false,
      };

      if (options != null && options.cancelable === true) {
        config.cancelable = options.cancelable;
      }
      // At most three buttons (neutral, negative, positive). Ignore rest.
      // The text 'OK' should be probably localized. iOS Alert does that in native.
      const defaultPositiveText = 'OK';
      const validButtons: AlertButtons = buttons
        ? buttons.slice(0, 3)
        : [{text: defaultPositiveText}];
      const buttonPositive = validButtons.pop();
      const buttonNegative = validButtons.pop();
      const buttonNeutral = validButtons.pop();

      if (buttonNeutral) {
        config.buttonNeutral = buttonNeutral.text || '';
      }
      if (buttonNegative) {
        config.buttonNegative = buttonNegative.text || '';
      }
      if (buttonPositive) {
        config.buttonPositive =
          buttonPositive.text != null && buttonPositive.text !== ''
            ? buttonPositive.text
            : defaultPositiveText;
      }

      const onAction = (action: string, buttonKey?: number) => {
        if (action === constants.buttonClicked) {
          if (buttonKey === constants.buttonNeutral) {
            buttonNeutral?.onPress?.();
          } else if (buttonKey === constants.buttonNegative) {
            buttonNegative?.onPress?.();
          } else if (buttonKey === constants.buttonPositive) {
            buttonPositive?.onPress?.();
          }
        } else if (action === constants.dismissed) {
          options && options.onDismiss && options.onDismiss();
        }
      };
      const onError = (errorMessage: string) => console.warn(errorMessage);
      NativeDialogManagerAndroid.showAlert(config, onError, onAction);
    }
  }

  /**
   * Create and display a prompt to enter text. Accepts a title, message,
   * callback or buttons, input type, default value, keyboard type, and options.
   *
   * @platform ios
   */
  static prompt(
    title: ?string,
    message?: ?string,
    callbackOrButtons?: ?(((text: string) => void) | AlertButtons),
    type?: ?AlertType = 'plain-text',
    defaultValue?: string,
    keyboardType?: string,
    options?: AlertOptions,
  ): void {
    if (Platform.OS === 'ios') {
      let callbacks: Array<?(value: string) => unknown> = [];
      const buttons = [];
      let cancelButtonKey;
      let destructiveButtonKey;
      let preferredButtonKey;
      if (typeof callbackOrButtons === 'function') {
        callbacks = [callbackOrButtons];
      } else if (Array.isArray(callbackOrButtons)) {
        callbackOrButtons.forEach((btn, index) => {
          callbacks[index] =
            btn.onPress == null ? null : value => btn.onPress?.(value);
          if (btn.style === 'cancel') {
            cancelButtonKey = String(index);
          } else if (btn.style === 'destructive') {
            destructiveButtonKey = String(index);
          }
          if (btn.isPreferred === true) {
            preferredButtonKey = String(index);
          }
          if (
            (btn.text != null && btn.text !== '') ||
            index < callbackOrButtons.length - 1
          ) {
            const btnDef: {[number]: string} = {};
            btnDef[index] = btn.text || '';
            buttons.push(btnDef);
          }
        });
      }

      alertWithArgs(
        {
          title: title || '',
          message: message != null && message !== '' ? message : undefined,
          buttons,
          type: type || undefined,
          defaultValue,
          cancelButtonKey,
          destructiveButtonKey,
          preferredButtonKey,
          keyboardType,
          userInterfaceStyle: options?.userInterfaceStyle || undefined,
        },
        (id, value) => {
          const cb = callbacks[id];
          cb && cb(value);
        },
      );
      // [macOS
    } else if (Platform.OS === 'macos') {
      const defaultInputs: DefaultInputsArray = [{default: defaultValue}];
      Alert.promptMacOS(
        title,
        message,
        callbackOrButtons,
        type,
        defaultInputs,
        undefined,
        undefined,
        options?.userInterfaceStyle,
      );
    }
    // macOS]
  }

  // [macOS
  /**
   * Create and display a prompt to enter some text.
   * @static
   * @method promptMacOS
   * @param title The dialog's title.
   * @param message An optional message that appears above the text
   *    input.
   * @param callbackOrButtons This optional argument should
   *    be either a single-argument function or an array of buttons. If passed
   *    a function, it will be called with the prompt's value when the user
   *    taps 'OK'.
   *
   *    If passed an array of button configurations, each button should include
   *    a `text` key, as well as optional `onPress` key (see
   *    example).
   * @param type This configures the text input. One of 'plain-text',
   *    'secure-text' or 'login-password'.
   * @param defaultInputs This optional argument should be an array of couple
   *    default value - placeholder for the input fields.
   * @param modal The alert can be optionally run as an app-modal dialog, instead
   *    of the default presentation as a sheet.
   * @param critical This optional argument should be used when it's needed to
   *    warn the user about severe consequences of an impending event
   *    (such as deleting a file).
   * @param userInterfaceStyle Draws the alert in the light or dark appearance,
   *    instead of the app's.
   *
   * @example <caption>Example with custom buttons</caption>
   *
   * AlertMacOS.promptMacOS(
   *   'Enter password',
   *   'Enter your password to claim your $1.5B in lottery winnings',
   *   [
   *     {text: 'Cancel', onPress: () => console.log('Cancel Pressed'), style: 'cancel'},
   *     {text: 'OK', onPress: password => console.log('OK Pressed, password: ' + password)},
   *   ],
   *   'secure-text'
   * );
   *
   * @example <caption>Example with the default button and a custom callback</caption>
   *
   * AlertMacOS.prompt(
   *   'Update username',
   *   null,
   *   text => console.log("Your username is "+text),
   *   null,
   *   'default'
   * );
   */
  static promptMacOS(
    title: ?string,
    message?: ?string,
    callbackOrButtons?: ?((text: string) => void) | AlertButtons,
    type?: ?AlertType = 'plain-text',
    defaultInputs?: DefaultInputsArray,
    modal?: ?boolean,
    critical?: ?boolean,
    userInterfaceStyle?: ?('unspecified' | 'light' | 'dark'),
  ): void {
    // $FlowFixMe[unclear-type]
    let callbacks: Array<?any> = [];
    const buttons = [];
    if (typeof callbackOrButtons === 'function') {
      callbacks = [callbackOrButtons];
    } else if (callbackOrButtons instanceof Array) {
      callbackOrButtons.forEach((btn, index) => {
        callbacks[index] = btn.onPress;
        const hasText = btn.text != null && btn.text !== '';
        if (hasText || index < (callbackOrButtons || []).length - 1) {
          const btnDef: {[number]: string} = {};
          btnDef[index] = btn.text || '';
          buttons.push(btnDef);
        }
      });
    }

    alertWithArgs(
      {
        title: title === '' ? undefined : (title ?? undefined),
        message: message === '' ? undefined : (message ?? undefined),
        buttons,
        type: type || undefined,
        defaultInputs,
        modal: modal === true ? true : undefined,
        critical: critical === true ? true : undefined,
        userInterfaceStyle: userInterfaceStyle || undefined,
      },
      (id, value) => {
        const cb = callbacks[id];
        cb && cb(value);
      },
    );
  }
  // macOS]
}

export default Alert;

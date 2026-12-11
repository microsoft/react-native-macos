/**
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 *
 * @flow strict-local
 * @format
 */

// The C++ flags TurboModule is not installed on all Paper bridges. Source
// these three capabilities from the registered focus module in both modes.
export * from './ReactNativeFeatureFlags.js';
export {
  supportsDesktopFocusEvent,
  supportsTextInputRequestFocus,
  supportsViewRequestFocus,
} from './DesktopFocusFeatureFlags';

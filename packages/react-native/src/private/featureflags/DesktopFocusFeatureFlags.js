/**
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 *
 * @flow strict
 * @format
 */

import NativeDesktopFocus from '../specs_DEPRECATED/modules/NativeDesktopFocus';

const capabilities = NativeDesktopFocus?.getConstants();
export const supportsDesktopFocusEvent = (): boolean =>
  capabilities?.supportsDesktopFocusEvent === true;
export const supportsViewRequestFocus = (): boolean =>
  capabilities?.supportsViewRequestFocus === true;
export const supportsTextInputRequestFocus = (): boolean =>
  capabilities?.supportsTextInputRequestFocus === true;

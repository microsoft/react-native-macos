/**
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 *
 * @flow strict
 * @format
 */

// [macOS]

import type {Spec} from '../specs_DEPRECATED/modules/NativeDesktopFocus';

import NativeDesktopFocus from '../specs_DEPRECATED/modules/NativeDesktopFocus';

let capabilities: ?ReturnType<Spec['getConstants']>;
function getCapabilities(): ?ReturnType<Spec['getConstants']> {
  return (capabilities ??= NativeDesktopFocus?.getConstants());
}

export const supportsDesktopFocusEvent = (): boolean =>
  getCapabilities()?.supportsDesktopFocusEvent === true;
export const supportsViewRequestFocus = (): boolean =>
  getCapabilities()?.supportsViewRequestFocus === true;
export const supportsTextInputRequestFocus = (): boolean =>
  getCapabilities()?.supportsTextInputRequestFocus === true;

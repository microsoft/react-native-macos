/**
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 *
 * @flow strict
 * @format
 */

// [macOS]

import * as React from 'react';

export function useDesktopFocusRef<T>(
  ref: ?React.RefSetter<T>,
  _target: 'view' | 'textInput',
): {ref: ?React.RefSetter<T>, desktopFocusMount: ?string} {
  return {ref, desktopFocusMount: undefined};
}

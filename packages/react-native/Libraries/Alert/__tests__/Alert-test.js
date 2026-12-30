/**
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @flow strict-local
 * @format
 */

// [macOS]

'use strict';

const mockAlertWithArgs = jest.fn();
jest.mock('../RCTAlertManager', () => ({
  alertWithArgs: (...args: Array<unknown>) => mockAlertWithArgs(...args),
}));

const Platform = require('../../Utilities/Platform').default;
const Alert = require('../Alert').default;

describe('Alert on macOS', () => {
  let platformOSDescriptor;

  beforeEach(() => {
    platformOSDescriptor = Object.getOwnPropertyDescriptor(Platform, 'OS');
    // $FlowFixMe[incompatible-type] Exercise the macOS-only branch.
    Object.defineProperty(Platform, 'OS', {
      ...platformOSDescriptor,
      // $FlowFixMe[incompatible-type] Platform is a platform-specific union.
      value: 'macos',
    });
    mockAlertWithArgs.mockClear();
  });

  afterEach(() => {
    if (platformOSDescriptor != null) {
      // $FlowFixMe[incompatible-type] Restore the test platform.
      Object.defineProperty(Platform, 'OS', platformOSDescriptor);
    }
  });

  it('passes userInterfaceStyle to the native alert', () => {
    Alert.alert('Title', 'Message', undefined, {userInterfaceStyle: 'dark'});

    expect(mockAlertWithArgs).toHaveBeenCalledTimes(1);
    expect(mockAlertWithArgs.mock.calls[0][0]).toEqual(
      expect.objectContaining({
        title: 'Title',
        message: 'Message',
        userInterfaceStyle: 'dark',
      }),
    );
  });

  it('passes userInterfaceStyle to the native prompt', () => {
    Alert.prompt('Title', 'Message', undefined, 'plain-text', '', undefined, {
      userInterfaceStyle: 'light',
    });

    expect(mockAlertWithArgs).toHaveBeenCalledTimes(1);
    expect(mockAlertWithArgs.mock.calls[0][0]).toEqual(
      expect.objectContaining({
        title: 'Title',
        type: 'plain-text',
        userInterfaceStyle: 'light',
      }),
    );
  });

  it('leaves userInterfaceStyle out when it is not given', () => {
    Alert.alert('Title', 'Message');

    expect(
      mockAlertWithArgs.mock.calls[0][0].userInterfaceStyle,
    ).toBeUndefined();
  });
});

/**
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 *
 * @flow strict-local
 * @format
 */

// [macOS]

jest.mock('../DesktopFocus', () => jest.requireActual('../DesktopFocus.macos'));
jest.mock('../../../ReactNative/RendererProxy', () => ({
  ...jest.requireActual('../../../ReactNative/RendererProxy'),
  findNodeHandle: () => 23,
}));
jest.mock(
  '../../../../src/private/specs_DEPRECATED/modules/NativeDesktopFocus',
  () => ({
    getConstants: () => ({
      supportsDesktopFocusEvent: true,
      supportsViewRequestFocus: true,
      supportsTextInputRequestFocus: true,
    }),
    monotonicTime: () => 400,
    request: jest.fn(),
    cancel: jest.fn(),
  }),
);

jest.unmock('../View');
jest.unmock('../../TextInput/TextInput');

const {create, unmount} = require('../../../../jest/renderer');
const flags = require('../../../../src/private/featureflags/DesktopFocusFeatureFlags');
const native = require('../../../../src/private/specs_DEPRECATED/modules/NativeDesktopFocus');
const TextInput = require('../../TextInput/TextInput').default;
const {requestDesktopFocus} = require('../DesktopFocus.macos');
const View = require('../View').default;
const React = require('react');

describe('confirmed macOS focus', () => {
  beforeEach(() => {
    native.request.mockReset();
    native.cancel.mockClear();
  });

  it('installs the method on both public refs and fences saved refs on unmount', async () => {
    expect(flags.supportsDesktopFocusEvent()).toBe(true);
    expect(flags.supportsViewRequestFocus()).toBe(true);
    expect(flags.supportsTextInputRequestFocus()).toBe(true);
    const view = React.createRef();
    const input = React.createRef();
    const tree = await create(
      <View ref={view}>
        <TextInput ref={input} />
      </View>,
    );
    const viewRequest = view.current.requestFocus;
    const inputRequest = input.current.requestFocus;
    expect(typeof input.current.focus).toBe('function');
    await unmount(tree);
    for (const request of [viewRequest, inputRequest]) {
      await expect(request().result).resolves.toEqual({
        status: 'failed',
        effect: 'none',
        reason: 'not-mounted',
      });
    }
    expect(native.request).not.toHaveBeenCalled();
  });

  it('distinguishes a live ref awaiting native mount from a detached ref', async () => {
    let ref = null;
    let mountResult;
    let completeRequest;
    native.request
      .mockResolvedValueOnce({
        status: 'failed',
        effect: 'none',
        reason: 'not-ready',
      })
      .mockResolvedValueOnce({
        status: 'failed',
        effect: 'none',
        reason: 'not-mounted',
      })
      .mockImplementationOnce(
        () =>
          new Promise(resolve => {
            completeRequest = resolve;
          }),
      );
    const tree = await create(
      <View
        ref={instance => {
          if (instance != null) {
            ref = instance;
            mountResult = instance.requestFocus().result;
          }
        }}
      />,
    );
    await expect(mountResult).resolves.toMatchObject({
      status: 'failed',
      reason: 'not-ready',
    });
    await expect(ref.requestFocus().result).resolves.toMatchObject({
      status: 'failed',
      reason: 'not-mounted',
    });

    const {result} = ref.requestFocus();
    await unmount(tree);
    completeRequest({status: 'failed', effect: 'none', reason: 'not-ready'});
    await expect(result).resolves.toMatchObject({
      status: 'failed',
      reason: 'not-mounted',
    });
  });

  it('keeps the native receipt when cancellation loses the race', async () => {
    const receipt = {
      status: 'focused',
      effect: 'focused',
      state: {focused: true, visibility: 'visible', windowActive: false},
    };
    native.request.mockResolvedValue(receipt);
    const {id, result, cancel} = requestDesktopFocus(23, 'mount', {
      focusVisible: false,
      preventScroll: true,
      timeoutMs: 50,
    });
    expect(native.request).toHaveBeenCalledWith(23, 'mount', id, 450, true);
    cancel();
    cancel();
    expect(native.cancel.mock.calls).toEqual([[id]]);
    await expect(result).resolves.toEqual(receipt);
    cancel();
    expect(native.cancel).toHaveBeenCalledTimes(1);
  });

  it('does not trust a malformed success or turn transport loss into refusal', async () => {
    native.request
      .mockResolvedValueOnce({
        status: 'focused',
        effect: 'none',
        state: {focused: false},
      })
      .mockRejectedValueOnce(new Error('bridge closed'));
    await expect(requestDesktopFocus(1, 'a').result).resolves.toEqual({
      status: 'indeterminate',
      reason: 'invalid-result',
    });
    await expect(requestDesktopFocus(1, 'a').result).resolves.toEqual({
      status: 'indeterminate',
      reason: 'transport-lost',
    });
  });

  it('bounds a lost acknowledgment without claiming native timed out', async () => {
    native.request.mockReturnValue(new Promise(() => {}));
    const {result} = requestDesktopFocus(1, 'a', {timeoutMs: 10});
    jest.advanceTimersByTime(1010);
    await expect(result).resolves.toEqual({
      status: 'indeterminate',
      reason: 'acknowledgment-timeout',
    });
  });

  it('throws on invalid options before dispatch and resolves detached refs locally', async () => {
    for (const timeoutMs of [0, -1, 0.1, NaN, Infinity]) {
      expect(() => requestDesktopFocus(1, 'a', {timeoutMs})).toThrow(
        RangeError,
      );
    }
    // $FlowExpectedError[incompatible-call]
    expect(() => requestDesktopFocus(1, 'a', {preventScroll: 1})).toThrow(
      TypeError,
    );
    // $FlowExpectedError[incompatible-call]
    expect(() => requestDesktopFocus(1, 'a', {focusVisible: 1})).toThrow(
      TypeError,
    );
    await expect(requestDesktopFocus(null, 'a').result).resolves.toEqual({
      status: 'failed',
      effect: 'none',
      reason: 'not-mounted',
    });
    expect(native.request).not.toHaveBeenCalled();
  });
});

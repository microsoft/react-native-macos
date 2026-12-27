/**
 * Copyright (c) Microsoft Corporation.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @flow strict-local
 * @format
 */

// [macOS]

const TextInput = require('../TextInput').default;
const {create} = require('@react-native/jest-preset/jest/renderer');
const React = require('react');
const {createRef} = require('react');

jest.unmock('../TextInput');

describe('TextInput', () => {
  it('has the instance functions setSelection and setGhostText', async () => {
    const inputRef = createRef<React.ElementRef<typeof TextInput>>();
    await create(<TextInput ref={inputRef} />);

    // $FlowFixMe[method-unbinding]
    expect(inputRef.current?.setSelection).toBeInstanceOf(Function);
    // $FlowFixMe[method-unbinding]
    expect(inputRef.current?.setGhostText).toBeInstanceOf(Function);
  });

  it.each([
    [false, 'RCTSinglelineTextInputView'],
    [true, 'RCTMultilineTextInputView'],
  ])(
    'renders the native text input when multiline is %s',
    async (multiline, nativeComponent) => {
      jest.resetModules();
      const Platform = require('../../../Utilities/Platform').default;
      // $FlowFixMe[incompatible-type] Exercise the macOS-only render branch.
      Object.defineProperty(Platform, 'OS', {
        configurable: true,
        // $FlowFixMe[incompatible-type] Platform is a platform-specific union.
        value: 'macos',
      });
      jest.unmock('../TextInput');
      const MacOSTextInput = require('../TextInput').default;

      const component = await create(<MacOSTextInput multiline={multiline} />);

      expect(component.root.findAllByType(nativeComponent)).toHaveLength(1);
    },
  );
});

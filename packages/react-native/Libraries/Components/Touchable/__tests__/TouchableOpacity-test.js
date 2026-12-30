/**
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @flow strict-local
 * @format
 */

'use strict';

const Text = require('../../../Text/Text').default;
const TouchableOpacity = require('../TouchableOpacity').default;
const {create} = require('@react-native/jest-preset/jest/renderer');
const React = require('react');

// [macOS] Upstream moved its tests for this component to Fantom.
describe('TouchableOpacity', () => {
  it('passes onAuxClick to its view', async () => {
    const onAuxClick = jest.fn();
    const instance = await create(
      <TouchableOpacity onAuxClick={onAuxClick}>
        <Text>Touchable</Text>
      </TouchableOpacity>,
    );

    expect(instance.toJSON()?.props.onAuxClick).toBe(onAuxClick);
  });
});

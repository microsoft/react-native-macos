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

import Text from '../../../Text/Text';
import TouchableHighlight from '../TouchableHighlight';
import * as React from 'react';

const render = require('@react-native/jest-preset/jest/renderer');

// [macOS] Upstream moved its tests for this component to Fantom.
describe('TouchableHighlight', () => {
  it('passes onAuxClick to its view', async () => {
    const onAuxClick = jest.fn();
    const instance = await render.create(
      <TouchableHighlight onAuxClick={onAuxClick}>
        <Text>Touchable</Text>
      </TouchableHighlight>,
    );

    expect(instance.toJSON()?.props.onAuxClick).toBe(onAuxClick);
  });
});

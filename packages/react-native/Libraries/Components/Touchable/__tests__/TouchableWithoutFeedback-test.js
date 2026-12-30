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

import View from '../../View/View';
import TouchableWithoutFeedback from '../TouchableWithoutFeedback';
import {create} from '@react-native/jest-preset/jest/renderer';
import * as React from 'react';

// [macOS] Upstream moved its tests for this component to Fantom.
describe('TouchableWithoutFeedback', () => {
  it('passes onAuxClick to its child', async () => {
    const onAuxClick = jest.fn();
    const instance = await create(
      <TouchableWithoutFeedback onAuxClick={onAuxClick}>
        <View />
      </TouchableWithoutFeedback>,
    );

    expect(instance.toJSON()?.props.onAuxClick).toBe(onAuxClick);
  });
});

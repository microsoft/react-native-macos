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

const {create} = require('@react-native/jest-preset/jest/renderer');
const React = require('react');

describe('ScrollView on macOS', () => {
  beforeEach(() => {
    jest.resetModules();
    jest.unmock('../ScrollView');
    const Platform = require('../../../Utilities/Platform').default;
    // $FlowFixMe[incompatible-type] Exercise the macOS-only render branch.
    Object.defineProperty(Platform, 'OS', {
      configurable: true,
      // $FlowFixMe[incompatible-type] Platform is a platform-specific union.
      value: 'macos',
    });
  });

  it.each([
    [true, false],
    [false, true],
  ])(
    'when inverted is %s, sets collapsableChildren to %s',
    async (inverted, collapsableChildren) => {
      const View = require('../../View/View').default;
      const ScrollView = require('../ScrollView').default;

      const component = await create(
        <ScrollView inverted={inverted}>
          <View />
        </ScrollView>,
      );

      const contentContainers = component.root.findAll(
        node =>
          typeof node.type === 'string' &&
          node.props.collapsableChildren != null,
      );
      expect(contentContainers).toHaveLength(1);
      expect(contentContainers[0].props.collapsableChildren).toBe(
        collapsableChildren,
      );
    },
  );
});

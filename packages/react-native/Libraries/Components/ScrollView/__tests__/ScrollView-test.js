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
const Platform = require('../../../Utilities/Platform').default; // [macOS]
const ReactNativeTestTools = require('../../../Utilities/ReactNativeTestTools');
const View = require('../../View/View').default;
const ScrollView = require('../ScrollView').default;
const {
  create,
  unmount,
  update,
} = require('@react-native/jest-preset/jest/renderer');
const React = require('react');
const {createRef} = require('react');

describe('ScrollView', () => {
  beforeEach(() => {
    jest.resetModules();
  });

  it('renders its children', async () => {
    await ReactNativeTestTools.expectRendersMatchingSnapshot(
      'ScrollView',
      () => (
        <ScrollView>
          <View>
            <Text>Hello World!</Text>
          </View>
        </ScrollView>
      ),
      () => {
        jest.dontMock('../ScrollView');
      },
    );
  });

  // [macOS
  it('preserves children for native inversion on macOS', async () => {
    const platformOSDescriptor = Object.getOwnPropertyDescriptor(
      Platform,
      'OS',
    );
    if (platformOSDescriptor == null) {
      throw new Error('Platform.OS descriptor was not found');
    }
    // $FlowFixMe[incompatible-type] Exercise the macOS-only render branch.
    Object.defineProperty(Platform, 'OS', {
      ...platformOSDescriptor,
      // $FlowFixMe[incompatible-type] Platform is a platform-specific union.
      value: 'macos',
    });
    try {
      const invertedComponent = await create(
        <ScrollView inverted={true}>
          <View />
        </ScrollView>,
      );
      const regularComponent = await create(
        <ScrollView inverted={false}>
          <View />
        </ScrollView>,
      );

      expect(
        invertedComponent.root.findByType('RCTScrollContentView').props
          .collapsableChildren,
      ).toBe(false);
      expect(
        regularComponent.root.findByType('RCTScrollContentView').props
          .collapsableChildren,
      ).toBe(true);
    } finally {
      // $FlowFixMe[incompatible-type] Restore the test platform.
      Object.defineProperty(Platform, 'OS', platformOSDescriptor);
    }
  });
  // macOS]

  it('mocks native methods and instance methods', async () => {
    jest.mock('../ScrollView');

    const ref = createRef<?React.ElementRef<typeof ScrollView>>();
    await create(<ScrollView ref={ref} />);

    // $FlowFixMe[method-unbinding]
    expect(ref.current?.measure).toBeInstanceOf(jest.fn().constructor);
    expect(ref.current?.scrollTo).toBeInstanceOf(jest.fn().constructor);
  });

  describe('ref', () => {
    it('receives an instance or null', async () => {
      jest.dontMock('../ScrollView');

      const scrollViewRef = jest.fn();
      const testRendererInstance = await create(
        <ScrollView ref={scrollViewRef} />,
      );

      expect(scrollViewRef).toHaveBeenLastCalledWith(
        expect.objectContaining({_nativeTag: expect.any(Number)}),
      );

      await unmount(testRendererInstance);

      expect(scrollViewRef).toHaveBeenLastCalledWith(null);
    });

    it('transitions between refs', async () => {
      jest.dontMock('../ScrollView');

      const scrollViewRefA = jest.fn();
      const testRendererInstance = await create(
        <ScrollView ref={scrollViewRefA} />,
      );

      expect(scrollViewRefA).toHaveBeenLastCalledWith(
        expect.objectContaining({_nativeTag: expect.any(Number)}),
      );

      const scrollViewRefB = jest.fn();
      await update(testRendererInstance, <ScrollView ref={scrollViewRefB} />);

      expect(scrollViewRefA).toHaveBeenLastCalledWith(null);
      expect(scrollViewRefB).toHaveBeenLastCalledWith(
        expect.objectContaining({_nativeTag: expect.any(Number)}),
      );
    });
  });

  describe('innerViewRef', () => {
    it('receives an instance or null', async () => {
      jest.dontMock('../ScrollView');

      const innerViewRef = jest.fn();
      const testRendererInstance = await create(
        <ScrollView innerViewRef={innerViewRef} />,
      );

      expect(innerViewRef).toHaveBeenLastCalledWith(
        expect.objectContaining({_nativeTag: expect.any(Number)}),
      );

      await unmount(testRendererInstance);

      expect(innerViewRef).toHaveBeenLastCalledWith(null);
    });

    it('transitions between refs', async () => {
      jest.dontMock('../ScrollView');

      const innerViewRefA = jest.fn();
      const testRendererInstance = await create(
        <ScrollView innerViewRef={innerViewRefA} />,
      );

      expect(innerViewRefA).toHaveBeenLastCalledWith(
        expect.objectContaining({_nativeTag: expect.any(Number)}),
      );

      const innerViewRefB = jest.fn();

      await update(
        testRendererInstance,
        <ScrollView innerViewRef={innerViewRefB} />,
      );

      expect(innerViewRefA).toHaveBeenLastCalledWith(null);
      expect(innerViewRefB).toHaveBeenLastCalledWith(
        expect.objectContaining({_nativeTag: expect.any(Number)}),
      );
    });
  });

  describe('getInnerViewRef', () => {
    it('returns an instance', async () => {
      jest.dontMock('../ScrollView');

      const ref = createRef<?React.ElementRef<typeof ScrollView>>();
      await create(<ScrollView ref={ref} />);
      const innerViewRef = ref.current?.getInnerViewRef();

      // This is checking if the ref acts like a host component. If we had an
      // `isHostComponent(ref)` method, that would be preferred.
      // $FlowFixMe[method-unbinding]
      expect(innerViewRef?.measure).toBeInstanceOf(jest.fn().constructor);
      // $FlowFixMe[method-unbinding]
      expect(innerViewRef?.measureLayout).toBeInstanceOf(jest.fn().constructor);
      // $FlowFixMe[method-unbinding]
      expect(innerViewRef?.measureInWindow).toBeInstanceOf(
        jest.fn().constructor,
      );
    });
  });
});

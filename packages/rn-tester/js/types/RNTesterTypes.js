/**
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @flow strict-local
 * @format
 */

// [macOS] useful since RNTesterModuleExample.platform can either be
// one of these strings or an array of said strings
type RNTesterPlatform = 'ios' | 'android' | 'macos';

export type RNTesterModuleExample = Readonly<{
  name?: string,
  title: string,
  platform?: RNTesterPlatform | Array<RNTesterPlatform>, // [macOS]
  description?: string,
  expect?: string,
  hidden?: boolean,
  scrollable?: boolean,
  render: component(),
}>;

export type RNTesterModule = Readonly<{
  title: string,
  testTitle?: ?string,
  description: string,
  displayName?: ?string,
  documentationURL?: ?string,
  category?: ?string,
  framework?: string,
  examples: ReadonlyArray<RNTesterModuleExample>,
  category?: string,
  documentationURL?: string,
  showIndividualExamples?: boolean,
}>;

export type RNTesterModuleInfo = Readonly<{
  key: string,
  module: RNTesterModule,
  category?: string,
  documentationURL?: string,
  exampleType?: 'components' | 'apis',
}>;

export type SectionData<T> = {
  key: string,
  title: string,
  data: Array<T>,
};

export type ExamplesList = Readonly<{
  components: ReadonlyArray<SectionData<RNTesterModuleInfo>>,
  apis: ReadonlyArray<SectionData<RNTesterModuleInfo>>,
}>;

export type ScreenTypes = 'components' | 'apis' | 'playgrounds' | null;

export type ComponentList = null | {components: string[], apis: string[]};

export type RNTesterNavigationState = {
  activeModuleKey: null | string,
  activeModuleTitle: null | string,
  activeModuleExampleKey: null | string,
  screen: ScreenTypes,
  recentlyUsed: ComponentList,
  hadDeepLink: boolean,
};

export type RNTesterJsStallsState = {
  stallIntervalId: ?ReturnType<typeof setInterval>,
  busyTime: null | number,
  filteredStall: number,
  tracking: boolean,
};

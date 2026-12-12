/**
 * Copyright (c) Facebook, Inc. and its affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @format
 * @flow
 */

// [macOS]

const DesktopFocus =
  require('../examples/DesktopFocus/DesktopFocusExample').default;
/* $FlowFixMe allow macOS to share iOS file */
const RNTesterList = require('./RNTesterList.ios.js');

module.exports = {
  ...RNTesterList,
  Components: [
    ...RNTesterList.Components,
    {key: 'DesktopFocus', category: 'macOS', module: DesktopFocus},
  ],
  Modules: {...RNTesterList.Modules, DesktopFocus},
};

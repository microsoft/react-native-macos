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

/*::
import type {Command} from '@react-native-community/cli-types';
 */

// [macOS] `@react-native-community/cli` registers iOS and Android, and
// `@react-native/community-cli-plugin` registers its own commands. This file
// only adds the macOS and visionOS platforms and their commands. It requires
// `@react-native-community/cli` 21 or newer.

const verbose = Boolean(process.env.DEBUG?.includes('react-native'));

let apple;
try {
  // `cli-platform-apple` is a transitive dependency of the CLI. Resolve each
  // step from its parent, because an isolated `node_modules` does not hoist it.
  const applePath = [
    '@react-native-community/cli',
    '@react-native-community/cli-platform-ios',
    '@react-native-community/cli-platform-apple',
  ].reduce(
    (from, spec) => require.resolve(spec, {paths: [from]}),
    process.cwd(),
  );
  // $FlowFixMe[unsupported-syntax]
  apple = require(applePath);
} catch {
  if (verbose) {
    console.warn(
      '@react-native-community/cli-platform-apple not found, the react-native.config.js may be unusable.',
    );
  }
}

let macosCommands;
// Loading `runMacOS` requires `@react-native-community/cli`which is an
// optional peer dependency and is not installed when using Expo CLI.
try {
  // $FlowFixMe[untyped-import]
  macosCommands = require('./local-cli/runMacOS/runMacOS');
} catch (e) {
  if (verbose) {
    console.warn(
      `Failed to load runMacOS commands, the react-native.config.js may be unusable: ${e instanceof Error ? e.message : String(e)}`,
    );
  }
}
const {
  codegenCommand,
  spmCommand,
} = require('@react-native/community-cli-plugin');

// The upstream commands resolve their scripts from `react-native`. Run the
// copies in this package, which support macOS.
const macosCodegenCommand /*: Command */ = {
  ...codegenCommand,
  func: (_argv, _config, args) =>
    require('./scripts/codegen/generate-artifacts-executor').execute(
      args.path,
      args.platform,
      args.outputPath,
      args.source,
    ),
};

const macosSpmCommand /*: Command */ = {
  ...spmCommand,
  options: [
    ...(spmCommand.options ?? []),
    {
      name: '--configCommand <json>',
      description:
        '[advanced] JSON argv array for the autolinking config command; persisted for later syncs.',
    },
  ],
  func: async (argv, _config, args) => {
    const passthrough /*: Array<string> */ = [];
    if (argv[0] != null) {
      passthrough.push(argv[0]);
    }
    const stringOpts /*: Array<[string, string]> */ = [
      ['version', '--version'],
      ['productName', '--product-name'],
      ['xcodeproj', '--xcodeproj'],
      ['artifacts', '--artifacts'],
      ['download', '--download'],
      ['configCommand', '--config-command'],
    ];
    for (const [key, flag] of stringOpts) {
      if (args[key] != null) {
        passthrough.push(flag, String(args[key]));
      }
    }
    const boolOpts /*: Array<[string, string]> */ = [
      ['skipCodegen', '--skip-codegen'],
      ['deintegrate', '--deintegrate'],
      ['yes', '--yes'],
    ];
    for (const [key, flag] of boolOpts) {
      if (args[key]) {
        passthrough.push(flag);
      }
    }
    await require('./scripts/setup-apple-spm').main(passthrough);
  },
};

const config = {
  commands: [macosSpmCommand, macosCodegenCommand] /*:: as Array<Command> */,
  platforms: {} /*:: as {[key: string]: Readonly<{
      projectConfig: unknown,
      dependencyConfig: unknown,
      linkConfig?: unknown,
      npmPackageName?: unknown,
    }>} */,
};

if (macosCommands != null) {
  config.commands.push(...macosCommands);
}
if (apple) {
  const {
    REACT_NATIVE: npmPackageName,
  } = require('./scripts/codegen/generate-artifacts-executor/constants.js');
  const macos = {platformName: 'macos'};
  const visionos = {platformName: 'visionos'};
  config.platforms.macos = {
    npmPackageName,
    linkConfig: () => {
      return {
        isInstalled: (
          _projectConfig /*: unknown */,
          _package /*: unknown */,
          _dependencyConfig /*: unknown */,
        ) => false,
        register: (
          _package /*: unknown */,
          _dependencyConfig /*: unknown */,
          _obj /*: unknown */,
          _projectConfig /*: unknown */,
        ) => {},
        unregister: (
          _package /*: unknown */,
          _dependencyConfig /*: unknown */,
          _projectConfig /*: unknown */,
          _dependencyConfigs /*: unknown */,
        ) => {},
        copyAssets: (
          _assets /*: unknown */,
          _projectConfig /*: unknown */,
        ) => {},
        unlinkAssets: (
          _assets /*: unknown */,
          _projectConfig /*: unknown */,
        ) => {},
      };
    },
    projectConfig: apple.getProjectConfig(macos),
    dependencyConfig: apple.getDependencyConfig(macos),
  };
  config.platforms.visionos = {
    npmPackageName,
    projectConfig: apple.getProjectConfig(visionos),
    dependencyConfig: apple.getDependencyConfig(visionos),
  };
}

module.exports = config;

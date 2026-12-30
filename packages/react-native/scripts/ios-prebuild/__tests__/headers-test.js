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

const {getHeaderFilesFromPodspecs} = require('../headers');
const fs = require('node:fs'); // [macOS]
const os = require('node:os'); // [macOS]
const path = require('node:path');

const reactNativeRoot = path.resolve(__dirname, '../../..');
const rendererSourceDir = path.join(
  reactNativeRoot,
  'ReactCommon/react/renderer',
);

const headers = Object.values(
  getHeaderFilesFromPodspecs(reactNativeRoot),
).flatMap(headerMaps => headerMaps.flatMap(headerMap => headerMap.headers));
const targets = new Set(headers.map(header => header.target));

function targetsOf(rendererRelativeSource /*: string */) /*: Array<string> */ {
  const source = path.join(rendererSourceDir, rendererRelativeSource);
  return headers
    .filter(header => header.source === source)
    .map(header => header.target);
}

describe('prebuilt header layout', () => {
  test.each([
    'animated/nodes/AnimatedNode.h',
    'animated/internal/primitives.h',
    'animated/drivers/AnimationDriver.h',
    'animated/event_drivers/EventAnimationDriver.h',
    'mounting/stubs/stubs.h',
    'mounting/internal/CullingContext.h',
  ])('%s keeps its subfolder', nestedHeader => {
    const nestedTarget = `react/renderer/${nestedHeader}`;
    const flattenedTarget = path.join(
      path.dirname(path.dirname(nestedTarget)),
      path.basename(nestedTarget),
    );

    expect(targetsOf(nestedHeader)).toEqual([nestedTarget]);
    expect(targets.has(flattenedTarget)).toBe(false);
  });

  test.each(['animated/AnimatedModule.h', 'mounting/MountingCoordinator.h'])(
    'top-level %s stays in place',
    header => {
      expect(targetsOf(header)).toEqual([`react/renderer/${header}`]);
    },
  );

  // Private headers (PrivateGuard.h): keep them out of the prebuilt package.
  test.each(['intersection', 'mutation', 'resize'])(
    '%s observer headers are not shipped',
    observer => {
      const shippedObserverHeaders = [...targets].filter(
        target =>
          target.startsWith(`react/renderer/observers/${observer}/`) ||
          target.startsWith(`react/nativemodule/${observer}observer/`),
      );

      expect(shippedObserverHeaders).toEqual([]);
    },
  );

  test('no Android text input header is shipped', () => {
    const androidTextInputDir = path.join(
      rendererSourceDir,
      'components/textinput/platform/android',
    );

    expect(
      headers
        .map(header => header.source)
        .filter(source => source.startsWith(androidTextInputDir + path.sep)),
    ).toEqual([]);
  });

  // [macOS
  // The stable root header dispatches to one of these platform paths.
  test.each(['cxx', 'macos'])(
    'view %s platform headers keep their platform path',
    platform => {
      const header = `components/view/platform/${platform}/react/renderer/components/view/HostPlatformViewProps.h`;
      expect(targetsOf(header)).toEqual([`react/renderer/${header}`]);
    },
  );
  // macOS]
});

// [macOS
describe('getHeaderFilesFromPodspecs', () => {
  let directory;

  beforeEach(() => {
    directory = fs.mkdtempSync(path.join(os.tmpdir(), 'headers-test-'));
    fs.writeFileSync(path.join(directory, 'Public.h'), '');
    fs.writeFileSync(path.join(directory, 'Private.h'), '');
  });

  afterEach(() => {
    fs.rmSync(directory, {recursive: true, force: true});
  });

  it('extracts the prebuild header argument from podspec_sources', () => {
    const podspec = path.join(directory, 'Example.podspec');
    fs.writeFileSync(
      podspec,
      `source_files = podspec_sources(
        ["**/*.{h,m}", "Sources/**/*.{h,cpp}"],
        ["Public.h", "Private.h"]
      )`,
    );

    expect(getHeaderFilesFromPodspecs(directory)[podspec]).toEqual([
      {
        headerDir: '',
        specName: 'Example',
        headers: [
          {
            source: path.join(directory, 'Public.h'),
            target: 'Public.h',
          },
          {
            source: path.join(directory, 'Private.h'),
            target: 'Private.h',
          },
        ],
      },
    ]);
  });

  it('does not backtrack on malformed calls', () => {
    const podspec = path.join(directory, 'Malformed.podspec');
    fs.writeFileSync(
      podspec,
      `podspec_sources(${'['.repeat(10_000)}"source", "Public.h")`,
    );

    expect(getHeaderFilesFromPodspecs(directory)[podspec]).toBeUndefined();
  });
});
// macOS]

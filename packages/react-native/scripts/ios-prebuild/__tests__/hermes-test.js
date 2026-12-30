/**
 * Copyright (c) Microsoft Corporation.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @noflow
 * @format
 */

// [macOS]

'use strict';

jest.mock('child_process', () => ({execFileSync: jest.fn()}));
jest.mock('../microsoft-hermes', () => ({
  hermesCommitAtMergeBase: jest.fn(),
}));

const {prepareHermesArtifactsAsync} = require('../hermes');
const {hermesCommitAtMergeBase} = require('../microsoft-hermes');
const {execFileSync} = require('child_process');
const fs = require('fs');
const ini = require('ini');
const os = require('os');
const path = require('path');
const {Readable} = require('stream');

const propertiesPath = path.resolve(
  __dirname,
  '../../../sdks/hermes-engine/version.properties',
);
const readFileSync = fs.readFileSync.bind(fs);
const checkedInProperties = readFileSync(propertiesPath, 'utf8');
const metadata = ini.parse(checkedInProperties);
const originalFetch = global.fetch;
const envKeys = [
  'RCT_HERMES_V1_ENABLED',
  'HERMES_ENGINE_TARBALL_PATH',
  'HERMES_VERSION',
  'ENTERPRISE_REPOSITORY',
];
let tmp;
let artifacts;
let versionFile;
let framework;
let savedEnv;
let properties;
let libraries;
let standaloneMacOS;
let includeInfo;

beforeEach(() => {
  jest.useRealTimers();
  jest.clearAllMocks();
  savedEnv = Object.fromEntries(envKeys.map(key => [key, process.env[key]]));
  envKeys.forEach(key => delete process.env[key]);
  tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'hermes-test-'));
  artifacts = path.join(tmp, '.build/artifacts/hermes');
  versionFile = path.join(artifacts, 'version.txt');
  framework = path.join(
    artifacts,
    'destroot/Library/Frameworks/universal/hermesvm.xcframework',
  );
  properties = 'HERMES_VERSION_NAME=123.4.56\nHERMES_V1_VERSION_NAME=234.5.67';
  libraries = [
    {
      LibraryIdentifier: 'macos-arm64_x86_64',
      LibraryPath: 'hermesvm.framework',
      SupportedPlatform: 'macos',
    },
  ];
  standaloneMacOS = false;
  includeInfo = true;
  jest.spyOn(process, 'cwd').mockReturnValue(tmp);
  jest.spyOn(os, 'tmpdir').mockReturnValue(tmp);
  jest.spyOn(console, 'log').mockImplementation(() => {});
  jest.spyOn(fs, 'readFileSync').mockImplementation((file, ...args) => {
    if (file === propertiesPath) {
      if (properties instanceof Error) {
        throw properties;
      }
      return properties;
    }
    return readFileSync(file, ...args);
  });
  global.fetch = jest.fn(async (url, options) => {
    if (options?.method === 'HEAD') {
      return {status: 200};
    }
    return {ok: true, body: Readable.from(['mock Hermes archive'])};
  });
  hermesCommitAtMergeBase.mockReturnValue({
    commit: '0123456789abcdef0123456789abcdef01234567',
    timestamp: '2026-01-05',
  });
  execFileSync.mockImplementation((command, args) => {
    if (command === 'tar' && args[0] === '-czf') {
      fs.writeFileSync(args[1], 'mock source archive');
    }
    if (command === 'tar' && args[0] === '-xzf') {
      fs.mkdirSync(framework, {recursive: true});
      if (includeInfo) {
        fs.writeFileSync(
          path.join(framework, 'Info.plist'),
          JSON.stringify({AvailableLibraries: libraries}),
        );
      }
      if (standaloneMacOS) {
        const macOSFramework = path.resolve(
          framework,
          '../../macosx/hermesvm.framework',
        );
        fs.mkdirSync(macOSFramework, {recursive: true});
        fs.writeFileSync(path.join(macOSFramework, 'hermesvm'), 'mock binary');
      }
    }
    if (command === 'plutil') {
      return readFileSync(args[4], 'utf8');
    }
    if (command === 'xcodebuild') {
      const output = args[args.indexOf('-output') + 1];
      fs.mkdirSync(output, {recursive: true});
      fs.writeFileSync(
        path.join(output, 'Info.plist'),
        JSON.stringify({
          AvailableLibraries: [...libraries, {SupportedPlatform: 'macos'}],
        }),
      );
    }
  });
});

afterEach(() => {
  jest.restoreAllMocks();
  global.fetch = originalFetch;
  envKeys.forEach(key => {
    if (savedEnv[key] == null) {
      delete process.env[key];
    } else {
      process.env[key] = savedEnv[key];
    }
  });
  fs.rmSync(tmp, {recursive: true, force: true});
});

function releaseUrl(version, flavor = 'debug') {
  return `https://repo1.maven.org/maven2/com/facebook/hermes/hermes-ios/${version}/hermes-ios-${version}-hermes-ios-${flavor}.tar.gz`;
}

test.each(['Debug', 'Release'])(
  'uses checked-in metadata with the 1000.0.0 RN package for %s',
  async flavor => {
    properties = checkedInProperties;
    const version = metadata.HERMES_V1_VERSION_NAME;
    expect(await prepareHermesArtifactsAsync('1000.0.0', flavor)).toBe(
      artifacts,
    );
    const url = releaseUrl(version, flavor.toLowerCase());
    expect(global.fetch.mock.calls).toEqual([[url, {method: 'HEAD'}], [url]]);
    expect(readFileSync(versionFile, 'utf8')).toBe(`${version}-${flavor}`);
    expect(fs.existsSync(path.join(artifacts, 'hermes-ios.download'))).toBe(
      false,
    );
    expect(
      fs.existsSync(
        path.join(artifacts, `hermes-ios-${version}-${flavor}.tar.gz`),
      ),
    ).toBe(false);
  },
);

test.each([undefined, '1', '', 'true'])(
  '0.85 selects concrete V1 metadata with flag %s despite the legacy source sentinel',
  async flag => {
    properties =
      'HERMES_VERSION_NAME=1000.0.0\nHERMES_V1_VERSION_NAME=234.5.67';
    if (flag != null) {
      process.env.RCT_HERMES_V1_ENABLED = flag;
    }
    await prepareHermesArtifactsAsync('0.85.0', 'Debug');
    expect(global.fetch.mock.calls).toEqual([
      [releaseUrl('234.5.67'), {method: 'HEAD'}],
      [releaseUrl('234.5.67')],
    ]);
    expect(hermesCommitAtMergeBase).not.toHaveBeenCalled();
  },
);

test('flag 0 selects concrete legacy metadata', async () => {
  process.env.RCT_HERMES_V1_ENABLED = '0';
  await prepareHermesArtifactsAsync('0.85.0', 'Debug');
  expect(global.fetch.mock.calls).toEqual([
    [releaseUrl('123.4.56'), {method: 'HEAD'}],
    [releaseUrl('123.4.56')],
  ]);
  expect(hermesCommitAtMergeBase).not.toHaveBeenCalled();
});

test.each([
  '',
  'HERMES_VERSION_NAME=123.4.56\nHERMES_V1_VERSION_NAME=^1.2.3',
  Object.assign(new Error('missing version.properties'), {code: 'ENOENT'}),
])(
  'fails invalid or missing metadata before network or extraction: %s',
  async invalid => {
    properties = invalid;
    await expect(
      prepareHermesArtifactsAsync('1000.0.0', 'Debug'),
    ).rejects.toThrow();
    expect(global.fetch).not.toHaveBeenCalled();
    expect(execFileSync).not.toHaveBeenCalled();
    expect(hermesCommitAtMergeBase).not.toHaveBeenCalled();
  },
);

test.each(['nightly', 'latest-v1'])(
  'local tarball overrides invalid metadata and explicit %s',
  async tag => {
    const tarball = path.join(tmp, 'local hermes.tar.gz');
    fs.writeFileSync(tarball, 'local archive');
    fs.mkdirSync(artifacts, {recursive: true});
    fs.writeFileSync(versionFile, 'old-version');
    process.env.HERMES_ENGINE_TARBALL_PATH = tarball;
    process.env.HERMES_VERSION = tag;
    properties = '';
    await prepareHermesArtifactsAsync('1000.0.0', 'Debug');
    expect(execFileSync).toHaveBeenCalledWith(
      'tar',
      ['-xzf', tarball, '-C', artifacts],
      {stdio: 'inherit'},
    );
    expect(fs.existsSync(tarball)).toBe(true);
    expect(fs.existsSync(versionFile)).toBe(false);
    expect(fs.readFileSync).not.toHaveBeenCalledWith(propertiesPath, 'utf8');
    expect(global.fetch).not.toHaveBeenCalled();
    expect(hermesCommitAtMergeBase).not.toHaveBeenCalled();
  },
);

test.each(['123.4.56', '1000.0.0'])(
  'explicit version %s bypasses metadata',
  async version => {
    process.env.HERMES_VERSION = version;
    properties = new Error('missing metadata');
    await prepareHermesArtifactsAsync('1000.0.0', 'Debug');
    expect(global.fetch.mock.calls).toEqual([
      [releaseUrl(version), {method: 'HEAD'}],
      [releaseUrl(version)],
    ]);
    expect(fs.readFileSync).not.toHaveBeenCalledWith(propertiesPath, 'utf8');
    expect(hermesCommitAtMergeBase).not.toHaveBeenCalled();
  },
);

test.each(['nightly', 'latest-v1'])(
  'explicit %s resolves the npm tag',
  async tag => {
    process.env.HERMES_VERSION = tag;
    properties = '';
    global.fetch.mockResolvedValueOnce({
      ok: true,
      json: async () => ({version: '123.4.57'}),
    });
    await prepareHermesArtifactsAsync('1000.0.0', 'Debug');
    expect(global.fetch.mock.calls).toEqual([
      [`https://registry.npmjs.org/hermes-compiler/${tag}`],
      [releaseUrl('123.4.57'), {method: 'HEAD'}],
      [releaseUrl('123.4.57')],
    ]);
    expect(hermesCommitAtMergeBase).not.toHaveBeenCalled();
  },
);

test.each(['nightly', 'latest-v1'])(
  'an explicit %s lookup failure does not use the default pin',
  async tag => {
    process.env.HERMES_VERSION = tag;
    global.fetch.mockResolvedValue({
      ok: false,
      status: 503,
      statusText: 'Unavailable',
    });
    await expect(
      prepareHermesArtifactsAsync('1000.0.0', 'Debug'),
    ).rejects.toThrow("Couldn't get a response from NPM: 503 Unavailable");
    expect(global.fetch.mock.calls).toEqual([
      [`https://registry.npmjs.org/hermes-compiler/${tag}`],
    ]);
    expect(execFileSync).not.toHaveBeenCalled();
    expect(hermesCommitAtMergeBase).not.toHaveBeenCalled();
  },
);

test('the legacy opt-out builds selected metadata 1000.0.0 from source', async () => {
  process.env.RCT_HERMES_V1_ENABLED = '0';
  properties = 'HERMES_VERSION_NAME=1000.0.0';
  expect(await prepareHermesArtifactsAsync('0.84.0', 'Debug')).toBe(artifacts);
  expect(global.fetch).not.toHaveBeenCalled();
  expect(hermesCommitAtMergeBase).toHaveBeenCalledTimes(1);
  expect(hermesCommitAtMergeBase).toHaveBeenCalledWith();
  expect(execFileSync).toHaveBeenCalledWith(
    'bash',
    [expect.stringContaining('build-ios-framework.sh')],
    expect.objectContaining({
      env: expect.objectContaining({
        BUILD_TYPE: 'Debug',
        RELEASE_VERSION: '1000.0.0',
      }),
    }),
  );
  expect(readFileSync(versionFile, 'utf8')).toBe(
    'source-0123456789abcdef0123456789abcdef01234567-Debug',
  );
  expect(fs.existsSync(framework)).toBe(true);
});

test('uses the selected pin for snapshot metadata and download', async () => {
  const base =
    'https://central.sonatype.com/repository/maven-snapshots/com/facebook/hermes/hermes-ios/234.5.67-SNAPSHOT';
  const url = `${base}/hermes-ios-234.5.67-20260101.010203-4-hermes-ios-debug.tar.gz`;
  global.fetch.mockImplementation(async (target, options) => {
    if (target.endsWith('/maven-metadata.xml')) {
      return {
        ok: true,
        text: async () =>
          '<metadata><snapshot><timestamp>20260101.010203</timestamp><buildNumber>4</buildNumber></snapshot></metadata>',
      };
    }
    if (options?.method === 'HEAD') {
      return {status: target === url ? 200 : 404};
    }
    return {ok: true, body: Readable.from(['snapshot archive'])};
  });
  await prepareHermesArtifactsAsync('1000.0.0', 'Debug');
  expect(global.fetch.mock.calls).toEqual([
    [releaseUrl('234.5.67'), {method: 'HEAD'}],
    [`${base}/maven-metadata.xml`],
    [url, {method: 'HEAD'}],
    [`${base}/maven-metadata.xml`],
    [url],
  ]);
});

test('preserves the enterprise repository override', async () => {
  process.env.ENTERPRISE_REPOSITORY = 'https://mirror.example/maven';
  await prepareHermesArtifactsAsync('0.83.1', 'Release');
  expect(global.fetch).toHaveBeenCalledWith(
    releaseUrl('234.5.67', 'release').replace(
      'https://repo1.maven.org/maven2',
      process.env.ENTERPRISE_REPOSITORY,
    ),
  );
});

test('reuses only the matching Hermes version, flag and flavor cache', async () => {
  await prepareHermesArtifactsAsync('1000.0.0', 'Debug');
  global.fetch.mockClear();
  execFileSync.mockClear();
  await prepareHermesArtifactsAsync('0.83.1', 'Debug');
  expect(global.fetch).not.toHaveBeenCalled();
  expect(execFileSync.mock.calls.map(([command]) => command)).toEqual([
    'plutil',
  ]);
  properties = 'HERMES_VERSION_NAME=123.4.56\nHERMES_V1_VERSION_NAME=234.5.68';
  await prepareHermesArtifactsAsync('0.83.1', 'Debug');
  expect(global.fetch).toHaveBeenCalledWith(releaseUrl('234.5.68'));
  await prepareHermesArtifactsAsync('0.83.1', 'Release');
  expect(global.fetch).toHaveBeenCalledWith(releaseUrl('234.5.68', 'release'));
  process.env.RCT_HERMES_V1_ENABLED = '0';
  await prepareHermesArtifactsAsync('0.83.1', 'Release');
  expect(global.fetch).toHaveBeenCalledWith(releaseUrl('123.4.56', 'release'));
});

test('unavailable artifacts fail without an npm or source fallback', async () => {
  global.fetch.mockResolvedValue({
    ok: false,
    status: 404,
    statusText: 'Not Found',
  });
  await expect(
    prepareHermesArtifactsAsync('1000.0.0', 'Debug'),
  ).rejects.toThrow('Failed to download: 404 Not Found');
  expect(execFileSync).not.toHaveBeenCalled();
  expect(hermesCommitAtMergeBase).not.toHaveBeenCalled();
  expect(global.fetch.mock.calls.some(([url]) => url.includes('npmjs'))).toBe(
    false,
  );
});

describe('macOS slice capabilities', () => {
  beforeEach(() => {
    libraries = [
      {
        LibraryIdentifier: 'ios-arm64',
        LibraryPath: 'hermesvm.framework',
        SupportedPlatform: 'ios',
      },
      {
        LibraryIdentifier: 'ios-arm64_x86_64-maccatalyst',
        LibraryPath: 'hermesvm.framework',
        SupportedPlatform: 'ios',
        SupportedPlatformVariant: 'maccatalyst',
      },
      {
        LibraryIdentifier: 'xros-arm64',
        LibraryPath: 'hermesvm.framework',
        SupportedPlatform: 'xros',
      },
    ];
  });

  test.each(['download', 'cache', 'local'])(
    'recomposes older artifacts from %s and retains every upstream slice',
    async source => {
      standaloneMacOS = true;
      if (source === 'local') {
        process.env.HERMES_ENGINE_TARBALL_PATH = path.join(tmp, 'local.tar.gz');
      }
      if (source === 'cache') {
        fs.mkdirSync(framework, {recursive: true});
        fs.writeFileSync(versionFile, '234.5.67-Debug');
        execFileSync('tar', ['-xzf']);
        execFileSync.mockClear();
      }

      await prepareHermesArtifactsAsync('0.85.0', 'Debug');
      const replacement = path.resolve(
        framework,
        '../hermesvm-new.xcframework',
      );
      expect(execFileSync).toHaveBeenCalledWith(
        'xcodebuild',
        [
          '-create-xcframework',
          ...libraries.flatMap(library => [
            '-framework',
            path.join(
              framework,
              library.LibraryIdentifier,
              library.LibraryPath,
            ),
          ]),
          '-framework',
          path.resolve(framework, '../../macosx/hermesvm.framework'),
          '-output',
          replacement,
          '-allow-internal-distribution',
        ],
        {stdio: 'inherit'},
      );
      expect(fs.existsSync(replacement)).toBe(false);
      expect(
        JSON.parse(readFileSync(path.join(framework, 'Info.plist'), 'utf8'))
          .AvailableLibraries,
      ).toEqual([...libraries, {SupportedPlatform: 'macos'}]);
      if (source === 'cache' || source === 'local') {
        expect(global.fetch).not.toHaveBeenCalled();
      }
    },
  );

  test('an existing macOS slice skips recomposition without standalone inputs, including on cache reuse', async () => {
    libraries.push({SupportedPlatform: 'macos'});
    await prepareHermesArtifactsAsync('0.85.0', 'Debug');
    expect(execFileSync.mock.calls.map(([command]) => command)).toEqual([
      'tar',
      'plutil',
    ]);
    execFileSync.mockClear();
    global.fetch.mockClear();
    await prepareHermesArtifactsAsync('0.85.0', 'Debug');
    expect(execFileSync.mock.calls.map(([command]) => command)).toEqual([
      'plutil',
    ]);
    expect(global.fetch).not.toHaveBeenCalled();
  });

  test.each(['plist', 'framework', 'binary'])(
    'fails a required macOS slice with missing %s before xcodebuild',
    async missing => {
      includeInfo = missing !== 'plist';
      if (missing === 'binary') {
        // An empty framework directory is not a usable standalone input.
        const extract = execFileSync.getMockImplementation();
        execFileSync.mockImplementation((command, args) => {
          const result = extract(command, args);
          if (command === 'tar' && args[0] === '-xzf') {
            fs.mkdirSync(
              path.resolve(framework, '../../macosx/hermesvm.framework'),
              {recursive: true},
            );
          }
          return result;
        });
      }
      await expect(
        prepareHermesArtifactsAsync('0.85.0', 'Debug'),
      ).rejects.toThrow('Cannot prepare required macOS slice: missing');
      expect(
        execFileSync.mock.calls.some(([cmd]) => cmd === 'xcodebuild'),
      ).toBe(false);
      expect(fs.existsSync(framework)).toBe(true);
      global.fetch.mockClear();
      await expect(
        prepareHermesArtifactsAsync('0.85.0', 'Debug'),
      ).rejects.toThrow('Cannot prepare required macOS slice: missing');
      expect(global.fetch).not.toHaveBeenCalled();
    },
  );

  test.each([true, false])(
    'permits local layouts without standalone macOS inputs (plist: %s)',
    async hasInfo => {
      includeInfo = hasInfo;
      process.env.HERMES_ENGINE_TARBALL_PATH = path.join(tmp, 'local.tar.gz');
      await expect(
        prepareHermesArtifactsAsync('0.85.0', 'Debug'),
      ).resolves.toBe(artifacts);
      expect(
        execFileSync.mock.calls.some(([cmd]) => cmd === 'xcodebuild'),
      ).toBe(false);
      expect(global.fetch).not.toHaveBeenCalled();
    },
  );

  test('a source build also requires the macOS binary', async () => {
    properties = 'HERMES_V1_VERSION_NAME=1000.0.0';
    await expect(
      prepareHermesArtifactsAsync('0.85.0', 'Debug'),
    ).rejects.toThrow('Cannot prepare required macOS slice: missing');
    expect(hermesCommitAtMergeBase).toHaveBeenCalledTimes(1);
    expect(global.fetch).not.toHaveBeenCalled();
  });

  test('a failed recomposition preserves the original XCFramework', async () => {
    standaloneMacOS = true;
    const execute = execFileSync.getMockImplementation();
    execFileSync.mockImplementation((command, args) => {
      if (command === 'xcodebuild') {
        throw new Error('unsupported framework input');
      }
      return execute(command, args);
    });
    await expect(
      prepareHermesArtifactsAsync('0.85.0', 'Debug'),
    ).rejects.toThrow('unsupported framework input');
    expect(
      JSON.parse(readFileSync(path.join(framework, 'Info.plist'), 'utf8')),
    ).toEqual({AvailableLibraries: libraries});
  });
});

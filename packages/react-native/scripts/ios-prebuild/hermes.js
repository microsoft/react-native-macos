/**
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @check-jsdoc
 * @flow
 * @format
 */

const {recomposeHermesXCFramework} = require('./hermes-framework'); // [macOS]
const {readHermesMetadata} = require('./hermes-metadata'); // [macOS]
const {validateHermesVersion} = require('./hermes-version');
const {hermesCommitAtMergeBase} = require('./microsoft-hermes'); // [macOS]
const {
  computeNightlyTarballURL,
  createLogger,
  getMavenRepositoryUrls,
  isMavenArtifactVersionPublished,
} = require('./utils');
const {execFileSync} = require('node:child_process');
const {createHash} = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os'); // [macOS]
const path = require('node:path');
const stream = require('node:stream');
const {promisify} = require('node:util');

const pipeline = promisify(stream.pipeline);
const hermesLog = createLogger('Hermes');
/** @type {Map<string, boolean>} */
const artifactExistenceCache = new Map();

/**
 * Downloads hermes artifacts from the specified version and build type.
 *
 * Version resolution (in order):
 * 1. `HERMES_ENGINE_TARBALL_PATH` env var → use that local file directly
 * 2. `HERMES_VERSION` env var:
 *    - `"nightly"` or `"latest-v1"` → resolve that npm dist-tag
 *    - any semver string → use that exact version from Maven Central
 * 3. [macOS] Use HERMES_VERSION_NAME from version.properties, regardless of the
 *    RN package version or RCT_HERMES_V1_ENABLED. Only selected metadata 1000.0.0
 *    retains the source build at the React Native merge-base timestamp.
 * The resolved version is downloaded from Maven Central (stable) or from a
 * Maven snapshot repo as fallback.
 *
 * @type {(reactNativeVersion: string, buildType: import('./types').BuildFlavor) => Promise<string>}
 */
async function prepareHermesArtifactsAsync(reactNativeVersion, buildType) {
  hermesLog(`Preparing Hermes...`);

  // See if the user has set the HERMES_ENGINE_TARBALL_PATH environment variable
  let localPath = process.env.HERMES_ENGINE_TARBALL_PATH ?? '';

  // Create artifacts folder
  /** @type {string} */
  const artifactsPath = path.resolve(
    process.cwd(),
    '.build',
    'artifacts',
    'hermes',
  );

  // Ensure that the artifacts folder exists
  fs.mkdirSync(artifactsPath, {recursive: true});

  // Path for keeping track of the current version in the artifacts folder
  const versionFilePath = path.join(artifactsPath, 'version.txt');

  // Only check if the artifacts folder exists if we are not using a local tarball
  if (!localPath) {
    // [macOS Hermes artifacts use the selected SDK pin, not the RN version.
    const explicitVersion = process.env.HERMES_VERSION;
    let resolvedVersion =
      explicitVersion ?? readHermesMetadata('single').version;
    // This is the 0.84 fork's source sentinel, not a rule for every RN main
    // package. Explicit versions (including 1000.0.0) remain artifact overrides.
    const buildFromSource =
      explicitVersion == null && resolvedVersion === '1000.0.0';
    // Resolve before checking the cache so an upstream rebase invalidates it.
    // Pass this same revision to the build rather than resolving it again.
    const sourceRevision = buildFromSource ? hermesCommitAtMergeBase() : null;
    // macOS]

    if (resolvedVersion === 'nightly' || resolvedVersion === 'latest-v1') {
      // TODO: rename 'latest-v1' to 'latest' once V1 is the only Hermes on npm
      hermesLog(`Using ${resolvedVersion} tarball`);
      const hermesVersion =
        await getLatestHermesVersionFromNPM(resolvedVersion);
      resolvedVersion = hermesVersion;
    }

    resolvedVersion = validateHermesVersion(resolvedVersion);

    // Check if the Hermes artifacts are already downloaded
    if (
      checkExistingVersion(
        versionFilePath,
        sourceRevision ? `source-${sourceRevision.commit}` : resolvedVersion, // [macOS]
        buildType,
        artifactsPath,
      )
    ) {
      return artifactsPath;
    }

    // [macOS] Do not probe Maven or resolve a nightly for the source sentinel.
    const sourceType = buildFromSource
      ? HermesEngineSourceTypes.BUILD_FROM_HERMES_COMMIT
      : await hermesSourceType(resolvedVersion, buildType);
    localPath = await resolveSourceFromSourceType(
      sourceType,
      resolvedVersion,
      buildType,
      artifactsPath,
      sourceRevision, // [macOS]
    );
  } else {
    hermesLog('Using local tarball, skipping artifacts folder check');
    // Delete version.txt if it exists
    if (fs.existsSync(versionFilePath)) {
      fs.unlinkSync(versionFilePath);
    }
  }

  // Extract the tar.gz
  execFileSync('tar', ['-xzf', localPath, '-C', artifactsPath], {
    stdio: 'inherit',
  });
  // [macOS] All-Apple prebuilds require macOS; local overrides may omit it.
  recomposeHermesXCFramework(
    artifactsPath,
    !hermesEngineTarballEnvvarDefined(),
  );

  // Delete the tarball after extraction
  if (!process.env.HERMES_ENGINE_TARBALL_PATH) {
    fs.unlinkSync(localPath);
  }

  return artifactsPath;
}

/** @type {(tag: string) => Promise<string>} */
async function getLatestHermesVersionFromNPM(tag) {
  // TODO: rename 'latest-v1' to 'latest' once V1 is the only Hermes on npm
  /** @type {Response} */
  const npmResponse = await fetch(
    `https://registry.npmjs.org/hermes-compiler/${tag}`,
    {signal: AbortSignal.timeout(60000)},
  );

  if (!npmResponse.ok) {
    throw new Error(
      `Couldn't get a response from NPM: ${npmResponse.status} ${npmResponse.statusText}`,
    );
  }

  const json = await npmResponse.json();
  const latestVersion = validateHermesVersion(json.version);
  hermesLog(`Using version ${latestVersion}`);
  return latestVersion;
}

/** @type {{
  readonly BUILD_FROM_HERMES_COMMIT: "build_from_hermes_commit",
  readonly DOWNLOAD_PREBUILD_TARBALL: "download_prebuild_tarball",
  readonly DOWNLOAD_PREBUILT_NIGHTLY_TARBALL: "download_prebuilt_nightly_tarball",
  readonly LOCAL_PREBUILT_TARBALL: "local_prebuilt_tarball"
}} */
const HermesEngineSourceTypes = {
  LOCAL_PREBUILT_TARBALL: 'local_prebuilt_tarball',
  DOWNLOAD_PREBUILD_TARBALL: 'download_prebuild_tarball',
  DOWNLOAD_PREBUILT_NIGHTLY_TARBALL: 'download_prebuilt_nightly_tarball',
  BUILD_FROM_HERMES_COMMIT: 'build_from_hermes_commit', // [macOS]
};

/**
 * Checks if the Hermes artifacts are already downloaded and up to date with the specified version.
 * Returns true if the artifacts are up to date, false otherwise.
 */
function checkExistingVersion(
  /** @type {string} */ versionFilePath,
  /** @type {string} */ version,
  /** @type {import('./types').BuildFlavor} */ buildType,
  /** @type {string} */ artifactsPath,
) {
  const resolvedVersion = `${version}-${buildType}`;
  const hermesXCFramework = path.join(
    artifactsPath,
    'destroot',
    'Library',
    'Frameworks',
    'universal',
    'hermesvm.xcframework',
  );

  if (fs.existsSync(versionFilePath) && fs.existsSync(hermesXCFramework)) {
    const versionFileContent = fs.readFileSync(versionFilePath, 'utf8');
    if (versionFileContent.trim() === resolvedVersion) {
      recomposeHermesXCFramework(artifactsPath); // [macOS]
      hermesLog(
        `Hermes artifacts already downloaded and up to date: ${artifactsPath}`,
      );
      return true;
    }
  }
  // If the version file does not exist or the version does not match, delete the artifacts folder
  fs.rmSync(artifactsPath, {recursive: true, force: true});
  hermesLog(
    `Hermes artifacts folder already exists, but version does not match. Deleting: ${artifactsPath}`,
  );
  // Lets create the version.txt file
  fs.mkdirSync(artifactsPath, {recursive: true});
  fs.writeFileSync(versionFilePath, resolvedVersion, 'utf8');
  hermesLog(
    `Hermes artifacts folder created: ${artifactsPath} with version: ${resolvedVersion}`,
  );
  return false;
}

/** @type {() => boolean} */
function hermesEngineTarballEnvvarDefined() {
  return !!process.env.HERMES_ENGINE_TARBALL_PATH;
}

/** @type {(version: string, buildType: import('./types').BuildFlavor) => Promise<string | null | undefined>} */
async function findExistingTarballUrl(version, buildType) {
  if (!isMavenArtifactVersionPublished(version)) {
    return null;
  }

  const candidates = getTarballUrls(version, buildType);
  for (const url of candidates) {
    if (await hermesArtifactExists(url)) {
      return url;
    }
  }
  return null;
}

/** @type {(version: string, buildType: import('./types').BuildFlavor) => Array<string>} */
function getTarballUrls(version, buildType) {
  const namespace = 'com/facebook/hermes';
  return getMavenRepositoryUrls().map(
    mavenRepoUrl =>
      `${mavenRepoUrl}/${namespace}/hermes-ios/${version}/hermes-ios-${version}-hermes-ios-${buildType.toLowerCase()}.tar.gz`,
  );
}

/** @type {(version: string, buildType: import('./types').BuildFlavor) => Promise<string>} */
async function getNightlyTarballUrl(version, buildType) {
  if (!isMavenArtifactVersionPublished(version)) {
    return '';
  }
  const artifactCoordinate = 'hermes-ios';
  const artifactName = `hermes-ios-${buildType.toLowerCase()}.tar.gz`;
  return await computeNightlyTarballURL(
    version,
    buildType,
    'hermes',
    artifactCoordinate,
    artifactName,
  );
}

/**
 * Checks if a Hermes artifact exists at the given URL using fetch instead of curl
 *
 * @type {(tarballUrl: string) => Promise<boolean>}
 */
async function hermesArtifactExists(tarballUrl) {
  const cached = artifactExistenceCache.get(tarballUrl);
  if (cached != null) {
    return cached;
  }

  try {
    /** @type {Response} */
    const response = await fetch(tarballUrl, {
      signal: AbortSignal.timeout(60000),
      method: 'HEAD',
    });

    const exists = response.status === 200;
    artifactExistenceCache.set(tarballUrl, exists);
    return exists;
  } catch (e) {
    artifactExistenceCache.set(tarballUrl, false);
    return false;
  }
}

/**
 * Determines the source type for Hermes based on availability
 *
 * @type {(version: string, buildType: import('./types').BuildFlavor) => Promise<'local_prebuilt_tarball' | 'download_prebuild_tarball' | 'download_prebuilt_nightly_tarball'>}
 */
async function hermesSourceType(version, buildType) {
  if (hermesEngineTarballEnvvarDefined()) {
    hermesLog('Using local prebuild tarball');
    return HermesEngineSourceTypes.LOCAL_PREBUILT_TARBALL;
  }

  if ((await findExistingTarballUrl(version, buildType)) != null) {
    hermesLog(`Using download prebuild ${buildType} tarball`);
    return HermesEngineSourceTypes.DOWNLOAD_PREBUILD_TARBALL;
  }

  // For nightly tarball, we need to resolve redirects first
  const nightlyUrl = await getNightlyTarballUrl(version, buildType);
  if (nightlyUrl !== '' && (await hermesArtifactExists(nightlyUrl))) {
    hermesLog('Using download prebuild nightly tarball');
    return HermesEngineSourceTypes.DOWNLOAD_PREBUILT_NIGHTLY_TARBALL;
  }

  hermesLog(
    `No prebuilt tarball found for version ${version}. Falling back to DOWNLOAD_PREBUILD_TARBALL, which may fail.`,
  );
  return HermesEngineSourceTypes.DOWNLOAD_PREBUILD_TARBALL;
}

/** @type {(sourceType: 'local_prebuilt_tarball' | 'download_prebuild_tarball' | 'download_prebuilt_nightly_tarball' | 'build_from_hermes_commit', version: string, buildType: import('./types').BuildFlavor, artifactsPath: string, sourceRevision?: ?import('./types').HermesSourceRevision) => Promise<string>} */
async function resolveSourceFromSourceType(
  sourceType,
  version,
  buildType,
  artifactsPath,
  sourceRevision, // [macOS]
) {
  switch (sourceType) {
    case HermesEngineSourceTypes.LOCAL_PREBUILT_TARBALL:
      return localPrebuiltTarball();
    case HermesEngineSourceTypes.DOWNLOAD_PREBUILD_TARBALL:
      return downloadPrebuildTarball(version, buildType, artifactsPath);
    case HermesEngineSourceTypes.DOWNLOAD_PREBUILT_NIGHTLY_TARBALL:
      return downloadPrebuiltNightlyTarball(version, buildType, artifactsPath);
    case HermesEngineSourceTypes.BUILD_FROM_HERMES_COMMIT: // [macOS]
      if (sourceRevision != null) {
        return buildFromHermesCommit(
          version,
          buildType,
          artifactsPath,
          sourceRevision,
        );
      }
      abort('[Hermes] Missing resolved source revision');
      return '';
    default:
      abort(
        `[Hermes] Unsupported or invalid source type provided: ${sourceType}`,
      );
      return '';
  }
}

/** @type {() => string} */
function localPrebuiltTarball() {
  const tarballPath = process.env.HERMES_ENGINE_TARBALL_PATH;
  if (tarballPath && fs.existsSync(tarballPath)) {
    hermesLog(
      `Using pre-built binary from local path defined by HERMES_ENGINE_TARBALL_PATH envvar: ${tarballPath}`,
    );
    return tarballPath;
  }
  abort(
    `[Hermes] HERMES_ENGINE_TARBALL_PATH is set, but points to a non-existing file: "${tarballPath ?? 'unknown'}"\nIf you don't want to use tarball, run 'unset HERMES_ENGINE_TARBALL_PATH'`,
  );
  return '';
}

/** @type {(version: string, buildType: import('./types').BuildFlavor, artifactsPath: string) => Promise<string>} */
async function downloadPrebuildTarball(version, buildType, artifactsPath) {
  return downloadStableHermes(version, buildType, artifactsPath);
}

/** @type {(version: string, buildType: import('./types').BuildFlavor, artifactsPath: string) => Promise<string>} */
async function downloadPrebuiltNightlyTarball(
  version,
  buildType,
  artifactsPath,
) {
  const url = await getNightlyTarballUrl(version, buildType);
  hermesLog(`Using nightly tarball from URL: ${url}`);
  return downloadHermesTarball(url, version, buildType, artifactsPath);
}

/** @type {(version: string, buildType: import('./types').BuildFlavor, artifactsPath: string) => Promise<string>} */
async function downloadStableHermes(version, buildType, artifactsPath) {
  const failures = [];
  for (const tarballUrl of getTarballUrls(version, buildType)) {
    try {
      return await downloadHermesTarball(
        tarballUrl,
        version,
        buildType,
        artifactsPath,
      );
    } catch (error) {
      failures.push(error.message);
      hermesLog(`Could not verify ${tarballUrl}; trying the next repository.`);
    }
  }
  abort(
    `No repository supplied a verified Hermes archive: ${failures.join('; ')}`,
  );
  return '';
}

/**
 * Downloads a Hermes tarball using fetch instead of curl
 */
/** @type {(tarballUrl: string, version: string, buildType: import('./types').BuildFlavor, artifactsPath: string) => Promise<string>} */
async function downloadHermesTarball(
  tarballUrl,
  version,
  buildType,
  artifactsPath,
) {
  const destPath = buildType
    ? `${artifactsPath}/hermes-ios-${version}-${buildType}.tar.gz`
    : `${artifactsPath}/hermes-ios-${version}.tar.gz`;

  if (!fs.existsSync(destPath)) {
    const tmpFile = `${artifactsPath}/hermes-ios.download`;
    try {
      fs.mkdirSync(artifactsPath, {recursive: true});
      if (!isMavenArtifactVersionPublished(version)) {
        throw new Error(
          `Maven artifacts are not published for the development version ${version}`,
        );
      }
      hermesLog(`Downloading Hermes tarball from ${tarballUrl}`);

      /** @type {Response} */
      const response = await fetch(tarballUrl, {
        signal: AbortSignal.timeout(120000),
      });

      if (!response.ok) {
        throw new Error(
          `Failed to download: ${response.status} ${response.statusText}`,
        );
      }

      // Use Node.js stream pipeline to safely pipe the response body to the file
      if (response.body) {
        const fileStream = fs.createWriteStream(tmpFile);
        await pipeline(response.body, fileStream);
      } else {
        // For older fetch implementations that don't support response.body as a stream
        const buffer = await response.arrayBuffer();

        fs.writeFileSync(tmpFile, Buffer.from(buffer));
      }

      // Verify Maven's SHA-256 sidecar before committing or extracting the archive.
      /** @type {Response} */
      const checksumResponse = await fetch(`${tarballUrl}.sha256`, {
        signal: AbortSignal.timeout(60000),
      });
      if (!checksumResponse.ok) {
        throw new Error(
          `Failed to download Hermes checksum: ${checksumResponse.status}`,
        );
      }
      const expectedChecksum = (await checksumResponse.text()).trim();
      if (!/^[a-fA-F0-9]{64}$/.test(expectedChecksum)) {
        throw new Error('Invalid Hermes SHA-256 checksum');
      }
      const hash = createHash('sha256');
      await pipeline(fs.createReadStream(tmpFile), hash);
      if (hash.digest('hex') !== expectedChecksum.toLowerCase()) {
        throw new Error('Hermes archive SHA-256 checksum mismatch');
      }

      // Move the temporary file to the destination path
      fs.renameSync(tmpFile, destPath);
    } catch (e) {
      // Clean up the temporary file if it exists
      if (fs.existsSync(tmpFile)) {
        fs.unlinkSync(tmpFile);
      }
      abort(
        `Failed to download Hermes tarball from ${tarballUrl}: ${e.message}`,
      );
    }
  }
  return destPath;
}

// [macOS
/**
 * Builds the 0.84 fork's selected source-only Hermes metadata.
 * Uses the Hermes revision resolved before the cache check and provides
 * actionable guidance for building Hermes.
 *
 * @type {(version: string, buildType: import('./types').BuildFlavor, artifactsPath: string, sourceRevision: import('./types').HermesSourceRevision) => Promise<string>}
 */
async function buildFromHermesCommit(
  version,
  buildType,
  artifactsPath,
  sourceRevision,
) {
  const {commit, timestamp} = sourceRevision;
  hermesLog(
    `Building Hermes from source at commit ${commit} (merge base timestamp: ${timestamp})`,
  );

  const HERMES_GITHUB_URL = 'https://github.com/facebook/hermes.git';
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'hermes-build-'));
  const hermesDir = path.join(tmpDir, 'hermes');
  /** @type {child_process$execFileSyncOpts} */
  const inheritStdio = {
    stdio: 'inherit',
  };

  try {
    // Clone Hermes at the identified commit using the most efficient
    // single-fetch pattern (see https://github.com/actions/checkout)
    hermesLog(`Cloning Hermes at commit ${commit}...`);
    execFileSync('git', ['init', hermesDir], inheritStdio);
    execFileSync(
      'git',
      ['-C', hermesDir, 'remote', 'add', 'origin', HERMES_GITHUB_URL],
      inheritStdio,
    );
    execFileSync(
      'git',
      [
        '-C',
        hermesDir,
        'fetch',
        '--no-tags',
        '--depth',
        '1',
        'origin',
        `+${commit}:refs/remotes/origin/main`,
      ],
      {...inheritStdio, timeout: 300000},
    );
    execFileSync('git', ['-C', hermesDir, 'checkout', 'main'], inheritStdio);

    const reactNativeRoot = path.resolve(__dirname, '..', '..');
    const buildScript = path.join(
      reactNativeRoot,
      'sdks',
      'hermes-engine',
      'utils',
      'build-ios-framework.sh',
    );

    /** @type {{[key: string]: string | number | void}} */
    const buildEnv = {};
    Object.keys(process.env).forEach(key => {
      const value = process.env[key];
      if (value != null) {
        buildEnv[key] = String(value);
      }
    });
    buildEnv.BUILD_TYPE = buildType;
    buildEnv.HERMES_PATH = hermesDir;
    buildEnv.JSI_PATH = path.join(hermesDir, 'API', 'jsi');
    buildEnv.REACT_NATIVE_PATH = reactNativeRoot;
    // Deployment targets matching react-native-macos minimums
    buildEnv.IOS_DEPLOYMENT_TARGET = '15.1';
    buildEnv.MAC_DEPLOYMENT_TARGET = '14.0';
    buildEnv.XROS_DEPLOYMENT_TARGET = '1.0';
    buildEnv.RELEASE_VERSION = version;

    hermesLog(`Building Hermes frameworks (${buildType})...`);
    execFileSync('bash', [buildScript], {
      ...inheritStdio,
      cwd: hermesDir,
      timeout: 3600000, // 60 minutes
      env: buildEnv,
    });

    // Create tarball from the destroot (same structure as Maven artifacts)
    const tarballName = `hermes-ios-${buildType.toLowerCase()}.tar.gz`;
    const tarballPath = path.join(artifactsPath, tarballName);
    hermesLog('Creating Hermes tarball from build output...');
    execFileSync(
      'tar',
      ['-czf', tarballPath, '-C', hermesDir, 'destroot'],
      inheritStdio,
    );

    hermesLog(`Hermes built from source and packaged at ${tarballPath}`);
    return tarballPath;
  } catch (e) {
    // Dump CMake error logs before cleanup for debugging
    try {
      const cmakeErrorLog = path.join(
        hermesDir,
        'build_host_hermesc',
        'CMakeFiles',
        'CMakeError.log',
      );
      if (fs.existsSync(cmakeErrorLog)) {
        hermesLog('=== CMakeError.log ===');
        hermesLog(fs.readFileSync(cmakeErrorLog, 'utf8'));
      }
    } catch (_) {
      // ignore
    }

    abort(
      `[Hermes] Failed to build Hermes from source at commit ${commit}.\n` +
        `Error: ${e.message}\n` +
        `To resolve, either:\n` +
        `  1. Set HERMES_ENGINE_TARBALL_PATH to a local Hermes tarball path\n` +
        `  2. Set HERMES_VERSION to a Hermes version with published artifacts\n` +
        `  3. Build Hermes manually from commit ${commit} and provide the tarball path via HERMES_ENGINE_TARBALL_PATH`,
    );
    return ''; // unreachable
  } finally {
    // Clean up
    fs.rmSync(tmpDir, {recursive: true, force: true});
  }
}
// macOS]

function abort(/** @type {string} */ message) {
  hermesLog(message, 'error');
  throw new Error(message);
}

module.exports = {
  prepareHermesArtifactsAsync,
};

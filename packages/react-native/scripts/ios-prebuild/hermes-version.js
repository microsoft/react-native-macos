/**
 * Copyright (c) Microsoft Corporation.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @check-jsdoc
 * @flow
 * @format
 */

// [macOS]

'use strict';

const fs = require('node:fs');
const path = require('node:path');
const semver = require('semver');

// Keep policy explicit so later release lines can change their default without
// inferring it from a React Native package version or the available keys.
/** @type {(policy?: 'legacy-default' | 'v1-default' | 'single', hermesV1Enabled?: string | null | undefined) => {versionKey: string, tagFile: string}} */
function selectHermesMetadata(policy = 'legacy-default', hermesV1Enabled) {
  let useV1;
  switch (policy) {
    case 'legacy-default':
      useV1 = hermesV1Enabled === '1';
      break;
    case 'v1-default':
      useV1 = hermesV1Enabled !== '0';
      break;
    case 'single':
      // 0.87 uses one artifact key but retains upstream's V1 source tag file.
      return {versionKey: 'HERMES_VERSION_NAME', tagFile: '.hermesv1version'};
    default:
      throw new Error(`Unknown Hermes metadata policy: ${policy}`);
  }

  const versionKey = useV1 ? 'HERMES_V1_VERSION_NAME' : 'HERMES_VERSION_NAME';
  const tagFile = useV1 ? '.hermesv1version' : '.hermesversion';
  return {versionKey, tagFile};
}

/** @type {(properties: string, policy?: 'legacy-default' | 'v1-default' | 'single', hermesV1Enabled?: string | null | undefined) => {version: string, versionKey: string, tagFile: string}} */
function parseHermesMetadata(
  properties,
  policy = 'legacy-default',
  hermesV1Enabled,
) {
  const {versionKey, tagFile} = selectHermesMetadata(policy, hermesV1Enabled);
  const entries = properties.split(/\r?\n/).filter(line => {
    const equals = line.indexOf('=');
    return equals !== -1 && line.slice(0, equals).trim() === versionKey;
  });
  const version =
    entries.length === 1
      ? entries[0].slice(entries[0].indexOf('=') + 1).trim()
      : '';
  // semver.valid removes build metadata; retain it in the artifact coordinate.
  // 1000.0.0 is also an exact version. Any release-specific source exception
  // belongs to the caller, not the metadata parser.
  if (!version || semver.valid(version) !== version.replace(/\+.*/, '')) {
    throw new Error(
      `Expected one exact ${versionKey} version in Hermes version.properties`,
    );
  }
  return {version, versionKey, tagFile};
}

/** @type {(policy?: 'legacy-default' | 'v1-default' | 'single', hermesV1Enabled?: string | null | undefined) => {version: string, versionKey: string, tagFile: string}} */
function readHermesMetadata(
  policy = 'legacy-default',
  hermesV1Enabled = process.env.RCT_HERMES_V1_ENABLED,
) {
  const propertiesPath = path.resolve(
    __dirname,
    '../../sdks/hermes-engine/version.properties',
  );
  return parseHermesMetadata(
    fs.readFileSync(propertiesPath, 'utf8'),
    policy,
    hermesV1Enabled,
  );
}

const numeric = '(?:0|[1-9][0-9]*)';
const prerelease = `(?:${numeric}|[0-9A-Za-z-]*[A-Za-z-][0-9A-Za-z-]*)`;
const versionPattern = new RegExp(
  `^${numeric}\\.${numeric}\\.${numeric}(?:-${prerelease}(?:\\.${prerelease})*)?(?:\\+[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*)?$`,
);

/** @type {(version: unknown) => string} */
function validateHermesVersion(version) {
  if (
    typeof version !== 'string' ||
    versionPattern.exec(version)?.[0] !== version
  ) {
    throw new Error('Hermes version must be an exact semantic version');
  }
  return version;
}

module.exports = {
  selectHermesMetadata,
  parseHermesMetadata,
  readHermesMetadata,
  validateHermesVersion,
};

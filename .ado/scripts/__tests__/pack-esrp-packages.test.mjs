// [macOS]
import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import {tmpdir} from 'node:os';
import {delimiter, join} from 'node:path';
import {test} from 'node:test';
import {fileURLToPath} from 'node:url';

const script = fileURLToPath(
  new URL('../pack-esrp-packages.mjs', import.meta.url),
);
const version = '0.81.11';
const lists = '@react-native-macos/virtualized-lists';

function fixture(t) {
  const cwd = mkdtempSync(join(tmpdir(), 'rnmacos-esrp-'));
  t.after(() => rmSync(cwd, {force: true, recursive: true}));
  const env = {...process.env, PATH: cwd + delimiter + process.env.PATH};
  const changesets = join(cwd, '.changeset');
  mkdirSync(changesets);
  writeFileSync(join(changesets, 'README.md'), '# Changesets\n');
  writeFileSync(join(changesets, 'no-release.md'), '---\n---\n');
  for (const [dir, manifest] of [
    ['virtualized-lists', {name: lists, version}],
    [
      'react-native',
      {
        name: 'react-native-macos',
        version,
        dependencies: {[lists]: 'workspace:*'},
      },
    ],
  ]) {
    const workspace = join(cwd, 'packages', dir);
    mkdirSync(workspace, {recursive: true});
    writeFileSync(join(workspace, 'package.json'), JSON.stringify(manifest));
  }
  writeFileSync(
    join(cwd, 'npm'),
    `#!/usr/bin/env node
if (process.env.REGISTRY_ERROR) process.exit(1);
console.log(JSON.stringify(JSON.parse(process.env.PUBLISHED)[process.argv[3]]));\n`,
    {mode: 0o700},
  );
  writeFileSync(
    join(cwd, 'yarn'),
    '#!/usr/bin/env node\nrequire("node:fs").writeFileSync(process.argv.at(-1), "fixture tarball");\n',
    {mode: 0o700},
  );
  return {cwd, env};
}

function pack(f, name, ...args) {
  const stdout = execFileSync(process.execPath, [script, name, ...args], {
    ...f,
    encoding: 'utf8',
  });
  const {packages} = JSON.parse(
    readFileSync(join(f.cwd, name, 'release.json'), 'utf8'),
  );
  return {packages, publish: stdout.includes('isOutput=true]true')};
}

test('packs both layers for a branch dry run, without marking them for publish', t => {
  const f = fixture(t);
  writeFileSync(
    join(f.cwd, '.changeset', 'pending.md'),
    '---\n"react-native-macos": patch\n---\n\nFix a bug.\n',
  );
  assert.deepEqual(pack(f, 'test', '--all'), {
    packages: [
      '01/virtualized-lists-0.81.11.tgz',
      '02/react-native-macos-0.81.11.tgz',
    ],
    publish: false,
  });
});

test('keeps the original layer number when retrying a partially published release', t => {
  const f = fixture(t);
  f.env.PUBLISHED = JSON.stringify({
    [lists]: [version],
    'react-native-macos': ['0.81.9'],
  });
  assert.deepEqual(pack(f, 'retry'), {
    packages: ['02/react-native-macos-0.81.11.tgz'],
    publish: true,
  });
  f.env.PUBLISHED = JSON.stringify({
    [lists]: [version],
    'react-native-macos': [version],
  });
  assert.deepEqual(pack(f, 'complete'), {packages: [], publish: false});
});

test('refuses to publish over a newer patch', t => {
  const f = fixture(t);
  f.env.PUBLISHED = JSON.stringify({
    [lists]: ['0.81.12'],
    'react-native-macos': ['0.81.9'],
  });
  assert.deepEqual(pack(f, 'stale'), {packages: [], publish: false});
});

test('waits for a pending release changeset without querying npm', t => {
  const f = fixture(t);
  writeFileSync(
    join(f.cwd, '.changeset', 'pending.md'),
    '---\n"react-native-macos": patch\n---\n\nFix a bug.\n',
  );
  f.env.REGISTRY_ERROR = '1';
  assert.deepEqual(pack(f, 'pending'), {packages: [], publish: false});
});

test('rejects a dependency on a different patch before packing', t => {
  const f = fixture(t);
  writeFileSync(
    join(f.cwd, 'packages/react-native/package.json'),
    JSON.stringify({
      name: 'react-native-macos',
      version,
      dependencies: {[lists]: '0.81.10'},
    }),
  );
  const result = spawnSync(process.execPath, [script, 'mismatch', '--all'], {
    ...f,
    encoding: 'utf8',
  });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /matching 0\.81 patch versions/);
});

test('fails closed when the npm registry cannot be queried', t => {
  const f = fixture(t);
  f.env.REGISTRY_ERROR = '1';
  const result = spawnSync(process.execPath, [script, 'registry-error'], {
    ...f,
    encoding: 'utf8',
  });
  assert.equal(result.status, 1);
  assert.doesNotMatch(result.stdout, /variable=publishPackages/);
});

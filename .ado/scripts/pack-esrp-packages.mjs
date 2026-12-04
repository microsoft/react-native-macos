// [macOS]
import {execFileSync} from 'node:child_process';
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {parseArgs} from 'node:util';
import {hasPendingRelease} from '../../.github/scripts/pending-changesets.mjs';

const {
  positionals: [output],
  values: {all},
} = parseArgs({
  allowPositionals: true,
  options: {all: {type: 'boolean'}},
});
if (!output) {
  throw new Error('Expected the packed packages artifact directory');
}

const readManifest = dir =>
  JSON.parse(readFileSync(`packages/${dir}/package.json`, 'utf8'));
const lists = readManifest('virtualized-lists');
const macos = readManifest('react-native');
const {version} = macos;
const stablePatch = /^0\.81\.(0|[1-9]\d*)$/;
const siblingDependency = macos.dependencies[lists.name];
if (
  !stablePatch.test(version) ||
  lists.version !== version ||
  (siblingDependency !== 'workspace:*' && siblingDependency !== version)
) {
  throw new Error(
    'Expected matching 0.81 patch versions and an exact workspace dependency',
  );
}

const outputDir = resolve(output);
mkdirSync(outputDir, {recursive: true});
const packages = [];
if (!all && (await hasPendingRelease())) {
  console.log('Waiting for the version PR to consume the pending changesets.');
} else {
  const entries = [
    [lists, '01'],
    [macos, '02'],
  ];
  const published = all
    ? [[], []]
    : entries.map(([{name}]) =>
        JSON.parse(
          execFileSync(
            'npm',
            ['view', name, 'versions', '--json', '--prefer-online'],
            {
              encoding: 'utf8',
            },
          ),
        ),
      );
  const patch = value => Number(value.split('.')[2]);
  if (
    published.some(versions =>
      versions.some(v => stablePatch.test(v) && patch(v) > patch(version)),
    )
  ) {
    console.log(`Skipping ${version}: a newer 0.81 patch is already on npm.`);
  } else {
    for (const [index, [{name}, layer]] of entries.entries()) {
      if (published[index].includes(version)) {
        continue;
      }
      const layerDir = resolve(outputDir, layer);
      mkdirSync(layerDir);
      const filename = `${name.split('/').pop()}-${version}.tgz`;
      execFileSync(
        'yarn',
        ['workspace', name, 'pack', '-o', resolve(layerDir, filename)],
        {
          stdio: 'inherit',
        },
      );
      packages.push(`${layer}/${filename}`);
    }
  }
}

writeFileSync(
  resolve(outputDir, 'release.json'),
  JSON.stringify({version, packages}, null, 2) + '\n',
);
console.log(
  `##vso[task.setvariable variable=publishPackages;isOutput=true]${
    packages.length > 0 && !all
  }`,
);

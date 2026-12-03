// [macOS]
import {readChangesets} from '@changesets/read';

export async function hasPendingRelease() {
  const changesets = await readChangesets(process.cwd());
  return changesets.some(({releases}) => releases.length > 0);
}

if (import.meta.main) {
  console.log(`pending=${await hasPendingRelease()}`);
}

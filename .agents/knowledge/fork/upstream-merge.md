---
id: fork.upstream-merge
summary: Rules for preparing and reviewing a PR that merges upstream React Native commits into main, a merge branch, or a stable branch.
kind: rules
status: active
load_when: Preparing, resolving, or reviewing a PR that merges upstream React Native commits into the fork
sources:
  - docsite/docs/releases/minor-release.md
  - docsite/docs/releases/patch-release.md
  - .github/workflows/microsoft-pr.yml
  - https://github.com/microsoft/react-native-macos/pull/1943
  - https://github.com/microsoft/react-native-macos/pull/2153
  - https://github.com/microsoft/react-native-macos/pull/2620
  - https://github.com/microsoft/react-native-macos/pull/2733
  - https://github.com/microsoft/react-native-macos/pull/2962
  - https://github.com/microsoft/react-native-macos/pull/3022
verified: 2026-12-03
rules:
  [
    exact-target,
    no-stable-into-main,
    keep-upstream-history,
    resolve-in-merge,
    decide-each-upstream-change,
    keep-fork-identity,
    audit-against-upstream,
  ]
requires: [fork.diff-tags]
related: [fork.upstream-sync, fork.ownership, apple.rctuikit]
---

<!-- @format -->

# Upstream merges

Use when: you prepare, resolve, or review a PR that brings upstream React Native commits into the fork. Not for: the release steps around the merge; follow [Sync to a new minor release](../../../docsite/docs/releases/minor-release.md) or [patch release](../../../docsite/docs/releases/patch-release.md). Not for: forward-porting fixes from a sync branch; see [fork.upstream-sync](upstream-sync.md).

## Rules

- **fork.upstream-merge.exact-target:** Merge an exact upstream commit and name it in the PR body. For a new minor, use `git merge-base <upstream>/main <upstream>/0.xx-stable`, computed on upstream refs. For a stable sync, use the upstream release tag.
- **fork.upstream-merge.no-stable-into-main:** Merge upstream `main` history into fork `main` or a `*-merge` branch, and upstream `0.xx-stable` only into fork `0.xx-stable`. Check that the PR base matches the merge target.
- **fork.upstream-merge.keep-upstream-history:** Create a true merge commit with the fork as first parent and the upstream commit as second parent. Never rebase, replay, or squash upstream commits, and land the PR with "Create a merge commit".
- **fork.upstream-merge.resolve-in-merge:** Resolve every conflict before you commit the merge. Fold small fix-ups, such as Flow or lint fixes, into the merge commit. Put real macOS ports in separate, named commits, and land prerequisites as separate PRs ahead of the merge.
- **fork.upstream-merge.decide-each-upstream-change:** For each upstream iOS change in a shared file, decide what macOS needs: port it to AppKit or RCTUIKit, guard it out with a short reason, or link a follow-up issue. Also check whether an upstream iOS fix applies to the macOS branch of the same `#if`.
- **fork.upstream-merge.keep-fork-identity:** Keep fork package names, versions, `private` flags, the stable `react-native` peer dependency, fork-only dependencies and files, and the macOS Xcode targets. Keep podspecs as close to upstream as you can.
- **fork.upstream-merge.audit-against-upstream:** Diff the result against the upstream target, not only against the previous fork commit. Every remaining difference is either a tagged macOS change or a mistake.

## Facts

- PR CI runs on `*-merge` branches, so a long-lived `0.xx-merge` branch can take small fix PRs before it lands on `main`.
- GitHub counts the fork as ahead of or behind upstream from the merge commits. A squash or rebase hides that history: in [#1943](https://github.com/microsoft/react-native-macos/pull/1943) a squashed merge was reverted and redone, and in [#2620](https://github.com/microsoft/react-native-macos/pull/2620) a rebase turned about 900 upstream commits into new commits.
- Removing a fork diff that upstream now covers is the goal of a merge, but check why a tagged workaround exists before you delete it.

## Pitfalls

Stop and ask the author when a merge PR shows:

- far more new commits than the upstream range, or upstream commits with new SHAs;
- changes to `.ado/`, `microsoft-*` workflows, `react-native-macos-init`, or fork dependencies that the upstream range doesn't explain;
- edited upstream iOS lines, or a macOS branch placed before the iOS branch;
- a new upstream feature behind `#if !TARGET_OS_OSX` with no reason, or an empty or `return self` stub where an AppKit port belongs;
- fork versions, the peer dependency, or package names replaced by upstream values;
- missing or unbalanced diff tags in resolved hunks.

## Verify

```sh
# The merge commit's second parent is the declared upstream commit.
git show -s --format=%P <merge-commit>
# The upstream target is an ancestor of the PR head.
git merge-base --is-ancestor <upstream-sha> HEAD && echo ok
```

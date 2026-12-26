---
name: rnmacos-review-pr
description: Review a react-native-macos pull request, branch, or local diff against the fork's standards, including upstream merge PRs and backports. Use to review someone's PR or to self-review a change before you open it. Not for writing the fix, merging upstream yourself, or editing agent knowledge.
---

<!-- @format -->

# Review a react-native-macos change

## Contract

- Read-only by default. Don't push, comment on GitHub, approve, request changes, or edit files unless the user asks.
- Judge every finding by one question first: does this raise or lower the diff with upstream React Native at the next merge?
- Cite a rule ID or standard for each finding. If no rule covers it, say it's your judgement.

## Procedure

1. Get the change and its target. For a PR, use `gh pr view <n> --json baseRefName,headRefName,title,body,files` and `gh pr diff <n>`. For a local change, diff against the branch it will merge into, not against `HEAD`.
2. Classify the PR. Load only what its kind needs:

   | Kind                   | How to tell                                    | Load                                                                                                                                             |
   | ---------------------- | ---------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ |
   | Upstream merge or sync | Title says merge or sync, or base is `*-merge` | [fork.upstream-merge](../../../.agents/knowledge/fork/upstream-merge.md), [fork.upstream-sync](../../../.agents/knowledge/fork/upstream-sync.md) |
   | Backport               | Base is `*-stable`                             | [process.pull-requests](../../../.agents/knowledge/process/pull-requests.md)                                                                     |
   | Native change          | `.h`, `.m`, `.mm`, `.cpp`, `.swift`, podspec   | [fork.diff-tags](../../../.agents/knowledge/fork/diff-tags.md), [apple.rctuikit](../../../.agents/knowledge/apple/rctuikit.md)                   |
   | JS or tooling          | `.js`, `.ts`, `package.json`, scripts          | [fork.diff-tags](../../../.agents/knowledge/fork/diff-tags.md), [tooling.commands](../../../.agents/knowledge/tooling/commands.md)               |
   | CI or release          | `.github/`, `.ado/`, `.changeset/`             | [fork.ownership](../../../.agents/knowledge/fork/ownership.md)                                                                                   |

   Also load an `a11y` topic from the [knowledge index](../../../.agents/knowledge/index.md) when the diff touches accessibility, focus, or Tab order.

3. Check what CI already enforces before you comment on it: the PR title lint, Changesets, Yarn constraints, and builds in [microsoft-pr.yml](../../../.github/workflows/microsoft-pr.yml). Report a failing check; don't repeat its rule as a review comment.
4. For each changed file, check whether upstream has it (see [fork.ownership](../../../.agents/knowledge/fork/ownership.md#verify)). In shared files, apply the diff-tag rules to every changed line.
5. Apply the judgement standards in [references/standards.md](references/standards.md).
6. Write the review with [the review template](assets/review.template.md). Put blocking findings first. Report each command you ran with its result, and list what you didn't check.

## Guardrails

- A review comment states the problem, the rule, and a concrete fix. Suggest the smallest fix that keeps upstream lines unchanged.
- Don't ask for changes to upstream-owned paths, inherited workflows, or unrelated code to satisfy a style preference.
- Don't approve a merge PR whose history you couldn't verify; say what you couldn't check.

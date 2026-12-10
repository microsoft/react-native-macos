<!-- @format -->

# Review standards

Load this at step 5 of the review. These are judgement calls that no CI check enforces. Rules owned by a knowledge topic are linked, not repeated.

Severity:

- **Blocking:** the change breaks iOS or macOS, rewrites upstream history, grows the upstream diff without need, or edits a path the fork must not change.
- **Should fix:** the change works but costs a future merge or a reviewer more than it needs to.
- **Nit:** style only. Mark it optional.

## Scope

- **upstream-first** (blocking): A change that isn't specific to macOS belongs in upstream React Native, or in a layer above react-native-macos. Take a shared fix in the fork only to unblock a real need; it then needs diff tags and a link to the upstream PR or issue, so the next merge can drop it. Owner: [fork.ownership](../../../../.agents/knowledge/fork/ownership.md).
- **one-concern** (blocking for unrelated churn): Reject formatting-only hunks, unrelated files, lockfile changes the PR doesn't need, debug code, and commented-out dead code. Ask for follow-up work in a separate PR or an issue.
- **still-needed** (should fix): Ask whether each fork diff is still needed. Remove `@available` checks for macOS versions below `min_macos_version_supported` in [helpers.rb](../../../../packages/react-native/scripts/cocoapods/helpers.rb), and remove fork workarounds that upstream now covers.
- **base-platforms** (should fix): Don't add iOS or Android API surface to solve a macOS-only problem.

## Shared code

- Upstream lines, iOS-first guards, and diff tags: [fork.diff-tags](../../../../.agents/knowledge/fork/diff-tags.md).
- UIKit and AppKit types and shims: [apple.rctuikit](../../../../.agents/knowledge/apple/rctuikit.md).
- **ifdef-over-copy** (should fix): Prefer `#if` in the shared iOS file over a copied macOS file, so upstream changes to the iOS code keep reaching macOS at each merge. Put large macOS-only code in fork-owned paths.
- **fork-ci-only** (blocking): Change only the `microsoft-*` workflows and fork-owned actions. The other files in `.github/workflows` come from upstream and are guarded to run only in the upstream repository.

## Behavior

- **match-platform-contract** (should fix): Match iOS, web, and React Native behavior and event payloads unless a desktop convention requires a difference; ask for the reason in the PR. For a new desktop API, check React Native Windows and the W3C specs for an existing name first.
- **per-window** (blocking): Take appearance, backing scale, and coordinates from the view's window, not from the app, the key window, or the main screen. One app can show windows with different appearances.
- **no-main-thread-wait** (blocking): New code doesn't block on the main queue from another queue, for example with `RCTUnsafeExecuteOnMainQueueSync` or `dispatch_sync` to the main queue. Use main-queue setup, an initial value, or an asynchronous update.
- **fabric-parity** (should fix): Fabric matches Paper's behavior and event payloads, but doesn't import Paper code such as `RCTConvert`. Change a default in the feature flags or the owning component, not with scattered platform checks. Paper behavior fixes go to `*-stable` branches.
- **deprecate-first** (should fix): Before you remove or rename a public prop, export, or native API, check known consumers and deprecate it for one release.

## Tests and comments

- **no-native-unit-tests** (should fix): Don't add native unit tests, because CI doesn't run them; see [testing.rntester-macos](../../../../.agents/knowledge/testing/rntester-macos.md). Don't add tests for behavior that isn't specific to macOS. Prove UI behavior with an RNTester example and before-and-after screenshots or video.
- **code-comments** (should fix): A comment explains the code, or why the fork differs from upstream. Remove comments that narrate how the change was found, refer to a prompt or session, or restate the code. Keep short reasons and version thresholds.

## Pull request shape

- Titles, the body template, Changesets, and backport branches: [process.pull-requests](../../../../.agents/knowledge/process/pull-requests.md).
- **main-first** (blocking): A fix lands on `main` before any `*-stable` branch, then gets one backport PR per affected stable branch. Release-only changes are the exception.
- **upstream-picks** (should fix): A cherry-pick links the exact upstream commit or PR. Don't pick upstream commits into `main` ahead of the next merge unless the PR explains why they can't wait, such as a build break.
- **evidence** (should fix): The Test Plan lists each command with its result and says what didn't run. "CI should pass" is enough only for CI, dependency, and stable-sync PRs.

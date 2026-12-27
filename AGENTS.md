# React Native

A framework for building native applications using React.

<!-- [macOS -->

## React Native for macOS: read first

This is Microsoft's macOS fork of React Native. Keep changes merge-friendly, and open other files only when a table below sends you there. Where other guidance in this file conflicts with this section, this section wins.

### Fork rules

- **I1** Keep upstream merges clean: make the smallest change that works, and tag every macOS change in a shared file ([fork.diff-tags](.agents/knowledge/fork/diff-tags.md)).
- **I2** Respect path ownership. Never put fork content in upstream-owned files, such as `__docs__` folders or the shared lint configs ([fork.ownership](.agents/knowledge/fork/ownership.md)).
- **I3** Extend the iOS implementation with `TARGET_OS_OSX` guards and RCTUIKit types instead of copying files.
- **I4** `main` runs only the New Architecture, but the legacy (Paper) sources still compile. Keep them compiling, and make Paper behavior fixes on `*-stable` branches.
- **I5** Write PR titles as Conventional Commits. Add a Changeset only to PRs into `*-stable` ([process.pull-requests](.agents/knowledge/process/pull-requests.md)).
- **I6** Keep one home per fact and link to it instead of copying it. Change agent instructions and knowledge only through the `rnmacos-organize-knowledge` skill.
- **I7** Report each validation command you ran with its exact result, and list the checks you didn't run.

### Where macOS code lives

| Path | Contents |
| --- | --- |
| `packages/react-native` | The `react-native-macos` package, with macOS code inline in shared iOS files |
| `packages/react-native/ReactApple/Libraries/RCTUIKit` | UIKit and AppKit compatibility layer |
| `packages/rn-tester` | RNTester, including the `RNTester-macOS` scheme |
| `docsite/` | Fork docs: diff tags, versioning, backporting, releases |
| `.github/workflows/microsoft-*.yml` and `.ado/` | Fork CI |

### Load on demand

| When you are | Read |
| --- | --- |
| Changing a file that upstream also has | [fork.diff-tags](.agents/knowledge/fork/diff-tags.md), [fork.ownership](.agents/knowledge/fork/ownership.md) |
| Running builds, tests, linters, or formatters | [tooling.commands](.agents/knowledge/tooling/commands.md), [tooling.format-lint](.agents/knowledge/tooling/format-lint.md) |
| Building or running RNTester-macOS | [testing.rntester-macos](.agents/knowledge/testing/rntester-macos.md) |
| Changing macOS accessibility, focus, or Tab order | [a11y.appkit](.agents/knowledge/a11y/appkit.md), then the matching `a11y` topic in the [index](.agents/knowledge/index.md) |
| Writing a PR, Changeset, or backport | [process.pull-requests](.agents/knowledge/process/pull-requests.md) |
| Doing anything else | [Knowledge index](.agents/knowledge/index.md) |

### Skills

- [`rnmacos-organize-knowledge`](.agents/skills/rnmacos-organize-knowledge/SKILL.md): record, fix, move, or retire agent instructions and knowledge.
- [`rnmacos-review-pr`](.agents/skills/rnmacos-review-pr/SKILL.md): review a PR or local diff, including upstream merges and backports, against the fork's standards.

<!-- macOS] -->

## Repo structure

React Native is a monorepo: the `react-native` package, the packages published alongside it, and the apps and tooling used to develop them.

| Path | Contents |
| --- | --- |
| `packages/react-native/Libraries` | JavaScript source (Flow) — the legacy location, with code gradually moving to `src/private` |
| `packages/react-native/src/private` | JavaScript source (Flow) |
| `packages/react-native/ReactCommon` | Shared C++ — Fabric renderer, TurboModules, JSI, Yoga, `jsinspector-modern` |
| `packages/react-native/ReactAndroid` | Android runtime (Kotlin, Java, JNI) |
| `packages/react-native/{React,ReactApple}` | Apple runtime (Objective-C++, Swift) |
| `packages/rn-tester` | RNTester — test app showcasing each core component and API, plus a `Playground` scratch surface |
| `packages/*` | Other published packages — Metro config, Codegen, ESLint config, dev-middleware, React Native DevTools frontend |
| `private/*` | Unpublished — the `helloworld` sample app, the `react-native-fantom` test runner |
| `scripts/*` | Repository tooling — build, test, release, and CI scripts |

Architecture notes live in `__docs__` directories beside the code they describe, indexed by [`__docs__/README.md`](__docs__/README.md). Treat them as reference for the subsystem you are working in, not as required reading.

## Environment

- Yarn 4 with the pnpm linker, pinned via `packageManager`. Run commands from the repository root. <!-- [macOS] Upstream uses Yarn v1 -->
- JavaScript work — lint, type checks, Jest, Metro — needs only Node and Yarn, on any platform.
- Native builds need a platform toolchain: Xcode with CocoaPods or Swift Package Manager for iOS (macOS only), and the Android SDK and NDK with Gradle for Android. See [Building from source](https://reactnative.dev/contributing/how-to-build-from-source).

## Common commands

| Command | Purpose |
| --- | --- |
| `yarn test <path>` | Jest tests, found in `__tests__` directories and named `*-test.js` |
| `yarn fantom <path>` | [Fantom](private/react-native-fantom/__docs__/README.md) integration tests, named `*-itest.js` — builds a native tester on first run |
| `yarn lint` | ESLint (`--max-warnings 0`) |
| `yarn flow-check` | Flow |
| `yarn format` | Format JavaScript/TypeScript, C/C++/Objective-C/protobuf, Kotlin, Java, Python, and Swift sources |
| `yarn format-check` | Check all repository formatting without changing files |
| `yarn format-<language>` | Format one language: `javascript`, `cpp`, `kotlin`, `java`, `python`, or `swift` |
| `yarn format-check-<language>` | Check one language without changing files |

JavaScript CI is the `lint`, `test_js`, and `build_js_types` jobs in [`.github/workflows/test-all.yml`](.github/workflows/test-all.yml); Fantom and the native platforms have their own jobs.

Before adding or extending a JavaScript test, read [Fantom or Jest?](private/react-native-fantom/__docs__/README.md#fantom-or-jest) to choose the test runner.

The formatting command uses pinned npm packages for Kotlin and Java and installs pinned Ruff through Python. To format every language, install a JDK with Java 17 or newer, Python 3 with pip, and a Swift 6.3 or newer toolchain in addition to Node and Yarn. Each language wrapper checks its own requirements and prints installation guidance when something is missing; `yarn format` then skips that language and continues formatting the others. Swift formatting accepts either `swift-format` or `swift format` from the installed toolchain.

## Gotchas

- Metro cannot bundle until codegen is built once — `yarn --cwd packages/react-native-codegen build`. Without it, bundling fails with `Cannot find module '@react-native/codegen/lib/parsers/flow/parser'`. Every other package runs from source — `yarn build` is not needed for development (see [`scripts/build/README.md`](scripts/build/README.md)).

## Verification: Running RNTester

Needed only for changes that have to be seen running, such as user interface behavior.

`yarn start` serves [RNTester](packages/rn-tester/README.md) over Metro at `http://localhost:8081`; `yarn android` builds and installs it on Android. Check the bundler with `curl "http://localhost:8081/js/RNTesterApp.bundle?platform=ios&dev=true"`.

## Generated code

Never hand-edit generated output — change the source and regenerate. CI validates the committed snapshots.

- Native modules and components are declared by JavaScript specs (`Native*.js`, `*NativeComponent.js`); their native counterparts are generated at build time.
- Feature flags are declared in `packages/react-native/scripts/featureflags/ReactNativeFeatureFlags.config.js`; `yarn featureflags` regenerates the JavaScript, Java, and C++ accessors.
- JavaScript sources are typed with Flow, and the public API is exported from `packages/react-native/index.js`. TypeScript types are generated from those sources, and `packages/react-native/ReactNativeApi.d.ts` is a committed snapshot of that API — run `yarn build-types` to regenerate both whenever the public API changes, then `yarn test-generated-typescript` to type-check the result.
- The public native API is snapshotted as well: C++ under `scripts/cxx-api` (`yarn cxx-api-build`), and Android in `packages/react-native/ReactAndroid/api/ReactAndroid.api`.
- `CHANGELOG.md` is compiled at release time from pull request descriptions.

## Flow types for npm packages

`node_modules` is a `[declarations]` path in `.flowconfig`: Flow reads a package's own Flow types when it ships them (`metro` does), and otherwise the import is untyped, which `@flow strict` and `strict-local` files reject with `untyped-import`. A package used from Flow source for the first time needs a libdef in `flow-typed/npm/`, which overrides anything in `node_modules`:

- Name it `<package>_v<major>.x.x.js` for the major in `package.json`, under `@<scope>/` for a scoped package.
- Copy the shape of a neighbor: the license header, `@flow strict`, and `declare module '<package>' { … }` with `declare module.exports` or `declare export`. Declare only the surface the repo calls, typed as the package documents it, never `any`.
- Check with `yarn flow-check`, and drop the libdef with the last use of the package.

## Contributing guidelines

- Keep each change focused — no unrelated refactors, formatting, or dependency updates.
- Complete the pull request template — the motivation and the user-visible effect, and a [changelog entry](https://reactnative.dev/contributing/changelogs-in-pull-requests) with its category and type tags.
- In the test plan, give the exact commands you ran and their results, plus screenshots or a video for user-interface changes. Say which checks you could not run.

The full process is on [reactnative.dev](https://reactnative.dev/contributing/overview).

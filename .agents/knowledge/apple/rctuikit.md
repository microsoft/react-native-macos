---
id: apple.rctuikit
summary: When to use RCTPlatform aliases, RCTUI subclasses, or a new shim when native code must compile against both UIKit and AppKit.
kind: rules
status: active
load_when: Writing or reviewing native code that uses UIKit or AppKit types, or changing RCTUIKit
sources:
  - packages/react-native/ReactApple/Libraries/RCTUIKit/README.md
  - packages/react-native/ReactApple/Libraries/RCTUIKit/RCTUIView.h#RCTPlatformView
  - packages/react-native/ReactApple/Libraries/RCTUIKit/RCTUIKitCompat.h#RCTPlatformColor
  - https://github.com/microsoft/react-native-macos/pull/1525
  - https://github.com/microsoft/react-native-macos/pull/2620
  - https://github.com/microsoft/react-native-macos/pull/2783
  - https://github.com/microsoft/react-native-macos/pull/3056
verified: 2026-12-03
rules: [prefer-platform-alias, shim-not-call-site, keep-shims-generic]
related: [fork.diff-tags, fork.ownership]
---

<!-- @format -->

# RCTUIKit

Use when: native code must compile against both UIKit and AppKit. Not for: the meaning of each prefix; the [RCTUIKit README](../../../packages/react-native/ReactApple/Libraries/RCTUIKit/README.md) defines `RCTPlatform*` and `RCTUI*`.

## Rules

- **apple.rctuikit.prefer-platform-alias:** Use the `RCTPlatform*` alias, such as `RCTPlatformView` or `RCTPlatformColor`, unless the code calls UIKit-only API that only the `RCTUI*` subclass adds on macOS. Code can't assume that an arbitrary `NSView` is an `RCTUIView`.
- **apple.rctuikit.shim-not-call-site:** When the same UIKit/AppKit difference appears at more than one call site, add or fix a shim in RCTUIKit instead of repeating `#if TARGET_OS_OSX` blocks. Prefer `typedef`, `@compatibility_alias`, or `NS_ENUM` over `#define`. A fix in the shim reaches both Paper and Fabric.
- **apple.rctuikit.keep-shims-generic:** Keep RCTUIKit free of React, Paper, and feature-specific logic. Put a shim for a single feature next to that feature.

## Facts

- RCTUIKit is fork-owned, so its files need one diff tag near the top, not one per change. See [fork.diff-tags](../fork/diff-tags.md).
- RCTUIKit source files carry the Microsoft copyright header, not Meta's.
- `RCTUIColor` and `RCTPlatformColor` are both aliases for `UIColor` or `NSColor`. New code uses `RCTPlatformColor`.

## Pitfalls

- A shim that changes behavior on iOS is an upstream diff. On iOS, an `RCTUI*` name must resolve to the plain UIKit type.

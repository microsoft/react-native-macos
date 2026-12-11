# react-native-macos

## 0.83.2

### Patch Changes

- f6e834e: Fix macOS crashes when setting a shadow color or scroll indicator insets, and a layout direction compiler warning.
- a7036d2: <!-- [macOS] -->
  
  Fix misspelled `TARGET_OS_SX` guard in `BaseTouch.cpp` so macOS mouse button and modifier fields appear in touch debug descriptions.
- @react-native-macos/virtualized-lists@0.83.2

## 0.83.1

### Patch Changes

- 4d5d679: Release the macOS 0.83 patch containing the merged Fabric native props, safe-area, and accessibility fixes.
- 3e939cd: <!-- [macOS] -->
  
  Backport upstream Fabric native-props synchronization to prevent crashes when native props are updated while shadow nodes are cloned.
- dca11e7: <!-- [macOS] -->
  
  Fix a crash when typing a dead key, such as `´` on a Spanish keyboard layout, into a `TextInput` on the legacy architecture.
- 2776153: Fix macOS Fabric accessibility roles and states, keep read-only TextInputs focusable and selectable, honor disabled accessibility state, and give each Fabric TextInput a single Tab stop.
- d0f38cb: <!-- [macOS] -->
  
  Restore macOS native image test compilation and gzip test linkage.
- 55494b3: <!-- [macOS] -->
  
  Bridge AppKit safe-area changes to the UIKit-compatible view callback used by Fabric components.
  
  Initialize the generated Swift AppDelegate's stored properties before calling its superclass initializer.
- @react-native-macos/virtualized-lists@0.83.1

## 0.83.0

### Minor Changes

- Sync react-native-macos with React Native 0.83.10. This is the first `0.83` release of react-native-macos.

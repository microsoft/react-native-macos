/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#pragma once

#include <react/cxxstableapi/PrivateGuard.h>

#if defined(__APPLE__) // [macOS
#include <TargetConditionals.h>
#endif // macOS]

#include <react/featureflags/ReactNativeFeatureFlagsDefaults.h>

namespace facebook::react {

class ReactNativeFeatureFlagsOverridesOSSStable : public ReactNativeFeatureFlagsDefaults {
 public:
#if defined(__APPLE__) && TARGET_OS_OSX // [macOS
  bool enableImperativeFocus() override
  {
    return true;
  }
#endif // macOS]

  bool enableImmediateUpdateModeForScrollContentView() override
  {
    return true;
  }

  bool optimizedAnimatedPropUpdates() override
  {
    return true;
  }

  bool useNativeViewConfigsInBridgelessMode() override
  {
    return true;
  }

#if !(defined(__APPLE__) && TARGET_OS_OSX) // [macOS] Not enabled on macOS yet
  bool useSharedAnimatedBackend() override
  {
    return true;
  }
#endif // [macOS]
};
} // namespace facebook::react

/**
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 *
 * @flow strict-local
 * @format
 */

// [macOS]

import type {HostInstance} from '../../../src/private/types/HostInstance';
import type {
  FocusRequest,
  FocusRequestOptions,
  FocusResult,
} from '../../Types/CoreEventTypes';

import {
  supportsTextInputRequestFocus,
  supportsViewRequestFocus,
} from '../../../src/private/featureflags/DesktopFocusFeatureFlags';
import NativeDesktopFocus from '../../../src/private/specs_DEPRECATED/modules/NativeDesktopFocus';
import {findNodeHandle} from '../../ReactNative/RendererProxy';
import useMergeRefs from '../../Utilities/useMergeRefs';
import * as React from 'react';

const failures = new Set([
  'not-mounted',
  'not-ready',
  'not-focusable',
  'host-blocked',
  'unsupported',
  'cancelled',
  'superseded',
  'timed-out',
]);
let sequence = 0;

function decode(receipt: {...}): FocusResult {
  const {status, effect, state, reason} = receipt;
  if (
    (status === 'focused' &&
      (effect === 'none' || effect === 'changed' || effect === 'focused') &&
      state?.focused === true &&
      ['visible', 'hidden', 'unknown'].includes(state.visibility) &&
      (typeof state.windowActive === 'boolean' ||
        state.windowActive === 'unknown')) ||
    (status === 'refused' && (effect === 'none' || effect === 'changed')) ||
    (status === 'failed' && effect === 'none' && failures.has(reason))
  ) {
    // $FlowFixMe[incompatible-cast] - Validated the native discriminated union.
    return (receipt: FocusResult);
  }
  return {status: 'indeterminate', reason: 'invalid-result'};
}

export function requestDesktopFocus(
  tag: ?number,
  mount: string,
  options?: FocusRequestOptions,
  isMounted?: () => boolean,
): FocusRequest {
  const start = performance.now();
  if (
    options !== undefined &&
    (options === null || typeof options !== 'object' || Array.isArray(options))
  ) {
    throw new TypeError('requestFocus options must be an object');
  }
  const {focusVisible, preventScroll, timeoutMs = 1000} = options ?? {};
  if (
    (focusVisible !== undefined && typeof focusVisible !== 'boolean') ||
    (preventScroll !== undefined && typeof preventScroll !== 'boolean')
  ) {
    throw new TypeError('focusVisible and preventScroll must be booleans');
  }
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs <= 0) {
    throw new RangeError('timeoutMs must be a positive safe integer');
  }

  const id = String(++sequence);
  const native = NativeDesktopFocus;
  if (!native || tag == null) {
    return {
      id,
      cancel: () => {},
      result: Promise.resolve({
        status: 'failed',
        effect: 'none',
        reason: !native
          ? 'unsupported'
          : isMounted?.()
            ? 'not-ready'
            : 'not-mounted',
      }),
    };
  }
  let pending = true;
  let cancelled = false;
  const result = new Promise<FocusResult>(resolve => {
    const finish = (value: FocusResult) => {
      if (pending) {
        pending = false;
        clearTimeout(timer);
        resolve(value);
      }
    };
    // One second for receipt delivery, not extra permission to mutate.
    const timer = setTimeout(
      () =>
        finish({
          status: 'indeterminate',
          reason: 'acknowledgment-timeout',
        }),
      Math.min(timeoutMs + 1000, 0x7fffffff),
    );
    try {
      const sample = native.monotonicTime();
      const deadline = sample + timeoutMs - (performance.now() - start);
      native.request(tag, mount, id, deadline, preventScroll === true).then(
        receipt => {
          const value: FocusResult =
            receipt != null && typeof receipt === 'object'
              ? decode(receipt)
              : {status: 'indeterminate', reason: 'invalid-result'};
          finish(
            value.status === 'failed' &&
              value.reason === 'not-ready' &&
              isMounted?.() === false
              ? {...value, reason: 'not-mounted'}
              : value,
          );
        },
        () => finish({status: 'indeterminate', reason: 'transport-lost'}),
      );
    } catch {
      finish({status: 'indeterminate', reason: 'transport-lost'});
    }
  });
  return {
    id,
    result,
    cancel: () => {
      if (pending && !cancelled) {
        cancelled = true;
        try {
          native.cancel(id);
        } catch {
          // The original receipt may still arrive; its watchdog remains armed.
        }
      }
    },
  };
}

export function useDesktopFocusRef<T: HostInstance>(
  ref: ?React.RefSetter<T>,
  target: 'view' | 'textInput',
): {ref: ?React.RefSetter<T>, desktopFocusMount: ?string} {
  const mount = React.useId();
  const bind = React.useCallback(
    (instance: ?T) => {
      if (instance == null) {
        return;
      }
      let mounted = true;
      // $FlowFixMe[unsafe-object-assign] - Extend the existing public host ref.
      Object.assign(instance, {
        requestFocus: (options?: FocusRequestOptions) =>
          requestDesktopFocus(
            mounted ? findNodeHandle(instance) : null,
            mount,
            options,
            () => mounted,
          ),
      });
      return () => {
        mounted = false;
      };
    },
    [mount],
  );
  const merged = useMergeRefs(bind, ref);
  const supported =
    ref != null &&
    (target === 'view'
      ? supportsViewRequestFocus()
      : supportsTextInputRequestFocus());
  return supported
    ? {ref: merged, desktopFocusMount: mount}
    : {ref, desktopFocusMount: undefined};
}

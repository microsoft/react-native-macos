/**
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 *
 * @flow strict
 * @format
 */

import type {TurboModule} from '../../../../Libraries/TurboModule/RCTExport';
import type {UnsafeObject} from '../../../../Libraries/Types/CodegenTypes';

import * as TurboModuleRegistry from '../../../../Libraries/TurboModule/TurboModuleRegistry';

export interface Spec extends TurboModule {
  +getConstants: () => {
    supportsDesktopFocusEvent: boolean,
    supportsViewRequestFocus: boolean,
    supportsTextInputRequestFocus: boolean,
  };
  +monotonicTime: () => number;
  +request: (
    tag: number,
    mount: string,
    id: string,
    deadline: number,
    hideCue: boolean,
    preventScroll: boolean,
  ) => Promise<UnsafeObject>;
  +cancel: (id: string) => void;
}

export default TurboModuleRegistry.get<Spec>('DesktopFocus');

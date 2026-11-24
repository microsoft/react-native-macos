/**
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @flow strict-local
 * @format
 */

// [macOS]

import type {HandledKeyEvent} from '../Types/CoreEventTypes';

import * as React from 'react';
import {useSyncExternalStore} from 'react';

/**
 * Keys that FlatList handles when `enableSelectionOnKeyPress` is set. The new
 * architecture matches a key whatever its modifiers, but the old one matches
 * only the exact modifiers listed, so Option+ArrowUp and Option+ArrowDown are
 * listed as well.
 */
export const SELECTION_KEY_DOWN_EVENTS: $ReadOnlyArray<HandledKeyEvent> = [
  {key: 'ArrowUp'},
  {key: 'ArrowUp', altKey: true},
  {key: 'ArrowDown'},
  {key: 'ArrowDown', altKey: true},
  {key: 'Home'},
  {key: 'End'},
  {key: 'Enter'},
];

export type SelectionKey = $ReadOnly<{
  key: string,
  altKey: boolean,
  ctrlKey: boolean,
  metaKey: boolean,
  shiftKey: boolean,
  ...
}>;

export type SelectionKeyAction =
  | {type: 'select', index: number}
  | {type: 'enter', index: number}
  | {type: 'scrollToStart'}
  | {type: 'scrollToEnd'};

/**
 * Returns the index that `index` becomes when the list has `itemCount` rows:
 * -1 (no selection) when it is out of range.
 */
export function clampSelection(index: ?number, itemCount: number): number {
  if (index == null || index < 0 || index >= itemCount) {
    return -1;
  }
  return Math.floor(index);
}

/**
 * Maps a key press to a selection action. `visuallyReversed` is true for a
 * vertical inverted list, where the first row is at the bottom, so the arrow,
 * Home and End keys follow what's on screen.
 */
export function getSelectionKeyAction(
  event: SelectionKey,
  selectedIndex: number,
  itemCount: number,
  visuallyReversed: boolean,
): ?SelectionKeyAction {
  if (event.ctrlKey || event.metaKey || event.shiftKey) {
    return null;
  }
  let key = event.key;
  if (visuallyReversed) {
    switch (key) {
      case 'ArrowUp':
        key = 'ArrowDown';
        break;
      case 'ArrowDown':
        key = 'ArrowUp';
        break;
      case 'Home':
        key = 'End';
        break;
      case 'End':
        key = 'Home';
        break;
    }
  }
  switch (key) {
    case 'ArrowUp':
      if (itemCount === 0) {
        return null;
      }
      return {
        type: 'select',
        index: event.altKey ? 0 : Math.max(0, selectedIndex - 1),
      };
    case 'ArrowDown':
      if (itemCount === 0) {
        return null;
      }
      return {
        type: 'select',
        index: event.altKey
          ? itemCount - 1
          : Math.min(itemCount - 1, selectedIndex + 1),
      };
    case 'Enter':
      return selectedIndex >= 0 && selectedIndex < itemCount
        ? {type: 'enter', index: selectedIndex}
        : null;
    case 'Home':
      return {type: 'scrollToStart'};
    case 'End':
      return {type: 'scrollToEnd'};
    default:
      return null;
  }
}

/**
 * Returns the scroll offset that brings a row fully into view, or null when it
 * is already in view. A row taller than the viewport is aligned to its start.
 */
export function getOffsetToShowRow(
  row: $ReadOnly<{offset: number, length: number, ...}>,
  viewport: $ReadOnly<{offset: number, visibleLength: number}>,
  contentLength: number,
): ?number {
  const rowEnd = row.offset + row.length;
  const viewportEnd = viewport.offset + viewport.visibleLength;
  let target;
  if (row.offset < viewport.offset || row.length > viewport.visibleLength) {
    target = row.offset;
  } else if (rowEnd > viewportEnd) {
    target = rowEnd - viewport.visibleLength;
  } else {
    return null;
  }
  const maxOffset =
    contentLength > 0
      ? Math.max(0, contentLength - viewport.visibleLength)
      : Infinity;
  target = Math.min(Math.max(0, target), maxOffset);
  return target === viewport.offset ? null : target;
}

/**
 * Holds the selected row outside React state, so a change re-renders only the
 * rows whose selection changed rather than every rendered row.
 */
export class ListSelectionStore {
  _selectedIndex: number;
  _listeners: Set<() => void> = new Set();

  constructor(selectedIndex: number) {
    this._selectedIndex = selectedIndex;
  }

  get: () => number = () => this._selectedIndex;

  set(selectedIndex: number): void {
    if (selectedIndex === this._selectedIndex) {
      return;
    }
    this._selectedIndex = selectedIndex;
    this._listeners.forEach(listener => listener());
  }

  subscribe: (listener: () => void) => () => void = listener => {
    this._listeners.add(listener);
    return () => {
      this._listeners.delete(listener);
    };
  };
}

/**
 * Renders one row with whether it is selected, and re-renders only when that
 * changes.
 */
export function ListSelectionRow({
  store,
  index,
  render,
}: $ReadOnly<{
  store: ListSelectionStore,
  index: number,
  render: (isSelected: boolean) => React.Node,
}>): React.Node {
  const isSelected = useSyncExternalStore(
    store.subscribe,
    () => store.get() === index,
  );
  return render(isSelected);
}

/**
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @flow
 * @format
 */

// [macOS]

'use strict';

const ScrollView = require('../../Components/ScrollView/ScrollView').default;
const FlatList = require('../FlatList').default;
const {
  ListSelectionStore,
  clampSelection,
  getOffsetToShowRow,
  getSelectionKeyAction,
} = require('../ListSelection');
const {create} = require('@react-native/jest-preset/jest/renderer');
const React = require('react');
const {createRef} = require('react');
const {act} = require('react-test-renderer');

function key(
  name: string,
  modifiers: {altKey?: boolean, metaKey?: boolean, shiftKey?: boolean} = {},
) {
  return {
    key: name,
    altKey: modifiers.altKey ?? false,
    ctrlKey: false,
    metaKey: modifiers.metaKey ?? false,
    shiftKey: modifiers.shiftKey ?? false,
  };
}

function createKeyEvent(
  name: string,
  modifiers: {altKey?: boolean, metaKey?: boolean, shiftKey?: boolean} = {},
): any {
  let defaultPrevented = false;
  return {
    isDefaultPrevented: () => defaultPrevented,
    nativeEvent: key(name, modifiers),
    preventDefault: () => {
      defaultPrevented = true;
    },
  };
}

const DATA = [{key: 'i1'}, {key: 'i2'}, {key: 'i3'}];

function selectedRows(component: any): Array<boolean> {
  return component.root
    .findAllByType('item')
    .map(item => item.props.isSelected);
}

describe('getSelectionKeyAction', () => {
  it('moves the selection with the arrow keys', () => {
    expect(getSelectionKeyAction(key('ArrowDown'), -1, 3, false)).toEqual({
      type: 'select',
      index: 0,
    });
    expect(getSelectionKeyAction(key('ArrowDown'), 1, 3, false)).toEqual({
      type: 'select',
      index: 2,
    });
    expect(getSelectionKeyAction(key('ArrowDown'), 2, 3, false)).toEqual({
      type: 'select',
      index: 2,
    });
    expect(getSelectionKeyAction(key('ArrowUp'), -1, 3, false)).toEqual({
      type: 'select',
      index: 0,
    });
    expect(getSelectionKeyAction(key('ArrowUp'), 0, 3, false)).toEqual({
      type: 'select',
      index: 0,
    });
  });

  it('selects the first and last rows with Option', () => {
    expect(
      getSelectionKeyAction(key('ArrowUp', {altKey: true}), 2, 3, false),
    ).toEqual({type: 'select', index: 0});
    expect(
      getSelectionKeyAction(key('ArrowDown', {altKey: true}), 0, 3, false),
    ).toEqual({type: 'select', index: 2});
  });

  it('follows the screen in a vertical inverted list', () => {
    expect(getSelectionKeyAction(key('ArrowUp'), 0, 3, true)).toEqual({
      type: 'select',
      index: 1,
    });
    expect(getSelectionKeyAction(key('ArrowDown'), 1, 3, true)).toEqual({
      type: 'select',
      index: 0,
    });
    expect(getSelectionKeyAction(key('Home'), 0, 3, true)).toEqual({
      type: 'scrollToEnd',
    });
    expect(getSelectionKeyAction(key('End'), 0, 3, true)).toEqual({
      type: 'scrollToStart',
    });
  });

  it('handles Enter, Home and End', () => {
    expect(getSelectionKeyAction(key('Enter'), 1, 3, false)).toEqual({
      type: 'enter',
      index: 1,
    });
    expect(getSelectionKeyAction(key('Enter'), -1, 3, false)).toBe(null);
    expect(getSelectionKeyAction(key('Home'), 1, 3, false)).toEqual({
      type: 'scrollToStart',
    });
    expect(getSelectionKeyAction(key('End'), 1, 3, false)).toEqual({
      type: 'scrollToEnd',
    });
  });

  it('ignores keys with Command, Control or Shift, and empty lists', () => {
    expect(
      getSelectionKeyAction(key('ArrowDown', {metaKey: true}), 0, 3, false),
    ).toBe(null);
    expect(
      getSelectionKeyAction(key('ArrowDown', {shiftKey: true}), 0, 3, false),
    ).toBe(null);
    expect(getSelectionKeyAction(key('ArrowDown'), -1, 0, false)).toBe(null);
    expect(getSelectionKeyAction(key('a'), 0, 3, false)).toBe(null);
  });
});

describe('clampSelection', () => {
  it('returns -1 for an index outside the rows', () => {
    expect(clampSelection(null, 3)).toBe(-1);
    expect(clampSelection(-5, 3)).toBe(-1);
    expect(clampSelection(3, 3)).toBe(-1);
    expect(clampSelection(2, 3)).toBe(2);
  });
});

describe('getOffsetToShowRow', () => {
  const viewport = {offset: 100, visibleLength: 50};

  it('returns null for a row in view', () => {
    expect(getOffsetToShowRow({offset: 110, length: 20}, viewport, 500)).toBe(
      null,
    );
  });

  it('aligns a row above the viewport to the start', () => {
    expect(getOffsetToShowRow({offset: 90, length: 20}, viewport, 500)).toBe(
      90,
    );
  });

  it('aligns a row below the viewport to the end', () => {
    expect(getOffsetToShowRow({offset: 140, length: 20}, viewport, 500)).toBe(
      110,
    );
  });

  it('aligns a row taller than the viewport to the start', () => {
    expect(getOffsetToShowRow({offset: 140, length: 80}, viewport, 500)).toBe(
      140,
    );
  });

  it('stays inside the content', () => {
    expect(
      getOffsetToShowRow(
        {offset: 0, length: 20},
        {offset: 10, visibleLength: 50},
        500,
      ),
    ).toBe(0);
    expect(
      getOffsetToShowRow(
        {offset: 480, length: 40},
        {offset: 400, visibleLength: 50},
        500,
      ),
    ).toBe(450);
  });
});

describe('ListSelectionStore', () => {
  it('notifies subscribers only when the selection changes', () => {
    const store = new ListSelectionStore(-1);
    const listener = jest.fn();
    const unsubscribe = store.subscribe(listener);
    store.set(1);
    store.set(1);
    expect(store.get()).toBe(1);
    expect(listener).toHaveBeenCalledTimes(1);
    unsubscribe();
    store.set(2);
    expect(listener).toHaveBeenCalledTimes(1);
  });
});

describe('FlatList keyboard selection', () => {
  it('selects rows with the keyboard', async () => {
    const onSelectionChanged = jest.fn();
    const onSelectionEntered = jest.fn();
    const component = await create(
      <FlatList
        data={DATA}
        enableSelectionOnKeyPress={true}
        initialSelectedIndex={0}
        onSelectionChanged={onSelectionChanged}
        onSelectionEntered={onSelectionEntered}
        renderItem={({isSelected, item}) => (
          <item isSelected={isSelected} value={item.key} />
        )}
      />,
    );
    expect(selectedRows(component)).toEqual([true, false, false]);

    const scrollView = component.root.findByType(ScrollView);
    expect(scrollView.props.focusable).toBe(true);
    expect(scrollView.props.keyDownEvents).toContainEqual({key: 'Enter'});

    await act(async () => {
      scrollView.props.onKeyDown(createKeyEvent('ArrowDown'));
    });
    expect(selectedRows(component)).toEqual([false, true, false]);
    expect(onSelectionChanged).toHaveBeenLastCalledWith({
      item: {key: 'i2'},
      newSelection: 1,
      previousSelection: 0,
    });

    await act(async () => {
      scrollView.props.onKeyDown(createKeyEvent('ArrowDown', {altKey: true}));
    });
    expect(selectedRows(component)).toEqual([false, false, true]);

    scrollView.props.onKeyDown(createKeyEvent('Enter'));
    expect(onSelectionEntered).toHaveBeenCalledWith({key: 'i3'});
  });

  it('re-renders only the rows whose selection changed', async () => {
    const renderItem = jest.fn(({isSelected, item}) => (
      <item isSelected={isSelected} value={item.key} />
    ));
    const component = await create(
      <FlatList
        data={DATA}
        enableSelectionOnKeyPress={true}
        initialSelectedIndex={0}
        renderItem={renderItem}
      />,
    );
    renderItem.mockClear();

    await act(async () => {
      component.root
        .findByType(ScrollView)
        .props.onKeyDown(createKeyEvent('ArrowDown'));
    });

    expect(renderItem.mock.calls.map(([info]) => info.index).sort()).toEqual([
      0, 1,
    ]);
  });

  it('passes no isSelected when selection is off', async () => {
    const renderItem = jest.fn(({item}) => <item value={item.key} />);
    const component = await create(
      <FlatList data={DATA} renderItem={renderItem} />,
    );
    expect(renderItem.mock.calls[0][0]).not.toHaveProperty('isSelected');
    const scrollView = component.root.findByType(ScrollView);
    expect(scrollView.props.keyDownEvents).toBe(undefined);
    expect(scrollView.props.enableSelectionOnKeyPress).toBe(undefined);
  });

  it('lets the app prevent keyboard selection', async () => {
    const onKeyDown = jest.fn(event => event.preventDefault());
    const onSelectionChanged = jest.fn();
    const component = await create(
      <FlatList
        data={DATA}
        enableSelectionOnKeyPress={true}
        onKeyDown={onKeyDown}
        onSelectionChanged={onSelectionChanged}
        renderItem={({item}) => <item value={item.key} />}
      />,
    );
    component.root
      .findByType(ScrollView)
      .props.onKeyDown(createKeyEvent('ArrowDown'));
    expect(onKeyDown).toHaveBeenCalledTimes(1);
    expect(onSelectionChanged).not.toHaveBeenCalled();
  });

  it('clears the selection with -1 and ignores other indexes outside the data', async () => {
    const listRef = createRef<React.ElementRef<typeof FlatList>>();
    const onSelectionChanged = jest.fn();
    const warn = jest.spyOn(console, 'warn').mockImplementation(() => {});
    const component = await create(
      <FlatList
        data={DATA}
        enableSelectionOnKeyPress={true}
        initialSelectedIndex={1}
        onSelectionChanged={onSelectionChanged}
        ref={listRef}
        renderItem={({isSelected, item}) => (
          <item isSelected={isSelected} value={item.key} />
        )}
      />,
    );

    await act(async () => {
      listRef.current?.selectRowAtIndex(5);
    });
    expect(warn).toHaveBeenCalledTimes(1);
    expect(selectedRows(component)).toEqual([false, true, false]);

    await act(async () => {
      listRef.current?.selectRowAtIndex(-1);
    });
    expect(selectedRows(component)).toEqual([false, false, false]);
    expect(onSelectionChanged).toHaveBeenLastCalledWith({
      item: null,
      newSelection: -1,
      previousSelection: 1,
    });
    warn.mockRestore();
  });

  it('ignores an initialSelectedIndex outside the data', async () => {
    const component = await create(
      <FlatList
        data={DATA}
        enableSelectionOnKeyPress={true}
        initialSelectedIndex={10}
        renderItem={({isSelected, item}) => (
          <item isSelected={isSelected} value={item.key} />
        )}
      />,
    );
    expect(selectedRows(component)).toEqual([false, false, false]);

    await act(async () => {
      component.root
        .findByType(ScrollView)
        .props.onKeyDown(createKeyEvent('ArrowUp'));
    });
    expect(selectedRows(component)).toEqual([true, false, false]);
  });

  it('moves the selection inside the data when the data shrinks', async () => {
    const onSelectionChanged = jest.fn();
    const renderItem = ({isSelected, item}: any) => (
      <item isSelected={isSelected} value={item.key} />
    );
    const component = await create(
      <FlatList
        data={DATA}
        enableSelectionOnKeyPress={true}
        initialSelectedIndex={2}
        onSelectionChanged={onSelectionChanged}
        renderItem={renderItem}
      />,
    );
    await act(async () => {
      component.update(
        <FlatList
          data={DATA.slice(0, 1)}
          enableSelectionOnKeyPress={true}
          initialSelectedIndex={2}
          onSelectionChanged={onSelectionChanged}
          renderItem={renderItem}
        />,
      );
    });
    expect(selectedRows(component)).toEqual([true]);
    expect(onSelectionChanged).toHaveBeenLastCalledWith({
      item: {key: 'i1'},
      newSelection: 0,
      previousSelection: 2,
    });
  });

  it('follows the screen in a vertical inverted list', async () => {
    const component = await create(
      <FlatList
        data={DATA}
        enableSelectionOnKeyPress={true}
        initialSelectedIndex={0}
        inverted={true}
        renderItem={({isSelected, item}) => (
          <item isSelected={isSelected} value={item.key} />
        )}
      />,
    );
    await act(async () => {
      component.root
        .findByType(ScrollView)
        .props.onKeyDown(createKeyEvent('ArrowUp'));
    });
    expect(selectedRows(component)).toEqual([false, true, false]);
  });

  it('scrolls the selected row into view', async () => {
    const listRef = createRef<React.ElementRef<typeof FlatList>>();
    const data = Array.from({length: 10}, (_, i) => ({key: `i${i}`}));
    const component = await create(
      <FlatList
        data={data}
        enableSelectionOnKeyPress={true}
        getItemLayout={(_, index) => ({index, length: 10, offset: index * 10})}
        ref={listRef}
        renderItem={({item}) => <item value={item.key} />}
      />,
    );
    const scrollView = component.root.findByType(ScrollView);
    const list = listRef.current;
    if (list == null) {
      throw new Error('FlatList ref was not set');
    }
    const scrollToOffset = jest.spyOn(list, 'scrollToOffset');
    // $FlowFixMe[prop-missing] Reach the VirtualizedList that FlatList renders.
    const virtualizedList = list._listRef;
    const scrollToVirtualizedOffset = jest.spyOn(
      virtualizedList,
      'scrollToOffset',
    );

    await act(async () => {
      scrollView.props.onLayout({
        nativeEvent: {layout: {height: 20, width: 100, x: 0, y: 0}},
      });
      scrollView.props.onContentSizeChange(100, 100);
      list.selectRowAtIndex(1);
    });
    expect(scrollToVirtualizedOffset).not.toHaveBeenCalled();

    await act(async () => {
      list.selectRowAtIndex(3);
    });
    expect(scrollToVirtualizedOffset).toHaveBeenLastCalledWith({offset: 20});

    await act(async () => {
      scrollView.props.onKeyDown(createKeyEvent('Home'));
    });
    expect(scrollToOffset).toHaveBeenLastCalledWith({
      animated: true,
      offset: 0,
    });
  });
});

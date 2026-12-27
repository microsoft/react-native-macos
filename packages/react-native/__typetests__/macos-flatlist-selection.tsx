/**
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @format
 */

// [macOS]

import * as React from 'react';
import {
  FlatList,
  FlatListProps,
  FlatListRenderItemInfo,
  ListRenderItem,
  Text,
  VirtualizedListProps,
} from 'react-native';

const listRenderItem: ListRenderItem<string> = ({item}) => <Text>{item}</Text>;

function SelectableList(): React.ReactElement {
  const ref = React.useRef<FlatList<string>>(null);
  return (
    <FlatList
      ref={ref}
      data={['a', 'b']}
      enableSelectionOnKeyPress={true}
      initialSelectedIndex={0}
      onSelectionChanged={({previousSelection, newSelection, item}) => {
        ref.current?.selectRowAtIndex(newSelection);
        console.log(previousSelection, item);
      }}
      onSelectionEntered={item => console.log(item)}
      renderItem={({item, isSelected}: FlatListRenderItemInfo<string>) => (
        <Text>{isSelected === true ? `${item} (selected)` : item}</Text>
      )}
    />
  );
}

// Existing code that renders with ListRenderItem keeps compiling.
const plainList = <FlatList data={['a']} renderItem={listRenderItem} />;

// FlatList props still pass to VirtualizedList.
function toVirtualizedListProps(
  props: FlatListProps<string>,
): VirtualizedListProps<string> {
  return props;
}

export {SelectableList, plainList, toVirtualizedListProps};

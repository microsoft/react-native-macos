/**
 * Copyright (c) Microsoft Corporation.
 * Licensed under the MIT license found in the LICENSE file in the root directory.
 *
 * @flow strict-local
 * @format
 */

// [macOS]

import type {RNTesterModule} from '../../types/RNTesterTypes';
import type {FocusResult} from 'react-native';

import * as React from 'react';
import {
  Button,
  DesktopFocusFeatureFlags,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';

function describeResult(result: FocusResult): string {
  return result.status === 'failed' || result.status === 'indeterminate'
    ? `${result.status}: ${result.reason}`
    : `${result.status}: ${result.effect}`;
}

component MountRequest(report: (message: string) => void) {
  const inputRef = React.useRef<React.ElementRef<typeof TextInput> | null>(
    null,
  );

  React.useLayoutEffect(() => {
    const request = inputRef.current?.requestFocus?.();
    let active = true;
    request?.result.then(result => {
      if (active) {
        report(describeResult(result));
      }
    });
    return () => {
      active = false;
      request?.cancel();
    };
  }, [report]);

  return <TextInput ref={inputRef} placeholder="Newly mounted editor" />;
}

component DesktopFocusExample() {
  const anchor = React.useRef<React.ElementRef<typeof View> | null>(null);
  const input = React.useRef<React.ElementRef<typeof TextInput> | null>(null);
  const scroll = React.useRef<React.ElementRef<typeof ScrollView> | null>(null);
  const [mount, setMount] = React.useState(0);
  const [mountResult, setMountResult] = React.useState('not requested');
  const [clickResult, setClickResult] = React.useState('not requested');
  const [state, setState] = React.useState('waiting for native state');
  const [offset, setOffset] = React.useState(0);

  if (
    !DesktopFocusFeatureFlags.supportsDesktopFocusEvent() ||
    !DesktopFocusFeatureFlags.supportsTextInputRequestFocus() ||
    !DesktopFocusFeatureFlags.supportsViewRequestFocus()
  ) {
    return <Text>This build does not support desktop focus.</Text>;
  }

  const request = (preventScroll: boolean) => {
    input.current?.requestFocus?.({preventScroll}).result.then(result => {
      setClickResult(describeResult(result));
    });
  };

  return (
    <View style={styles.example}>
      <Button
        title="Mount editor and request focus"
        onPress={() => setMount(previous => previous + 1)}
      />
      {mount > 0 && <MountRequest key={mount} report={setMountResult} />}
      <Text accessible={true}>Mount request: {mountResult}</Text>
      <Button
        title="Reset focus and scroll"
        onPress={() => {
          anchor.current?.requestFocus?.().result.then(() => {
            scroll.current?.scrollTo({y: 0, animated: false});
            setClickResult('not requested');
          });
        }}
      />
      <View ref={anchor} focusable={true}>
        <Text>Visible focus target</Text>
      </View>
      <Button
        title="Focus offscreen input without scrolling"
        onPress={() => request(true)}
      />
      <Button
        title="Focus offscreen input with normal scrolling"
        onPress={() => request(false)}
      />
      <Text accessible={true}>Click request: {clickResult}</Text>
      <Text accessible={true}>Offscreen input: {state}</Text>
      <Text accessible={true}>Scroll offset: {offset}</Text>
      <ScrollView
        ref={scroll}
        style={styles.scroller}
        scrollEventThrottle={16}
        onScroll={event => {
          setOffset(Math.round(event.nativeEvent.contentOffset.y));
        }}>
        <View style={styles.spacer} />
        <TextInput
          ref={input}
          placeholder="Offscreen editor"
          style={styles.input}
          onDesktopFocusChange={({nativeEvent: {desktopFocus}}) => {
            const {focused, visibility, windowActive} = desktopFocus;
            setState(
              `focused=${String(focused)}, cue=${visibility}, windowActive=${String(windowActive)}`,
            );
          }}
        />
      </ScrollView>
    </View>
  );
}

const styles = StyleSheet.create({
  example: {gap: 8, padding: 8},
  scroller: {height: 120, borderWidth: 1, borderColor: '#888'},
  spacer: {height: 360},
  input: {height: 30, padding: 4},
});

const example: RNTesterModule = {
  title: 'Desktop Focus',
  description: 'Inspect confirmed focus, window state, and scroll behavior.',
  examples: [
    {
      title: 'Desktop focus requests',
      description:
        'Mount an editor, then compare the offscreen requests. Reset between requests. Switch away and back to verify window state changes without moving focus.',
      render: DesktopFocusExample,
    },
  ],
};

export default example;

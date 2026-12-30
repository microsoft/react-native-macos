/**
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 *
 * @flow strict
 * @format
 */

import type {ExceptionData} from '../../Core/NativeExceptionsManager';
import type {LogBoxLogData} from './LogBoxLog';
import type {Stack} from './LogBoxSymbolication';

import parseErrorStack from '../../Core/Devtools/parseErrorStack';
import UTFSequence from '../../UTFSequence';
import stringifySafe from '../../Utilities/stringifySafe';
import ansiRegex from 'ansi-regex';

const ANSI_REGEX = ansiRegex().source;

const RE_TRANSFORM_ERROR = /^TransformError /;
const RE_COMPONENT_STACK_LINE = /\n {4}at/;

// https://github.com/babel/babel/blob/33dbb85e9e9fe36915273080ecc42aee62ed0ade/packages/babel-code-frame/src/index.ts#L183-L184
const RE_BABEL_CODE_FRAME_MARKER_PATTERN = new RegExp(
  [
    // Beginning of a line (per 'm' flag)
    '^',
    // Optional ANSI escapes for colors
    `(?:${ANSI_REGEX})*`,
    // Marker
    '>',
    // Optional ANSI escapes for colors
    `(?:${ANSI_REGEX})*`,
    // Left padding for line number
    ' +',
    // Line number
    '[0-9]+',
    // Gutter
    ' \\|',
  ].join(''),
  'm',
);

export type ExtendedExceptionData = ExceptionData & {
  isComponentError: boolean,
  ...
};
export type Category = string;
export type CodeFrame = Readonly<{
  content: string,
  location: ?{
    row: number,
    column: number,
    ...
  },
  fileName: string,

  // TODO: When React switched to using call stack frames,
  // we gained the ability to use the collapse flag, but
  // it is not integrated into the LogBox UI.
  collapse?: boolean,
}>;
export type Message = Readonly<{
  content: string,
  substitutions: ReadonlyArray<
    Readonly<{
      length: number,
      offset: number,
    }>,
  >,
}>;

const SUBSTITUTION = UTFSequence.BOM + '%s';

export function parseInterpolation(args: ReadonlyArray<unknown>): Readonly<{
  category: Category,
  message: Message,
}> {
  const categoryParts = [];
  const contentParts = [];
  const substitutionOffsets = [];

  const remaining = [...args];
  if (typeof remaining[0] === 'string') {
    const formatString = String(remaining.shift());
    const formatStringParts = formatString.split('%s');
    const substitutionCount = formatStringParts.length - 1;
    const substitutions = remaining.splice(0, substitutionCount);

    let categoryString = '';
    let contentString = '';

    let substitutionIndex = 0;
    for (const formatStringPart of formatStringParts) {
      categoryString += formatStringPart;
      contentString += formatStringPart;

      if (substitutionIndex < substitutionCount) {
        if (substitutionIndex < substitutions.length) {
          // Don't stringify a string type.
          // It adds quotation mark wrappers around the string,
          // which causes the LogBox to look odd.
          const substitution =
            typeof substitutions[substitutionIndex] === 'string'
              ? substitutions[substitutionIndex]
              : stringifySafe(substitutions[substitutionIndex]);
          substitutionOffsets.push({
            length: substitution.length,
            offset: contentString.length,
          });

          categoryString += SUBSTITUTION;
          contentString += substitution;
        } else {
          substitutionOffsets.push({
            length: 2,
            offset: contentString.length,
          });

          categoryString += '%s';
          contentString += '%s';
        }

        substitutionIndex++;
      }
    }

    categoryParts.push(categoryString);
    contentParts.push(contentString);
  }

  const remainingArgs = remaining.map(arg => {
    // Don't stringify a string type.
    // It adds quotation mark wrappers around the string,
    // which causes the LogBox to look odd.
    return typeof arg === 'string' ? arg : stringifySafe(arg);
  });
  categoryParts.push(...remainingArgs);
  contentParts.push(...remainingArgs);

  return {
    category: categoryParts.join(' '),
    message: {
      content: contentParts.join(' '),
      substitutions: substitutionOffsets,
    },
  };
}

function isComponentStack(consoleArgument: string) {
  // Component stacks are formatted as call stack frames:
  // - Hermes format: "    at Component (/path/to/file.js:1:2)"
  // - JSC format: "Component@/path/to/file.js:1:2"
  // [macOS
  const stackFrameStart = consoleArgument.indexOf('@');
  return (
    RE_COMPONENT_STACK_LINE.test(consoleArgument) ||
    (stackFrameStart !== -1 &&
      consoleArgument.indexOf('\n', stackFrameStart + 1) !== -1)
  );
  // macOS]
}

// [macOS Parse with linear scans, because backtracking regexes can hang on long messages.
function parseErrorWithLocation(
  message: string,
  prefixes: ReadonlyArray<string>,
  splitFromEnd: boolean,
): ?[string, string, string, string, string] {
  const prefix = prefixes.find(candidate => message.startsWith(candidate));
  if (prefix == null) {
    return null;
  }

  const codeFrameStart = message.indexOf('\n\n', prefix.length);
  if (codeFrameStart === -1) {
    return null;
  }

  const header = message.slice(prefix.length, codeFrameStart);
  if (!header.endsWith(')')) {
    return null;
  }

  const locationStart = header.lastIndexOf(' (');
  if (locationStart === -1) {
    return null;
  }

  const location = header.slice(locationStart + 2, -1);
  const locationSeparator = location.indexOf(':');
  if (locationSeparator === -1) {
    return null;
  }

  const row = location.slice(0, locationSeparator);
  const column = location.slice(locationSeparator + 1);
  if (!/^\d+$/.test(row) || !/^\d+$/.test(column)) {
    return null;
  }

  const body = header.slice(0, locationStart);
  const fieldSeparator = splitFromEnd
    ? body.lastIndexOf(': ')
    : body.indexOf(': ');
  if (fieldSeparator === -1) {
    return null;
  }

  return [
    body.slice(0, fieldSeparator),
    body.slice(fieldSeparator + 2),
    row,
    column,
    message.slice(codeFrameStart + 2),
  ];
}

function isPlainCodeFrameLine(line: string): boolean {
  if (
    line.length < 4 ||
    (line[0] !== ' ' && line[0] !== '>') ||
    (line[1] !== ' ' && line[1] !== '>')
  ) {
    return false;
  }

  const gutter = line.indexOf('|', 2);
  if (gutter <= 3 || line[gutter - 1] !== ' ') {
    return false;
  }

  for (let index = 2; index < gutter - 1; index++) {
    const code = line.charCodeAt(index);
    if (line[index] !== ' ' && (code < 48 || code > 57)) {
      return false;
    }
  }

  return true;
}

function parseBabelCodeFrameError(message: string): ?[string, string, string] {
  let lineStart = message.indexOf('\n');
  let codeFrameStart = -1;

  while (lineStart !== -1) {
    lineStart++;
    const lineEnd = message.indexOf('\n', lineStart);
    const line = message.slice(
      lineStart,
      lineEnd === -1 ? message.length : lineEnd,
    );
    if (line.startsWith('\u001b') || isPlainCodeFrameLine(line)) {
      codeFrameStart = lineStart;
      break;
    }
    lineStart = lineEnd;
  }

  if (codeFrameStart === -1) {
    return null;
  }

  const headerAndContent = message.slice(0, codeFrameStart - 1);
  const firstLineEnd = headerAndContent.indexOf('\n');
  const firstLine = headerAndContent.slice(
    0,
    firstLineEnd === -1 ? headerAndContent.length : firstLineEnd,
  );
  const pathMarker = firstLine.lastIndexOf(' /');
  if (pathMarker === -1) {
    return null;
  }

  const pathStart = pathMarker + 1;
  const pathEnd = firstLine.indexOf(': ', pathStart);
  if (pathEnd === -1) {
    return null;
  }

  return [
    firstLine.slice(pathStart, pathEnd),
    headerAndContent.slice(pathEnd + 2),
    message.slice(codeFrameStart),
  ];
}
// macOS]

export function parseComponentStack(message: string): {
  stack: Stack,
} {
  const stack = parseErrorStack(message);
  return {
    stack: stack ?? [],
  };
}

export function parseLogBoxException(
  error: ExtendedExceptionData,
): LogBoxLogData {
  const message =
    error.originalMessage != null ? error.originalMessage : 'Unknown';

  const metroInternalError = parseErrorWithLocation(
    message,
    ['InternalError Metro has encountered an error: '],
    true,
  ); // [macOS]
  if (metroInternalError) {
    const [content, fileName, row, column, codeFrame] = metroInternalError; // [macOS]

    return {
      level: 'fatal',
      type: 'Metro Error',
      stack: [],
      isComponentError: false,
      componentStack: [],
      codeFrame: {
        fileName,
        location: {
          row: parseInt(row, 10),
          column: parseInt(column, 10),
        },
        content: codeFrame,
      },
      message: {
        content,
        substitutions: [],
      },
      category: `${fileName}-${row}-${column}`,
      extraData: error.extraData,
    };
  }

  const babelTransformError = parseErrorWithLocation(
    message,
    [
      'TransformError SyntaxError: ',
      'TransformError ReferenceError: ',
      'SyntaxError: ',
      'ReferenceError: ',
    ],
    false,
  ); // [macOS]
  if (babelTransformError) {
    // Transform errors are thrown from inside the Babel transformer.
    const [fileName, content, row, column, codeFrame] = babelTransformError; // [macOS]

    return {
      level: 'syntax',
      stack: [],
      isComponentError: false,
      componentStack: [],
      codeFrame: {
        fileName,
        location: {
          row: parseInt(row, 10),
          column: parseInt(column, 10),
        },
        content: codeFrame,
      },
      message: {
        content,
        substitutions: [],
      },
      category: `${fileName}-${row}-${column}`,
      extraData: error.extraData,
    };
  }

  // Perform a cheap match first before trying to parse the full message, which
  // can get expensive for arbitrary input.
  if (RE_BABEL_CODE_FRAME_MARKER_PATTERN.test(message)) {
    const babelCodeFrameError = parseBabelCodeFrameError(message); // [macOS]

    if (babelCodeFrameError) {
      // Codeframe errors are thrown from any use of buildCodeFrameError.
      const [fileName, content, codeFrame] = babelCodeFrameError; // [macOS]
      return {
        level: 'syntax',
        stack: [],
        isComponentError: false,
        componentStack: [],
        codeFrame: {
          fileName,
          location: null, // We are not given the location.
          content: codeFrame,
        },
        message: {
          content,
          substitutions: [],
        },
        category: `${fileName}-${1}-${1}`,
        extraData: error.extraData,
      };
    }
  }

  if (message.match(RE_TRANSFORM_ERROR)) {
    return {
      level: 'syntax',
      stack: error.stack,
      isComponentError: error.isComponentError,
      componentStack: [],
      message: {
        content: message,
        substitutions: [],
      },
      category: message,
      extraData: error.extraData,
    };
  }

  const componentStack = error.componentStack;
  if (error.isFatal || error.isComponentError) {
    if (componentStack != null) {
      const {stack} = parseComponentStack(componentStack);
      return {
        level: 'fatal',
        stack: error.stack,
        isComponentError: error.isComponentError,
        componentStack: stack,
        extraData: error.extraData,
        ...parseInterpolation([message]),
      };
    } else {
      return {
        level: 'fatal',
        stack: error.stack,
        isComponentError: error.isComponentError,
        componentStack: [],
        extraData: error.extraData,
        ...parseInterpolation([message]),
      };
    }
  }

  if (componentStack != null) {
    // It is possible that console errors have a componentStack.
    const {stack} = parseComponentStack(componentStack);
    return {
      level: 'error',
      stack: error.stack,
      isComponentError: error.isComponentError,
      componentStack: stack,
      extraData: error.extraData,
      ...parseInterpolation([message]),
    };
  }

  // Most `console.error` calls won't have a componentStack. We parse them like
  // regular logs which have the component stack buried in the message.
  return {
    level: 'error',
    stack: error.stack,
    isComponentError: error.isComponentError,
    extraData: error.extraData,
    ...parseLogBoxLog([message]),
  };
}

export function withoutANSIColorStyles(message: unknown): unknown {
  if (typeof message !== 'string') {
    return message;
  }

  return message.replace(
    // eslint-disable-next-line no-control-regex
    /[\u001b\u009b][[()#;?]*(?:[0-9]{1,4}(?:;[0-9]{0,4})*)?[0-9A-ORZcf-nqry=><]/g,
    '',
  );
}

export function parseLogBoxLog(args: ReadonlyArray<unknown>): {
  componentStack: Stack,
  category: Category,
  message: Message,
} {
  const message = withoutANSIColorStyles(args[0]);
  let argsWithoutComponentStack: Array<unknown> = [];
  let componentStack: Stack = [];

  // Extract component stack from warnings like "Some warning%s".
  if (
    typeof message === 'string' &&
    message.slice(-2) === '%s' &&
    args.length > 0
  ) {
    const lastArg = args[args.length - 1];
    if (typeof lastArg === 'string' && isComponentStack(lastArg)) {
      argsWithoutComponentStack = args.slice(0, -1);
      argsWithoutComponentStack[0] = message.slice(0, -2);
      const {stack} = parseComponentStack(lastArg);
      componentStack = stack;
    }
  }

  if (componentStack.length === 0 && argsWithoutComponentStack.length === 0) {
    // Try finding the component stack elsewhere.
    for (const arg of args) {
      if (typeof arg === 'string' && isComponentStack(arg)) {
        // Strip out any messages before the component stack.
        let messageEndIndex = arg.search(RE_COMPONENT_STACK_LINE);
        if (messageEndIndex < 0) {
          // Handle JSC component stacks.
          messageEndIndex = arg.search(/\n/);
        }
        if (messageEndIndex > 0) {
          argsWithoutComponentStack.push(arg.slice(0, messageEndIndex));
        }

        const {stack} = parseComponentStack(arg);
        componentStack = stack;
      } else {
        argsWithoutComponentStack.push(arg);
      }
    }
  }

  return {
    ...parseInterpolation(argsWithoutComponentStack),
    componentStack,
  };
}

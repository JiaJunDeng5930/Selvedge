import { boundary } from './model-boundary.mjs';
import { JsonNumber } from './lossless-json.mjs';
export { JsonNumber, numberFromJsonToken, parseJson, stringifyJson } from './lossless-json.mjs';

/** Decode bounded wire integers by their mathematical value, without rounding. */
export function safeInteger(value) {
  const lexeme = value instanceof JsonNumber ? value.source
    : typeof value === 'number' ? Object.is(value, -0) ? '-0' : String(value)
    : undefined;
  if (lexeme === undefined) return undefined;
  const decoded = boundary('control.remote.safe_integer', lexeme);
  return decoded === null ? undefined : Number(decoded);
}

/** Domain naturals use canonical decimal tokens; unlike wire integers their lexical contract is strict. */
export function naturalKey(value) {
  const token = value instanceof JsonNumber ? value.source : typeof value === 'number' && Number.isSafeInteger(value) ? String(value) : '';
  if (!/^(0|[1-9]\d*)$/.test(token)) throw new TypeError('Expected a canonical domain natural');
  return token;
}

export const sameNatural = (left, right) => naturalKey(left) === naturalKey(right);


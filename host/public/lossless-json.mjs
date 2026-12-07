/** Lossless JSON at the shared value boundary. Numeric lexemes survive the extraction boundary. */
export class JsonNumber {
  constructor(source) {
    this.source = source;
  }

  toJSON() { return JSON.rawJSON(this.source); }
}

const asJsonNumber = source => new JsonNumber(source);
function losslessNumber(value, source, noncanonicalNumber) {
  return JSON.stringify(value) === source ? value : noncanonicalNumber(source);
}

export function numberFromJsonToken(source) {
  return losslessNumber(Number(source), source, asJsonNumber);
}

export function parseJson(text, noncanonicalNumber = asJsonNumber) {
  return JSON.parse(text, (_key, value, context) => {
    return typeof value === 'number' ? losslessNumber(value, context.source, noncanonicalNumber) : value;
  });
}

export function stringifyJson(value) {
  return JSON.stringify(value, (_key, item) => {
    if (typeof item === 'bigint') return JSON.rawJSON(item.toString());
    if (Object.is(item, -0)) return JSON.rawJSON('-0');
    // DEFENSE: Native numerical observations such as resource usage can be non-finite; JSON must not silently turn them into null.
    if (typeof item === 'number' && !Number.isFinite(item)) throw new TypeError('Non-finite JSON number');
    return item;
  });
}

export function numberText(value) {
  if (value instanceof JsonNumber) return value.source;
  if (typeof value === 'bigint') return value.toString();
  if (typeof value === 'number') {
    // DEFENSE: Native observations can be non-finite, which has no domain JSON representation.
    if (!Number.isFinite(value)) throw new TypeError('Non-finite JSON number');
    return Object.is(value, -0) ? '-0' : String(value);
  }
  return undefined;
}

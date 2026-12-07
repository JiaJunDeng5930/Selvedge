import { callStructured, createDispatch, createRpc, createAudioSession, createAudioTransport,
  createRemoteTransport, createRemoteConnector, createRemotePairing, createLocalResource, createCloudResource,
  createHostStream, createProviderStream, prepareProviderEffect as prepareNativeProviderEffect } from './generated/host-model.mjs';
import { JsonNumber, numberFromJsonToken, parseJson, stringifyJson } from './json-tokens.mjs';

export function unwrapResult(envelope) {
  if (envelope.ok) return envelope.value;
  const constructors = { TypeError, RangeError, SyntaxError, Error };
  const ErrorType = constructors[envelope.code] ?? Error;
  const error = new ErrorType(envelope.error);
  if (!Object.hasOwn(constructors, envelope.code)) error.code = envelope.code;
  throw error;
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
const cachedOperations = new Set(['config.configuration_head', 'config.context_transport']);
const lastResults = new Map();

export function invoke(entry, operation, source) {
  if (entry !== callStructured || !cachedOperations.has(operation))
    return unwrapResult(entry(operation, source, numberText, numberFromJsonToken));
  const input = stringifyJson(source);
  const previous = lastResults.get(operation);
  // Only complete immutable input/output text is retained; callers receive a fresh parsed value.
  if (previous?.input === input) return unwrapResult(parseJson(previous.output));
  const envelope = entry(operation, source, numberText, numberFromJsonToken);
  const value = unwrapResult(envelope);
  lastResults.set(operation, { input, output: stringifyJson(envelope) });
  return value;
}
export const boundary = (operation, source) => invoke(callStructured, operation, source);

export function prepareProviderEffect(effect) {
  const prepared = prepareNativeProviderEffect(numberText, numberFromJsonToken, effect);
  return {
    support: profile => unwrapResult(prepared.support(profile ?? null)),
    request: (profile, realtime) => unwrapResult(prepared.request(profile, realtime ?? null)),
    measure: profile => unwrapResult(prepared.measure(profile)),
    echo: () => unwrapResult(prepared.echo()),
  };
}

function openController(create, ...input) {
  const { step, activation } = create(numberText, numberFromJsonToken, ...input);
  return { call: (operation, source = null) => unwrapResult(step(operation, source)), activation };
}

export const dispatchController = () => openController(createDispatch).call;
export const rpcController = () => openController(createRpc).call;
export const audioSession = input => openController(createAudioSession, input).call;
export const audioTransport = input => openController(createAudioTransport, input);

export const remoteTransport = () => openController(createRemoteTransport).call;
export const remoteConnector = () => openController(createRemoteConnector).call;
export const remotePairing = () => openController(createRemotePairing).call;
export const localResource = input => openController(createLocalResource, input);
export const cloudResource = input => openController(createCloudResource, input);
export const hostStreamController = () => openController(createHostStream).call;
export const providerStream = input => openController(createProviderStream, input).call;

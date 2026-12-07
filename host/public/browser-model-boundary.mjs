import { callStructured as browserCall, publishBrowserDocument } from './generated/browser-model.mjs';
import { callStructured as interactionCall, prepareInteraction, rebaseInteraction, preparedInteractionCall,
  publishNativeDocument, publishNativeRegion, publishNativeStream } from './generated/interaction-model.mjs';
import { invoke, unwrapResult } from './model-boundary.mjs';
import { numberFromJsonToken, numberText } from './lossless-json.mjs';
import { programObservation } from './program-updates.mjs';

export const browser = (operation, source) => invoke(browserCall, operation, source);
export const presentBrowserDocument = (operation, source, ops) =>
  publishBrowserDocument(operation, source, numberText, numberFromJsonToken, ops);

const preparedOperations = new Set(['step', 'stream_deltas', 'accepts_element', 'update_session', 'restore_update_session']);
const nativePresentations = { document: publishNativeDocument, region: publishNativeRegion, stream: publishNativeStream };
let prepared = null;
const observations = new WeakMap();
function observe(world) {
  if (world === null || !world?.tasks?.slots) return world;
  let observation = observations.get(world);
  if (observation === undefined) {
    observation = programObservation(world);
    observations.set(world, observation);
  }
  return observation;
}

export function presentNative(mode, state, world, environment, generation, ops) {
  const token = prepareSnapshot(state, world, environment);
  if (token === null) return null;
  const output = nativePresentations[mode]({ generation }, token, numberText, numberFromJsonToken, ops);
  if (output?.token) output.commit = () => { prepared = { state, world, environment, token: output.token }; };
  return output;
}

function prepareSnapshot(state, world, environment) {
  // The app replaces state, world and physical environment snapshots as whole values.
  // Installed world objects are immutable. Keep their identity across the native
  // boundary so unchanged task records keep their admitted representation.
  // Publication receipts and native inputs vary independently of those snapshots.
  if (prepared && prepared.state === state) {
    return prepared.world === world && prepared.environment === environment
      ? prepared.token : rebaseInteraction({ environment }, observe(world), prepared.token, numberText);
  }
  return prepareInteraction({ state, environment }, observe(world), numberText);
}

export function interaction(operation, source = null) {
  if (!preparedOperations.has(operation)) return invoke(interactionCall, operation, source);
  const { state, world, environment, ...request } = source ?? {};
  const token = prepareSnapshot(state, world, environment);
  // DEFENSE: An invalid snapshot needs the canonical error for the requested operation.
  if (token === null) return invoke(interactionCall, operation, { ...source, world: observe(world) });
  const [envelope, nextToken] = preparedInteractionCall(operation, request, token, numberText, numberFromJsonToken);
  const value = unwrapResult(envelope);
  const current = operation === 'restore_update_session' ? value
    : operation === 'step' || operation === 'stream_deltas' ? value?.state ?? state : state;
  prepared = { state: current, world, environment, token: nextToken };
  return value;
}

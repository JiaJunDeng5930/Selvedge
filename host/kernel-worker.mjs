import { parentPort } from 'node:worker_threads';
import * as model from '../.build/kernel-model.mjs';
import { parseJson, numberText } from './public/lossless-json.mjs';

let world = model.initial();
let candidate;
const publicationDetails = new Map();
parentPort.on('message', ({ input, operation, committed }) => {
  try {
    // The journal serializes requests and sends the acknowledgement only after SQLite commits.
    if (committed) {
      world = candidate.world;
      if (candidate.programUpdateDetails !== null)
        publicationDetails.set(committed.sequence, candidate.programUpdateDetails);
      publicationDetails.delete(committed.expired);
      candidate = undefined;
    }
    if (operation === 'loadState' || operation === 'validateState') {
      // DEFENSE: A different durable schema cannot be decoded as this world's records.
      if (input !== null && input.schema !== model.persistenceSchema) throw new Error('Unsupported Selvedge stored state schema');
      const restored = input === null ? model.initial() : model.restoreState(String(input.sequence), input.shared,
        input.tasks, input.titles, input.entities, input.contracts, input.receipts);
      // DEFENSE: A truncated or invalid stored record cannot initialize the Worker.
      if (restored === null) throw new Error('Invalid Selvedge stored state');
      if (operation === 'validateState') parentPort.postMessage({ observationText: 'null' });
      else {
        world = restored;
        parentPort.postMessage({
          programText: model.observeOutline(world),
          ...(input === null ? { storage: { schema: model.persistenceSchema, shared: model.initialShared() } } : {}),
        });
      }
      return;
    }
    if (operation === 'observeProgram') {
      parentPort.postMessage(model.observe(world));
      return;
    }
    if (operation === 'observeUpdateDetails') {
      const visible = input.visible === null ? null : new Set(input.visible);
      const updates = input.sequences.map(sequence => publicationDetails.get(sequence)?.(world, visible) ?? []);
      parentPort.postMessage({ updateDetails: updates });
      return;
    }
    let decoded;
    try {
      // The journal has encoded the private frame. External command frames are already size-checked.
      decoded = model.decodeInput(parseJson(input), numberText);
    // DEFENSE: A serialized callback can contain text or nesting rejected by native domain admission.
    } catch (error) {
      if (!(error instanceof TypeError || error instanceof RangeError)) throw error;
      parentPort.postMessage({ inputError: { name: error.name, message: error.message } });
      return;
    }
    if (operation === 'observeHistory' || operation === 'observePreviewMessages') {
      const observation = operation === 'observeHistory' ? model.observeHistory : model.observePreviewMessages;
      parentPort.postMessage({ observationText: observation(decoded, world) });
      return;
    }
    const output = operation === 'assess' ? model.assess(decoded, world) : model.packet(decoded, world);
    if (operation === 'assess') {
      parentPort.postMessage({ text: output.envelope });
      return;
    }
    const receipt = { text: output.envelope, reconcileRemote: output.reconcileRemote, storage: output.storage };
    if (output.storage === null) parentPort.postMessage(receipt);
    else {
      candidate = { world: output.world, programUpdateDetails: output.programUpdateDetails };
      parentPort.postMessage({ ...receipt, programUpdate: output.programUpdate });
    }
  // DEFENSE: Extracted transitions can throw OCaml exception arrays; they must be failures even without a JavaScript message.
  } catch (error) {
    parentPort.postMessage({ error: error instanceof Error ? error.message : String(error) });
  }
});

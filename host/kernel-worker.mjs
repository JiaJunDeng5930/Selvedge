import { parentPort } from 'node:worker_threads';
import * as model from '../.build/kernel-model.mjs';

let world = model.initial();
let candidate;
parentPort.on('message', ({ input, operation, committed }) => {
  try {
    // The journal serializes requests and sends the acknowledgement only after SQLite commits.
    if (committed) {
      world = candidate;
      candidate = undefined;
    }
    if (operation === 'loadState') {
      // DEFENSE: A different durable schema cannot be decoded as this world's records.
      if (input !== null && input.schema !== model.persistenceSchema) throw new Error('Unsupported Selvedge stored state schema');
      const restored = input === null ? model.initial() : model.restoreState(String(input.sequence), input.shared,
        input.tasks, input.titles, input.entities);
      // DEFENSE: A truncated or invalid stored record cannot initialize the Worker.
      if (restored === null) throw new Error('Invalid Selvedge stored state');
      world = restored;
      parentPort.postMessage({
        programText: model.observe(world),
        ...(input === null ? { storage: { schema: model.persistenceSchema, shared: model.initialShared() } } : {}),
      });
      return;
    }
    const output = operation === 'assess' ? model.assess(input, world) : model.packet(input, world);
    if (output.inputError) {
      parentPort.postMessage({ inputError: output.inputError });
      return;
    }
    if (operation === 'assess') {
      parentPort.postMessage({ text: output.envelope });
      return;
    }
    const receipt = { text: output.envelope, reconcileRemote: output.reconcileRemote, storage: output.storage };
    if (output.storage === null) parentPort.postMessage(receipt);
    else {
      const programUpdate = model.observePatch(world, output.world, output.changedTasks);
      candidate = output.world;
      parentPort.postMessage({ ...receipt, programUpdate });
    }
  // DEFENSE: Extracted transitions can throw OCaml exception arrays; they must be failures even without a JavaScript message.
  } catch (error) {
    parentPort.postMessage({ error: error instanceof Error ? error.message : String(error) });
  }
});

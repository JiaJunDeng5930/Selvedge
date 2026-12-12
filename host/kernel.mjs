import { Worker } from 'node:worker_threads';
import { encodeInput, parseJson } from './codec.mjs';

class KernelInputError extends TypeError {}
class KernelInputRangeError extends RangeError {}
const inputErrors = { TypeError: KernelInputError, RangeError: KernelInputRangeError };
export const isKernelInputRejection = error => error instanceof KernelInputError || error instanceof KernelInputRangeError;

/** The Journal's private conversation with the extracted Rocq program worker. */
export class Kernel {
  #worker;
  #pending;
  #failure;
  #closing = false;
  #committed;

  constructor() {
    this.#worker = new Worker(new URL('./kernel-worker.mjs', import.meta.url));
    this.#worker.on('message', message => {
      // DEFENSE: A response can arrive after timeout or journal failure retired this Worker.
      if (this.#failure) return;
      const pending = this.#pending;
      // DEFENSE: An extracted transition can throw instead of producing a complete candidate.
      if (Object.hasOwn(message, 'error')) { this.#fail(new Error(message.error)); return; }
      this.#pending = undefined;
      clearTimeout(pending.timer);
      if (message.inputError) {
        const ErrorType = inputErrors[message.inputError.name];
        pending.reject(new ErrorType(message.inputError.message));
        return;
      }
      try {
        const { text, programText, programUpdate, reconcileRemote, storage, observationText, updateDetails } = message;
        if (observationText !== undefined) pending.resolve(parseJson(observationText));
        else if (updateDetails !== undefined) {
          pending.resolve(updateDetails.map(rows => rows.map(({ id, contextText, toolsText, appendedText }) => ({ id,
            ...(contextText !== undefined && { context: parseJson(contextText) }),
            ...(toolsText !== undefined && { tools: parseJson(toolsText) }),
            ...(appendedText !== undefined && { appended: parseJson(appendedText) }),
          }))));
        } else if (programText !== undefined) {
          const program = parseJson(programText);
          if (message.toolCatalogs !== undefined) {
            const catalogs = message.toolCatalogs.map(catalog => parseJson(catalog));
            program.tasks.forEach((task, index) => { task.tools = catalogs[message.taskToolCatalogs[index]]; });
          }
          pending.resolve({ program, storage });
        } else {
          const value = parseJson(text);
          if (reconcileRemote) value.reconcileRemote = true;
          const update = programUpdate === undefined ? undefined : {
            shared: parseJson(programUpdate.shared),
            projects: programUpdate.projects.map(({ id, text }) => ({ id, value: parseJson(text) })),
            cards: programUpdate.cards.map(({ id, text }) => ({ id, value: parseJson(text) })),
            workflowInstances: programUpdate.workflowInstances.map(({ id, text }) => ({ id, value: parseJson(text) })),
            works: programUpdate.works.map(({ id, text }) => ({ id, value: parseJson(text) })),
            workflowDefinitions: programUpdate.workflowDefinitions.map(({ id, text }) => ({ id, value: parseJson(text) })),
            compactionTasks: programUpdate.compactionTasks.map(({ id, text }) => ({ id, value: parseJson(text) })),
            tasks: programUpdate.tasks.map(({ id, text }) => ({ id, value: parseJson(text), appended: [] })),
            references: programUpdate.references.map(({ id, text }) => ({ id, value: parseJson(text) })),
          };
          pending.resolve({ value, storage, programUpdate: update });
        }
      // DEFENSE: An invalid Worker result cannot be used to commit a candidate.
      } catch (error) { pending.reject(error); this.#fail(error); }
    });
    this.#worker.on('error', error => this.#fail(error));
    this.#worker.once('exit', code => {
      // DEFENSE: OS/runtime Worker termination outside close leaves the current world unavailable.
      if (!this.#closing) this.#fail(new Error(`Rocq worker exited (${code})`));
    });
  }

  async initialize() {
    const { value } = await this.request({ kind: 'command', command: { op: 'describe' } });
    const description = value.reply.result;
    this.maximum = description.limits.frame_bytes;
    return description;
  }

  #fail(error) {
    // DEFENSE: Worker error, exit and timeout can report the same failure; settle the pending request once.
    if (this.#failure) return;
    this.#failure = error;
    const pending = this.#pending;
    this.#pending = undefined;
    if (pending) { clearTimeout(pending.timer); pending.reject(error); }
    void this.#worker.terminate();
  }

  request(input) {
    const text = encodeInput(input, this.maximum);
    return this.#submit(text);
  }

  loadState(state) {
    // DEFENSE: Reopening a large on-disk workspace can exceed the live command deadline.
    return this.#submit(state, 'loadState', 120_000);
  }

  validateState(state) {
    return this.#submit(state, 'validateState', 120_000);
  }

  observeProgram() { return this.#submit(null, 'observeProgram', 120_000); }

  observeUpdateDetails(sequences, visible) { return this.#submit({ sequences, visible }, 'observeUpdateDetails', 120_000); }

  observeHistory(request) {
    return this.#submit(encodeInput(request), 'observeHistory', request.limit === null ? 120_000 : 30_000);
  }

  observePreviewMessages(hits) { return this.#submit(encodeInput(hits), 'observePreviewMessages'); }

  assess(candidate) {
    return this.#submit(encodeInput(candidate, this.maximum), 'assess');
  }

  acknowledgeCommit(sequence, expired) { this.#committed = { sequence, expired }; }

  #submit(input, operation = 'packet', timeout = 30_000) {
    return new Promise((resolve, reject) => {
      // DEFENSE: The Worker can exit while idle, before the next journal request observes its failure.
      if (this.#failure) throw this.#failure;
      // DEFENSE: A stalled Worker must not hold an HTTP command or journal reopen indefinitely.
      const timer = setTimeout(() => this.#fail(new Error('Kernel transition timed out')), timeout);
      // Journal owns request serialization through the complete SQLite transaction.
      this.#pending = { resolve, reject, timer };
      this.#worker.postMessage({ input, operation, committed: this.#committed });
      this.#committed = undefined;
    });
  }

  abort(reason) { this.#fail(reason); }

  close() {
    this.#closing = true;
    return this.#worker.terminate();
  }
}

import { spawn } from 'node:child_process';
import { EventEmitter } from 'node:events';
import { parseJson, stringifyJson } from './codec.mjs';
import { killGroup } from './process.mjs';
import { rpcController } from './public/model-boundary.mjs';

/** Bounded, language-neutral transport. It has no agent or extension policy. */
export class StdioRpc extends EventEmitter {
  #child;
  #step = rpcController();
  #pending = new Map();
  #parts = [];
  #bytes = 0;
  #failure;
  #closePromise;
  #materializations = new Set();

  #decide(operation, observation = {}) {
    return this.#step(operation, {
      label: this.label, name: this.name,
      ...observation,
    });
  }

  #takeRequest(id) {
    const request = this.#pending.get(id);
    this.#pending.delete(id);
    return request;
  }

  get available() { return this.#decide('rpc.available'); }

  constructor(name, config, limits, { label, timeoutMs }) {
    super();
    Object.assign(this, { name, config, limits, label, timeoutMs: config.timeout_ms ?? timeoutMs });
    this.#child = spawn(config.command, config.args ?? [], {
      cwd: config.cwd ?? process.cwd(), env: { ...process.env, ...config.env }, detached: true, stdio: ['pipe', 'pipe', 'ignore'],
    });
    this.#child.stdout.on('data', chunk => this.#read(chunk));
    this.#child.on('error', error => this.#fail(error));
    this.#child.stdin.on('error', error => this.#fail(error));
    this.closed = new Promise(resolve => {
      this.#child.once('exit', () => killGroup(this.#child));
      this.#child.once('close', (code, signal) => {
        // DEFENSE: Bun emits an undefined close signal when spawn fails (for example ENOENT); observe the absent signal as null.
        const decision = this.#decide('rpc.exit', { code, signal: signal ?? null });
        // DEFENSE: A plugin/MCP process can exit before pending replies arrive; reject those requests and withdraw its routes.
        if (decision.action === 'fail') this.#fail(new Error(decision.error));
        resolve();
      });
    });
  }

  #fail(error) {
    const decision = this.#decide('rpc.lifecycle', { event: 'failure' });
    // DEFENSE: One process failure can raise stdin, child-error and close events; retire its requests only once.
    if (decision.action === 'ignore') return;
    const retiring = decision.retired.map(id => this.#takeRequest(id));
    this.#failure = error;
    for (const pending of retiring) { pending.materialization?.controller.abort(error); pending.reject(error); }
    killGroup(this.#child);
    this.emit('unavailable', error);
  }

  #write(value) {
    const text = stringifyJson(value);
    let decision;
    try {
      decision = this.#decide('rpc.write', {
        bytes: Buffer.byteLength(text),
        queuedBytes: this.#child.stdin.writableLength, frameLimit: this.limits.frame_bytes,
      });
    } catch (error) {
      // DEFENSE: An external request payload can exceed the RPC frame budget; expose the transport's range rejection as RangeError.
      if (error.code === 'range') throw new RangeError(error.message);
      throw error;
    }
    // DEFENSE: An earlier pipe/process error may have retired this connection before a queued callback attempts a write.
    if (decision.action === 'external_failure') throw this.#failure;
    this.#child.stdin.write(`${text}\n`, error => {
      // DEFENSE: The child can close stdin after the write was queued; fail pending requests instead of leaving them unresolved.
      if (error) this.#fail(error);
    });
  }

  notify(method, params) {
    this.#write(this.#decide('rpc.notification', { method, params }).message);
  }

  #read(chunk) {
    let offset = 0;
    while (offset < chunk.length) {
      const newline = chunk.indexOf(10, offset);
      const end = newline < 0 ? chunk.length : newline;
      const piece = chunk.subarray(offset, end);
      this.#parts.push(piece);
      this.#bytes += piece.length;
      try { this.#decide('rpc.frame', { bytes: this.#bytes, frameLimit: this.limits.frame_bytes }); }
      // DEFENSE: A peer can emit an oversized or unterminated line; stop reading before buffering beyond the frame budget.
      catch (error) { this.#fail(error); return; }
      if (newline < 0) return;
      try {
        const text = new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(this.#parts, this.#bytes));
        this.#parts = [];
        this.#bytes = 0;
        this.#message(parseJson(text));
      // DEFENSE: Peer stdout can contain malformed UTF-8, JSON or JSON-RPC; retire this transport rather than accept an uncorrelated result.
      } catch (error) { this.#fail(error); return; }
      offset = newline + 1;
    }
  }

  #message(message) {
    this.#interpret(this.#decide('rpc.message', { message }));
  }

  #materialize(id, value, pending) {
    const work = { controller: new AbortController(), promise: undefined };
    pending.materialization = work;
    // Install the admitted operation before its asynchronous interpreter starts.
    work.promise = Promise.resolve().then(() => pending.prepareIncoming(value, { signal: work.controller.signal }))
      .then(result => this.#interpret(this.#decide('rpc.prepared', { id, ok: true, value: result })),
        error => this.#interpret(this.#decide('rpc.prepared', { id, ok: false, error: String(error?.message ?? error).toWellFormed() })))
      .catch(error => this.#fail(error)).finally(() => this.#materializations.delete(work));
    this.#materializations.add(work);
  }

  #interpret(decision) {
    const execute = {
      ignore: () => {},
      notify: () => this.emit('notification', decision.message),
      write: () => this.#write(decision.message),
      prepare: () => {
        const pending = this.#pending.get(decision.id);
        this.#materialize(decision.id, decision.value, pending);
      },
      resolve: () => this.#takeRequest(decision.id).resolve(decision.value),
      reject: () => this.#takeRequest(decision.id).reject(new Error(decision.error)),
    };
    execute[decision.action]();
  }

  request(method, params, { signal, timeoutMs = this.timeoutMs, prepareIncoming } = {}) {
    let decision;
    try { decision = this.#decide('rpc.request', { method, params,
      aborted: signal?.aborted ?? false, preparable: Boolean(prepareIncoming),
      working: this.#materializations.size }); }
    // DEFENSE: Queue pressure, exhausted request identities or a closed process can reject a new RPC call; report it through the request promise.
    catch (error) { return Promise.reject(error); }
    // DEFENSE: The task may have been cancelled or the process may have failed before this RPC starts.
    if (decision.action === 'abort') signal.throwIfAborted();
    if (decision.action === 'external_failure') return Promise.reject(this.#failure);
    const id = decision.id;
    return new Promise((resolve, reject) => {
      const finish = callback => value => {
        clearTimeout(timer);
        signal?.removeEventListener('abort', cancel);
        callback(value);
      };
      const retire = reason => {
        const retirement = this.#decide('rpc.retire', {
          id, reason, timeoutMs, externalReason: signal?.reason !== undefined && signal?.reason !== null,
        });
        if (retirement.action === 'ignore') return;
        const pending = this.#takeRequest(retirement.id);
        pending.materialization?.controller.abort(signal?.reason ?? new Error(retirement.error));
        try { this.#write(retirement.message); }
        // DEFENSE: A full or failed pipe can prevent the cancellation notification; withdraw the connection and keep the request's cancellation/timeout result.
        catch (error) { this.#fail(error); }
        pending.reject(retirement.externalReason ? signal.reason : new Error(retirement.error));
      };
      const cancel = () => retire('cancel');
      const timer = setTimeout(() => retire('timeout'), timeoutMs);
      this.#pending.set(id, { prepareIncoming, resolve: finish(resolve), reject: finish(reject) });
      signal?.addEventListener('abort', cancel, { once: true });
      try { this.#write(decision.message); }
      // DEFENSE: A request larger than the frame/pipe budget must retire its allocated promise and reject the caller.
      catch (error) {
        const retirement = this.#decide('rpc.finish', { id });
        this.#takeRequest(retirement.id).reject(error);
      }
    });
  }

  close() {
    // The first close owns cleanup through the last admitted media write.
    this.#closePromise ??= this.#close();
    return this.#closePromise;
  }

  async #close() {
    const decision = this.#decide('rpc.lifecycle', { event: 'close' });
    const retiring = decision.retired.map(id => this.#takeRequest(id));
    for (const pending of retiring) {
      const error = new Error(decision.error);
      pending.materialization?.controller.abort(error);
      pending.reject(error);
    }
    killGroup(this.#child);
    // DEFENSE: Descendants can retain inherited stdout after the parent exits; bound shutdown's wait for that pipe.
    const timer = setTimeout(() => this.#child.stdout.destroy(), 2000);
    await this.closed;
    clearTimeout(timer);
    // Already admitted staging work owns its physical promise even after its
    // RPC token retires. Closing returns only after those bounded writes stop.
    await Promise.all([...this.#materializations].map(work => work.promise));
  }
}

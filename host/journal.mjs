import { DatabaseSync } from 'node:sqlite';
import { EventEmitter } from 'node:events';
import { randomBytes } from 'node:crypto';
import { chmod } from 'node:fs/promises';
import path from 'node:path';
import { Kernel, isKernelInputRejection } from './kernel.mjs';
import { integer } from './codec.mjs';
import { durableDirectory } from './control-records.mjs';
import { applyProgramUpdates, indexProgram } from './public/program-updates.mjs';

const retainedProgramUpdates = 16;

const outcomes = new WeakMap();
export const transactionOutcome = error => outcomes.get(error) ?? 'unknown';
export const isDefiniteRejection = error => transactionOutcome(error) === 'rejected';
function rejected(error, outcome) {
  outcomes.set(error, outcome);
  return error;
}

export const stateSchemaVersion = 7;

export const stateEntitiesSchema = `
  CREATE TABLE state_entities (
    kind INTEGER NOT NULL CHECK (kind BETWEEN 0 AND 6),
    id INTEGER NOT NULL CHECK (id >= 0), data BLOB NOT NULL,
    PRIMARY KEY (kind, id)
  ) STRICT, WITHOUT ROWID;
`;

export const remoteReceiptsSchema = `
  CREATE TABLE remote_receipts (
    id INTEGER PRIMARY KEY, key BLOB NOT NULL UNIQUE, data BLOB NOT NULL
  ) STRICT;
`;

export const taskHistoryPrefixesSchema = `
  CREATE TABLE task_history_prefixes (
    task_id INTEGER PRIMARY KEY REFERENCES tasks(id),
    parent INTEGER NOT NULL REFERENCES tasks(id) CHECK (parent < task_id),
    length INTEGER NOT NULL CHECK (length > 0)
  ) STRICT;
`;

const schema = `
  CREATE TABLE state (
    id INTEGER PRIMARY KEY CHECK (id = 1), namespace TEXT NOT NULL,
    schema TEXT NOT NULL, sequence INTEGER NOT NULL CHECK (sequence >= 0)
  ) STRICT;
  CREATE TABLE state_sections (
    id INTEGER PRIMARY KEY CHECK (id >= 0), data BLOB NOT NULL
  ) STRICT;
  ${stateEntitiesSchema}
  ${remoteReceiptsSchema}
  CREATE TABLE tasks (
    id INTEGER PRIMARY KEY CHECK (id >= 0), created_at INTEGER NOT NULL, data BLOB NOT NULL,
    history_length INTEGER NOT NULL CHECK (history_length >= 0)
  ) STRICT;
  CREATE TABLE task_contracts (
    id INTEGER PRIMARY KEY REFERENCES tasks(id), data BLOB NOT NULL
  ) STRICT;
  CREATE TABLE task_history (
    task_id INTEGER NOT NULL REFERENCES tasks(id),
    start INTEGER NOT NULL CHECK (start >= 0), data BLOB NOT NULL,
    PRIMARY KEY (task_id, start)
  ) STRICT, WITHOUT ROWID;
  ${taskHistoryPrefixesSchema}
  CREATE TABLE task_titles (
    id INTEGER PRIMARY KEY REFERENCES tasks(id), data BLOB NOT NULL
  ) STRICT;
`;

function writeStateSections(database, sections) {
  if (!sections.length) return;
  const statement = database.prepare(`
    INSERT INTO state_sections (id, data) VALUES (?, ?)
    ON CONFLICT (id) DO UPDATE SET data = excluded.data
  `);
  for (const { id, data } of sections) statement.run(id, Buffer.from(data, 'latin1'));
}

export function readState(database) {
  // DEFENSE: The database can contain an earlier input journal or a newer schema.
  const version = database.prepare('PRAGMA user_version').get().user_version;
  if (version !== stateSchemaVersion) throw new Error(`Unsupported Selvedge SQLite state schema version ${version}`);
  const record = database.prepare('SELECT namespace, schema, sequence FROM state WHERE id = 1').get();
  // DEFENSE: An externally edited database cannot supply missing or invalid service identity.
  if (!record || !/^[0-9a-f]{32}$/.test(record.namespace)) throw new Error('Invalid Selvedge state metadata');
  const contracts = [];
  const contractIds = new Map();
  const tasks = database.prepare(`
    SELECT tasks.id, tasks.data, tasks.history_length, task_contracts.data AS contract,
           prefix.parent, prefix.length AS inherited_length
    FROM tasks LEFT JOIN task_contracts USING (id)
    LEFT JOIN task_history_prefixes AS prefix ON prefix.task_id = tasks.id
    ORDER BY tasks.id
  `).all().map((row, index) => {
    // DEFENSE: A missing row must not silently assign the next task a different identity.
    if (row.id !== index) throw new Error('Invalid Selvedge stored task identities');
    // DEFENSE: External edits can remove the frozen contract from an otherwise intact task.
    if (row.contract === null) throw new Error('Invalid Selvedge stored task contract');
    const frozen = Buffer.from(row.contract).toString('latin1');
    let contract = contractIds.get(frozen);
    if (contract === undefined) {
      contract = contracts.length;
      contractIds.set(frozen, contract);
      contracts.push(frozen);
    }
    return { data: Buffer.from(row.data).toString('latin1'), contract,
      length: integer(row.history_length, 'history length'), history: [],
      inherited: row.parent === null ? null : {
        parent: integer(row.parent, 'history prefix owner'), length: integer(row.inherited_length, 'inherited length'),
      } };
  });
  for (const [id, { inherited, length }] of tasks.entries()) {
    // DEFENSE: A manually edited journal can refer to a missing, later or shorter history.
    if (inherited !== null && (inherited.parent >= id || inherited.length === 0 ||
        inherited.length > length || inherited.length > tasks[inherited.parent].length)) {
      throw new Error('Invalid Selvedge stored task history prefix');
    }
  }
  for (const row of database.prepare('SELECT task_id, start, data FROM task_history ORDER BY task_id, start').iterate()) {
    const task = tasks[row.task_id];
    // DEFENSE: External editing can remove the task owned by a history row.
    if (task === undefined) throw new Error('Invalid Selvedge stored history owner');
    const { buffer, byteOffset, byteLength } = row.data;
    task.history.push({ start: integer(row.start, 'history offset'),
      data: Buffer.from(buffer, byteOffset, byteLength).toString('latin1') });
  }
  const shared = database.prepare('SELECT id, data FROM state_sections ORDER BY id').all().map((row, index) => {
    // DEFENSE: An omitted section must not shift later sections to other meanings.
    if (row.id !== index) throw new Error('Invalid Selvedge stored state sections');
    return Buffer.from(row.data).toString('latin1');
  });
  const titles = database.prepare('SELECT id, data FROM task_titles ORDER BY id').all().map(({ id, data }) => {
    // DEFENSE: An externally edited database can contain a title without a task owner.
    if (tasks[id] === undefined) throw new Error('Invalid Selvedge stored title owner');
    return { id, data: Buffer.from(data).toString('latin1') };
  });
  const entities = [[], [], [], [], [], [], []];
  for (const { kind, id, data } of database.prepare('SELECT kind, id, data FROM state_entities ORDER BY kind, id').all()) {
    const records = entities[kind];
    const keyedByTask = kind === 5 || kind === 6;
    // DEFENSE: Missing rows must not reassign stable identities during restoration.
    if (records === undefined || (keyedByTask ? tasks[id] === undefined : id !== records.length)) {
      throw new Error('Invalid Selvedge stored entity registry');
    }
    const bytes = Buffer.from(data).toString('latin1');
    records.push(keyedByTask ? { id, data: bytes } : bytes);
  }
  const receipts = database.prepare('SELECT key, data FROM remote_receipts ORDER BY id DESC').all().map(({ key, data }) =>
    ({ key: Buffer.from(key).toString('latin1'), data: Buffer.from(data).toString('latin1') }));
  return { namespace: record.namespace, schema: record.schema, sequence: integer(record.sequence, 'state sequence'),
    shared, tasks, titles, entities, contracts, receipts };
}

function closeJournalDatabase(database) {
  // DEFENSE: Failed startup can reach cleanup before either SQLite handle was opened.
  if (!database) return;
  try {
    // DEFENSE: A failed INSERT/COMMIT or the ownership lock can leave a live transaction; Bun may defer close until prepared statements are collected, retaining that transaction's lock.
    if (database.isTransaction) database.exec('ROLLBACK');
  } finally { database.close(); }
}

async function acquireJournalOwnership(filename) {
  await durableDirectory(path.dirname(filename));
  const lock = new DatabaseSync(`${filename}.lock`, { timeout: 0 });
  try {
    lock.exec('PRAGMA journal_mode=DELETE; CREATE TABLE IF NOT EXISTS owner (id INTEGER PRIMARY KEY); BEGIN EXCLUSIVE');
    return lock;
  // DEFENSE: A service or offline update already holding this lock excludes another owner.
  } catch (error) {
    closeJournalDatabase(lock);
    throw error;
  }
}

/** Run an offline journal operation under the same lock the live service holds. */
export async function withJournalOwnership(filename, action) {
  const lock = await acquireJournalOwnership(filename);
  try { return await action(); }
  finally { closeJournalDatabase(lock); }
}

/** Serializes kernel decisions through the SQLite commit and publication. */
export class Journal extends EventEmitter {
  #database;
  #lock;
  #kernel;
  #tail = Promise.resolve();
  #programUpdates = [];
  #failure;
  #closing = false;

  static async open(filename, { waitForOwnership } = {}) {
    const journal = new Journal();
    journal.#kernel = new Kernel();
    try {
      journal.description = await journal.#kernel.initialize();
      let preparedNamespace;
      if (waitForOwnership) {
        const reader = new DatabaseSync(filename, { readOnly: true, timeout: 1000 });
        try {
          reader.exec('BEGIN');
          const prepared = readState(reader);
          await journal.#kernel.validateState(prepared);
          preparedNamespace = prepared.namespace;
        } finally { closeJournalDatabase(reader); }
        await waitForOwnership();
      }
      journal.#lock = await acquireJournalOwnership(filename);
      journal.#database = new DatabaseSync(filename, { timeout: 1000 });
      journal.#database.exec('PRAGMA foreign_keys=ON; PRAGMA synchronous=FULL; BEGIN IMMEDIATE');
      const version = journal.#database.prepare('PRAGMA user_version').get().user_version;
      if (version === 0 && !journal.#database.prepare('SELECT 1 FROM sqlite_schema LIMIT 1').get()) {
        // DEFENSE: During handoff the store must still belong to the prepared service.
        if (preparedNamespace !== undefined) throw new Error('The Selvedge state database changed during update preparation');
        const { program, storage } = await journal.#kernel.loadState(null);
        journal.namespace = randomBytes(16).toString('hex');
        journal.sequence = 0;
        journal.program = indexProgram(program);
        journal.#database.exec(schema);
        journal.#database.prepare('INSERT INTO state VALUES (1, ?, ?, 0)').run(journal.namespace, storage.schema);
        writeStateSections(journal.#database, storage.shared);
        journal.#database.exec(`PRAGMA user_version = ${stateSchemaVersion}`);
      } else {
        const state = readState(journal.#database);
        // DEFENSE: A replacement store cannot take over the prepared service.
        if (preparedNamespace !== undefined && preparedNamespace !== state.namespace) {
          throw new Error('The Selvedge state database changed during update preparation');
        }
        // Read the final committed records after ownership transfers.
        const { program } = await journal.#kernel.loadState(state);
        Object.assign(journal, { namespace: state.namespace, sequence: state.sequence,
          program: indexProgram(program) });
      }
      await chmod(filename, 0o600);
      journal.#database.exec('COMMIT; PRAGMA journal_mode=WAL');
      return journal;
    // DEFENSE: Filesystem, SQLite or decoder failures during open must release acquired resources.
    } catch (error) {
      await journal.close();
      throw error;
    }
  }

  #poison(error, outcome = 'rejected') {
    rejected(error, outcome);
    this.#failure = error;
    this.#kernel.abort(error);
    this.emit('retired', error);
  }

  async #workerObservation(read) {
    try { return await read(); }
    // DEFENSE: A failed observation can retire the worker that owns future execution.
    catch (error) { if (!isKernelInputRejection(error)) this.#poison(error); throw error; }
  }

  // These reads run in the caller's Journal turn, after any commit has been acknowledged.
  #observations = {
    program: async () => (await this.#workerObservation(() => this.#kernel.observeProgram())).program,
    history: request => this.#workerObservation(() => this.#kernel.observeHistory(request)),
    previewMessages: hits => this.#workerObservation(() => this.#kernel.observePreviewMessages(hits)),
    publicationUpdates: async (after, updates, visible) => {
      if (!updates.some(update => update.tasks.length)) return updates;
      const details = await this.#workerObservation(() => this.#kernel.observeUpdateDetails(
        updates.map((_, offset) => after + offset + 1), visible === null ? null : [...visible]));
      return updates.map((update, offset) => {
        if (!details[offset].length) return update;
        const byId = new Map(details[offset].map(row => [row.id, row]));
        return { ...update, tasks: update.tasks.map(row => {
          const detail = byId.get(row.id);
          if (detail === undefined) return row;
          const { appended = row.appended, id, ...fields } = detail;
          return { ...row, value: { ...row.value, ...fields }, appended };
        }) };
      });
    },
  };

  observe(read) {
    // DEFENSE: An observer can reach the Journal while it is shutting down.
    if (this.#closing) return Promise.reject(rejected(new Error('Journal is closed'), 'rejected'));
    const result = this.#tail.then(() => {
      // DEFENSE: A failed SQLite commit can leave the durable state unknown until reopen.
      if (this.#failure) throw this.#failure;
      return read(this.#observations);
    });
    // DEFENSE: A failed read must settle before close releases the Worker.
    this.#tail = result.catch(() => {});
    return result;
  }

  assess(candidate, { signal } = {}) {
    // DEFENSE: An assessment may be queued just before the journal closes.
    if (this.#closing) return Promise.reject(rejected(new Error('Journal is closed'), 'rejected'));
    const result = this.#tail.then(async () => {
      // DEFENSE: A browser can cancel a stale observation before its turn in the journal.
      signal?.throwIfAborted();
      // DEFENSE: A failed SQLite commit can leave the durable state unknown until reopen.
      if (this.#failure) throw this.#failure;
      const request = this.#kernel.assess(candidate);
      try { return (await request).value; }
      // DEFENSE: A worker failure during assessment retires that world, so later journal commands must also fail.
      catch (error) { if (!isKernelInputRejection(error)) this.#poison(error); throw error; }
    });
    // DEFENSE: The returned promise reports the failure; close must still wait for this queued assessment.
    this.#tail = result.catch(() => {});
    return result;
  }

  execute(input, observeRead, browserRequest) {
    // DEFENSE: Requests already in flight at shutdown can still reach the journal.
    if (this.#closing) return Promise.reject(rejected(new Error('Journal is closed'), 'rejected'));
    const result = this.#tail.then(async () => {
      // DEFENSE: After a SQLite/Worker failure the service must reopen before resuming external work.
      if (this.#failure) throw this.#failure;
      const observedAt = Date.now();
      let response;
      let pending;
      try {
        pending = this.#kernel.request(input);
      }
      // DEFENSE: Invalid or oversized external JSON fails before the Worker receives a frame or a journal write starts.
      catch (error) {
        throw rejected(error, 'rejected');
      }
      try { response = await pending; }
      catch (error) {
        if (isKernelInputRejection(error)) {
          rejected(error, 'rejected');
        } else this.#poison(error);
        throw error;
      }
      if (!response.value.durable) {
        const decision = { sequence: this.sequence, ...response.value };
        // Capture an authorized publication before the next input can replace this world.
        if (observeRead) await observeRead(decision, this.#observations);
        // Noncommitting packets can only carry an in-process scheduler wakeup.
        if (decision.effects.length) this.#publish('transient', decision);
        return decision;
      }
      const sequence = this.sequence + 1;
      let program;
      let programUpdate;
      let committing = false;
      try {
        programUpdate = response.programUpdate;
        program = applyProgramUpdates(this.program, [programUpdate]);
        this.#database.exec('BEGIN IMMEDIATE');
        const { shared, tasks, titles, entities, receipts } = response.storage;
        const insertTask = this.#database.prepare('INSERT INTO tasks (id, created_at, data, history_length) VALUES (?, ?, ?, ?)');
        const updateTask = this.#database.prepare(`
          UPDATE tasks SET data = ?, history_length = history_length + ?
          WHERE id = ? AND (? IS NULL OR history_length = ?)
        `);
        const insertContract = this.#database.prepare('INSERT INTO task_contracts VALUES (?, ?)');
        const updateContract = this.#database.prepare('UPDATE task_contracts SET data = ? WHERE id = ?');
        const appendHistory = this.#database.prepare('INSERT INTO task_history VALUES (?, ?, ?)');
        for (const task of tasks) {
          const { history, id, inherited } = task;
          const data = Buffer.from(task.data, 'latin1');
          if (task.born) {
            const length = history ? history.start + history.length : (inherited?.length ?? 0);
            insertTask.run(id, observedAt, data, length);
            if (inherited !== null) this.#database.prepare(
              'INSERT INTO task_history_prefixes (task_id, parent, length) VALUES (?, ?, ?)')
              .run(id, inherited.parent, inherited.length);
            insertContract.run(id, Buffer.from(task.contract, 'latin1'));
          } else {
            const cursor = history?.start ?? null;
            const { changes } = updateTask.run(data, history?.length ?? 0, id, cursor, cursor);
            // DEFENSE: A missing task or an offset that disagrees with its
            // committed cursor cannot accept a history append.
            if (changes !== 1) throw new Error('Selvedge task history cursor changed during submission');
            if (task.contract !== null &&
                updateContract.run(Buffer.from(task.contract, 'latin1'), id).changes !== 1) {
              // DEFENSE: A provisioned Workspace cannot replace a missing Task contract.
              throw new Error('Selvedge task contract was missing during submission');
            }
          }
          if (history !== null) appendHistory.run(task.id, history.start, Buffer.from(history.data, 'latin1'));
        }
        if (titles.length) {
          const writeTitle = this.#database.prepare(`
            INSERT INTO task_titles (id, data) VALUES (?, ?)
            ON CONFLICT (id) DO UPDATE SET data = excluded.data
          `);
          for (const { id, data } of titles) writeTitle.run(id, Buffer.from(data, 'latin1'));
        }
        if (entities.length) {
          const writeEntity = this.#database.prepare(`
            INSERT INTO state_entities (kind, id, data) VALUES (?, ?, ?)
            ON CONFLICT (kind, id) DO UPDATE SET data = excluded.data
          `);
          for (const { kind, id, data } of entities) writeEntity.run(kind, id, Buffer.from(data, 'latin1'));
        }
        if (receipts?.append) {
          const { key, data } = receipts.append;
          this.#database.prepare('INSERT INTO remote_receipts (key, data) VALUES (?, ?)')
            .run(Buffer.from(key, 'latin1'), Buffer.from(data, 'latin1'));
        }
        if (receipts?.remove) {
          const removeReceipt = this.#database.prepare('DELETE FROM remote_receipts WHERE key = ?');
          for (const key of receipts.remove) removeReceipt.run(Buffer.from(key, 'latin1'));
        }
        writeStateSections(this.#database, shared);
        this.#database.prepare('UPDATE state SET sequence = ? WHERE id = 1').run(sequence);
        committing = true;
        this.#database.exec('COMMIT');
      // DEFENSE: A write before COMMIT is definitely uncommitted; an error during COMMIT leaves its durable outcome unknown.
      } catch (error) {
        this.#poison(error, committing ? 'unknown' : 'rejected');
        throw error;
      }
      this.#kernel.acknowledgeCommit(sequence, sequence - retainedProgramUpdates);
      this.program = program;
      this.sequence = sequence;
      this.#programUpdates.push(programUpdate);
      if (this.#programUpdates.length > retainedProgramUpdates) this.#programUpdates.shift();
      const committed = { sequence, programUpdate, ...response.value };
      this.#publish('commit', committed, browserRequest);
      if (observeRead) await observeRead(committed, this.#observations);
      return committed;
    });
    // DEFENSE: execute's caller receives the failure; queue cleanup must still reach close and later callers' explicit poisoned-world rejection.
    this.#tail = result.catch(() => {});
    return result;
  }

  #publish(event, decision, browserRequest) {
    // DEFENSE: A delivery observer can throw after selection; it cannot undo a committed result.
    for (const observer of this.listeners(event)) {
      try { observer(decision, browserRequest); }
      catch (error) { this.emit('observerFailure', error); }
    }
  }

  taskCreatedAt(taskId) {
    return this.#database.prepare('SELECT created_at FROM tasks WHERE id = ?').get(integer(taskId, 'task ID')).created_at;
  }

  programUpdates(after, through) {
    if (!Number.isSafeInteger(after) || after > through || through > this.sequence) return undefined;
    if (after === through) return [];
    const base = this.sequence - this.#programUpdates.length;
    if (after < base) return undefined;
    return this.#programUpdates.slice(after - base, through - base);
  }

  assertEventCursor(after) {
    integer(after, 'event cursor');
    // DEFENSE: An authenticated subscription can request a cursor beyond its current journal.
    if (after > this.sequence) throw new RangeError('Invalid event page');
  }

  events(after, limit = 100) {
    this.assertEventCursor(after);
    integer(limit, 'event page size');
    // DEFENSE: An authenticated history request can ask for a page outside the supported 1..100 range.
    if (limit < 1 || limit > 100) throw new RangeError('Invalid event page');
    const first = Math.max(1, after + 1);
    return Array.from({ length: Math.min(limit, this.sequence - first + 1) }, (_, index) => ({ sequence: first + index }));
  }

  abort(error) { this.#kernel.abort(error); }

  whenIdle() { return this.#tail; }

  async close() {
    // DEFENSE: Startup cleanup and server shutdown can both close this journal.
    if (this.#closing) return;
    this.#closing = true;
    try {
      await this.whenIdle();
      await this.#kernel?.close();
    } finally {
      try { closeJournalDatabase(this.#database); }
      finally { closeJournalDatabase(this.#lock); }
    }
  }
}

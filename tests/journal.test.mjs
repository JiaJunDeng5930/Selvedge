import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { readFile } from 'node:fs/promises';
import { DatabaseSync } from 'node:sqlite';
import { Service } from '../host/service.mjs';
import { startServer } from '../host/server.mjs';
import { Journal } from '../host/journal.mjs';
import { defaultConfig, validateConfig } from '../host/config.mjs';
import { home, responsesServer, taskIdle } from './support.mjs';

test('a failed SQLite commit cannot start a paid drafting request', async t => {
  const directory = await home(t);
  const key = 'SELVEDGE_BOARD_COMMIT_FIXTURE_KEY';
  const previous = process.env[key];
  process.env[key] = 'loopback-fixture';
  t.after(() => { if (previous === undefined) delete process.env[key]; else process.env[key] = previous; });
  const upstream = await responsesServer(t, () => [{ type: 'message', role: 'assistant', content: [{
    type: 'output_text', text: '{"title":"not requested","description":"not requested"}',
  }] }]);
  const config = validateConfig({ ...defaultConfig, chatgpt: false, profiles: {
    draft: { provider: 'responses', model: 'draft-model', endpoint: upstream.endpoint,
      api_key_env: key, timeout_ms: 5000 },
  } });
  let service = await Service.open({ home: directory, cwd: directory, config });
  t.after(() => service.close());
  const database = new DatabaseSync(path.join(directory, 'journal.sqlite'));
  t.after(() => database.close());
  const before = database.prepare('SELECT sequence FROM state').get().sequence;
  const sequence = service.journal.sequence;
  let publications = 0;
  service.journal.on('commit', () => publications++);
  database.exec("CREATE TRIGGER reject_board_write BEFORE UPDATE ON state BEGIN SELECT RAISE(ABORT, 'board disk write failed'); END");
  await assert.rejects(service.command({ op: 'create_card', title: 'Do not dispatch',
    assisted: true, draft_profile: 'draft' }), error => {
      assert.match(error.message, /board disk write failed/);
      return true;
    });
  assert.equal(publications, 0);
  assert.equal(upstream.requests.length, 0);
  assert.equal(database.prepare('SELECT sequence FROM state').get().sequence, before);
  assert.equal(service.journal.sequence, sequence);
  await assert.rejects(service.command({ op: 'list_cards' }), /board disk write failed/);

  await service.close();
  database.exec('DROP TRIGGER reject_board_write');
  service = await Service.open({ home: directory, cwd: directory, config });
  const cards = await service.command({ op: 'list_cards' });
  assert.equal(cards.reply.ok, true);
  assert.deepEqual(cards.reply.result.cards, []);
  assert.equal(upstream.requests.length, 0);
});

test('a task write and its shared state roll back together', async t => {
  const directory = await home(t);
  const options = { home: directory, cwd: directory, config: validateConfig({
    ...defaultConfig, chatgpt: false, profiles: { demo: { provider: 'echo', model: 'echo' } },
  }) };
  let service = await Service.open(options);
  t.after(() => service.close());
  const database = new DatabaseSync(path.join(directory, 'journal.sqlite'));
  t.after(() => database.close());
  database.exec("CREATE TRIGGER reject_state_write BEFORE UPDATE ON state BEGIN SELECT RAISE(ABORT, 'state disk write failed'); END");
  await assert.rejects(service.command({ op: 'create_idle', profile: 'demo' }), /state disk write failed/);
  await service.close();

  database.exec('DROP TRIGGER reject_state_write');
  service = await Service.open(options);
  const listed = await service.command({ op: 'list' });
  assert.equal(listed.reply.ok, true);
  assert.deepEqual(listed.reply.result.tasks, []);
});

test('the OS journal lock excludes a second owner and releases on close', async t => {
  const directory = await home(t);
  const options = { home: directory, cwd: directory,
    config: validateConfig({ ...defaultConfig, chatgpt: false }) };
  const first = await Service.open(options);
  const namespace = (await first.browserSnapshot()).namespace;
  t.after(() => first.close());
  await assert.rejects(Service.open(options), error => error instanceof Error && error.message.trim() !== '');
  await first.close();
  const second = await Service.open(options);
  t.after(() => second.close());
  assert.equal((await second.browserSnapshot()).namespace, namespace);
  await second.close();
});


test('a lost SQLite commit acknowledgement retires the service and reopening exposes the committed state once', async t => {
  const directory = await home(t);
  const options = { home: directory, cwd: directory,
    config: validateConfig({ ...defaultConfig, chatgpt: false }) };
  let service = await Service.open(options);
  t.after(() => service.close());
  let publications = 0;
  service.journal.on('commit', () => publications++);
  const exec = DatabaseSync.prototype.exec;
  let armed = true;
  // Fault at the physical SQLite boundary: the write commits, but its acknowledgement is lost.
  DatabaseSync.prototype.exec = function (sql) {
    const result = Reflect.apply(exec, this, [sql]);
    if (armed && sql === 'COMMIT') {
      armed = false;
      throw new Error('SQLite COMMIT acknowledgement lost');
    }
    return result;
  };
  try {
    await assert.rejects(service.command({ op: 'create_card', title: 'Durably accepted card' }), error => {
      assert.match(error.message, /COMMIT acknowledgement lost/);
      return true;
    });
  } finally { DatabaseSync.prototype.exec = exec; }
  assert.equal(armed, false);
  assert.equal(publications, 0);
  await assert.rejects(service.command({ op: 'list_cards' }), /COMMIT acknowledgement lost/);
  await service.close();

  service = await Service.open(options);
  const listed = await service.command({ op: 'list_cards' });
  assert.equal(listed.reply.ok, true);
  assert.deepEqual(listed.reply.result.cards.map(card => card.title), ['Durably accepted card']);
});


test('an earlier input journal is refused without modifying it', async t => {
  const directory = await home(t);
  const filename = path.join(directory, 'journal.sqlite');
  const database = new DatabaseSync(filename);
  try {
    database.exec("CREATE TABLE legacy_tasks (title TEXT); INSERT INTO legacy_tasks VALUES ('old task')");
  } finally { database.close(); }
  const original = await readFile(filename);
  const options = { home: directory, cwd: directory, config: validateConfig({ ...defaultConfig, chatgpt: false }) };
  await assert.rejects(Service.open(options), /Unsupported Selvedge SQLite state schema version/);
  assert.deepEqual(await readFile(filename), original);
});

test('a refused service command leaves the SQLite cursor and publication unchanged', async t => {
  const directory = await home(t);
  const filename = path.join(directory, 'journal.sqlite');
  const service = await Service.open({ home: directory, cwd: directory,
    config: validateConfig({ ...defaultConfig, chatgpt: false }) });
  t.after(() => service.close());
  const db = new DatabaseSync(filename, { readOnly: true });
  t.after(() => db.close());
  const cursor = () => db.prepare('SELECT sequence FROM state').get().sequence;
  const before = cursor();
  let publications = 0;
  service.on('notice', event => { if (event.type === 'commit') publications++; });
  const refused = await service.command({ op: 'send', task_id: 42, message: 'Do not retain this text' });
  assert.equal(refused.reply.error.code, 'task_not_found');
  assert.equal(publications, 0);
  assert.equal(cursor(), before);
  assert.equal((await service.command({ op: 'create_card', title: 'Commit a card' })).reply.ok, true);
  assert.equal(publications, 1);
  assert.ok(cursor() > before);
});

test('a prepared restart includes commits made while the current service still owns the journal', async t => {
  const directory = await home(t);
  const options = { home: directory, cwd: directory,
    config: validateConfig({ ...defaultConfig, chatgpt: false }) };
  const previous = await Service.open(options);
  t.after(() => previous.close());
  assert.equal((await previous.command({ op: 'create_card', title: 'Before preparation' })).reply.ok, true);

  const journal = await Journal.open(path.join(directory, 'journal.sqlite'), { waitForOwnership: async () => {
    const committed = await previous.command({ op: 'create_card', title: 'During handoff' });
    assert.equal(committed.reply.ok, true);
    await previous.close();
  } });
  t.after(() => journal.close());
  const next = await Service.open({ ...options, journal });
  t.after(() => next.close());
  const listed = await next.command({ op: 'list_cards' });
  assert.equal(listed.reply.ok, true);
  assert.deepEqual(new Set(listed.reply.result.cards.map(card => card.title)),
    new Set(['Before preparation', 'During handoff']));
});

test('a prepared restart rejects a different service identity', async t => {
  const directory = await home(t);
  const options = { home: directory, cwd: directory,
    config: validateConfig({ ...defaultConfig, chatgpt: false }) };
  const previous = await Service.open(options);
  t.after(() => previous.close());
  const committed = await previous.command({ op: 'create_card', title: 'Original title' });
  assert.equal(committed.reply.ok, true);

  await assert.rejects(async () => {
    const next = await Journal.open(path.join(directory, 'journal.sqlite'), { waitForOwnership: async () => {
      await previous.close();
      const database = new DatabaseSync(path.join(directory, 'journal.sqlite'));
      try {
        database.prepare('UPDATE state SET namespace = ? WHERE id = 1').run('0'.repeat(32));
      } finally { database.close(); }
    } });
    await next.close();
  }, /state database changed during update preparation/);
});

test('a failed history append preserves the committed conversation and permits a retry after restart', async t => {
  const directory = await home(t);
  const options = { home: directory, cwd: directory, config: validateConfig({
    ...defaultConfig, chatgpt: false, profiles: { demo: { provider: 'echo', model: 'echo' } },
  }) };
  let service = await Service.open(options);
  t.after(() => service.close());
  const command = async input => {
    const { reply } = await service.command(input);
    assert.equal(reply.ok, true, JSON.stringify(reply));
    return reply.result;
  };
  const { task_id } = await command({ op: 'create', profile: 'demo', message: '保留对话 🌲' });
  await taskIdle(service, task_id);
  await command({ op: 'create_card', title: 'Saved card' });
  const { messages: committed } = await command({ op: 'read', task_id });

  const db = new DatabaseSync(path.join(directory, 'journal.sqlite'));
  t.after(() => db.close());
  db.exec(`CREATE TRIGGER fail_history_append BEFORE INSERT ON task_history
    BEGIN SELECT RAISE(ABORT, 'history append failed'); END`);
  const message = '继续执行 🧵';
  await assert.rejects(command({ op: 'send', task_id, message }), /history append failed/);
  await service.close();

  db.exec('DROP TRIGGER fail_history_append');
  service = await Service.open(options);
  assert.deepEqual((await command({ op: 'read', task_id })).messages, committed);
  assert.deepEqual((await command({ op: 'list_cards' })).cards.map(card => card.title), ['Saved card']);

  await command({ op: 'send', task_id, message });
  await taskIdle(service, task_id);
  const { messages } = await command({ op: 'read', task_id });
  assert.deepEqual(messages.slice(0, committed.length), committed);
  assert.equal(messages.filter(item => item.role === 'user' && JSON.stringify(item).includes(message)).length, 1);
});

test('reopening preserves the different tool catalogs frozen into individual tasks', async t => {
  const directory = await home(t);
  const fixture = fileURLToPath(new URL('./fixtures/discovery-tools.mjs', import.meta.url));
  const config = validateConfig({ ...defaultConfig, chatgpt: false, port: 0,
    profiles: { fixture: { provider: 'echo', model: 'fixture' } } });
  const options = { home: directory, cwd: directory, config };
  const name = 'mcp__fixture__deliver';
  let running = await startServer({ ...options, config: validateConfig({ ...config,
    mcp: { fixture: { command: process.execPath, args: [fixture, 'mcp', path.join(directory, 'mcp.log')] } },
  }) });
  t.after(() => running.close());
  const request = async (route, options = {}) => {
    const response = await fetch(`${running.address}${route}`, { ...options,
      headers: { authorization: `Bearer ${running.token}`, 'content-type': 'application/json' } });
    assert.equal(response.status, 200);
    return response.json();
  };
  const create = async () => {
    const { ok, result } = await request('/api/commands', { method: 'POST',
      body: JSON.stringify({ op: 'create_idle', profile: 'fixture' }) });
    assert.equal(ok, true);
    return result.task_id;
  };
  const first = await create();
  const peer = await create();
  await running.close();

  running = await startServer(options);
  const later = await create();
  await running.close();

  running = await startServer(options);
  const frozenTool = async id => (await request(`/api/browser/state?history=${id}`)).tools.find(tool => tool.name === name);
  assert.equal((await frozenTool(first))?.description, 'Send a foxtrot delivery receipt.');
  assert.equal((await frozenTool(peer))?.description, 'Send a foxtrot delivery receipt.');
  assert.equal(await frozenTool(later), undefined);
});

test('reopening preserves fork cutoffs in the published history and admits bounded range reads', async t => {
  const directory = await home(t);
  const options = { home: directory, cwd: directory, config: validateConfig({
    ...defaultConfig, chatgpt: false, port: 0, profiles: { demo: { provider: 'echo', model: 'echo' } },
  }) };
  let running = await startServer(options);
  t.after(() => running.close());
  const command = async input => {
    const { reply } = await running.service.command(input);
    assert.ok(reply.ok, JSON.stringify(reply));
    return reply.result;
  };
  const state = async (query = '', headers = {}, status = 200) => {
    const response = await fetch(`${running.address}/api/browser/state${query}`, {
      headers: { authorization: `Bearer ${running.token}`, ...headers },
    });
    assert.equal(response.status, status);
    return response.json();
  };
  const { task_id: parent } = await command({ op: 'create', profile: 'demo', message: 'Original case 🌲' });
  const { task_id: other } = await command({ op: 'create', profile: 'demo', message: 'An independent conversation' });
  await Promise.all([parent, other].map(id => taskIdle(running.service, id)));
  const fork = await running.service.command({ op: 'fork', task_id: parent, child_count: 1,
    messages: ['Branch inquiry'] });
  assert.ok(fork.reply.ok, JSON.stringify(fork.reply));
  const [child] = fork.reply.result.children;
  const forkSequence = { 'x-selvedge-browser-sequence': String(fork.sequence - 1) };
  const forkDelta = (await state('', forkSequence)).updates[0].tasks.find(row => row.id === child);
  assert.match(JSON.stringify(forkDelta.appended), /Original case 🌲/);
  assert.ok(Object.hasOwn(forkDelta.value, 'context'));
  const outlineDelta = (await state('', { ...forkSequence, 'x-selvedge-browser-outline': 'true',
    'x-selvedge-browser-history-tasks': String(child) })).updates[0].tasks.find(row => row.id === child);
  assert.doesNotMatch(JSON.stringify(outlineDelta.appended), /Original case 🌲/);
  assert.equal(Object.hasOwn(outlineDelta.value, 'context'), false);
  await Promise.all([parent, child].map(id => taskIdle(running.service, id)));
  const { children: [grandchild] } = await command({ op: 'fork', task_id: child, child_count: 1,
    messages: ['Inherited branch inquiry'] });
  await Promise.all([child, grandchild].map(id => taskIdle(running.service, id)));
  const continued = await running.service.command({ op: 'send', task_id: parent, message: 'Parent-only continuation' });
  assert.ok(continued.reply.ok, JSON.stringify(continued.reply));
  const continuedSequence = { 'x-selvedge-browser-sequence': String(continued.sequence - 1),
    'x-selvedge-browser-outline': 'true' };
  const defaultDelta = (await state('', continuedSequence)).updates[0].tasks.find(row => row.id === parent);
  assert.deepEqual(defaultDelta.appended, []);
  const selectedDelta = (await state('', { ...continuedSequence,
    'x-selvedge-browser-history-tasks': String(parent) })).updates[0].tasks.find(row => row.id === parent);
  assert.match(JSON.stringify(selectedDelta.appended), /Parent-only continuation/);
  await command({ op: 'send', task_id: child, message: 'Child-only continuation' });
  await Promise.all([parent, child].map(id => taskIdle(running.service, id)));

  const complete = await state();
  const task = complete.program.tasks.find(row => row.id === grandchild);
  assert.match(JSON.stringify(task.history), /Original case 🌲/);
  assert.match(JSON.stringify(task.history), /Inherited branch inquiry/);
  assert.doesNotMatch(JSON.stringify(task.history), /Parent-only continuation|Child-only continuation/);
  await running.close();
  running = await startServer(options);

  const outline = await state('', { 'x-selvedge-browser-outline': 'true' });
  assert.equal(outline.namespace, complete.namespace);
  const facts = outline.program.tasks.find(row => row.id === grandchild);
  assert.equal(facts.cursor, task.history.length);
  assert.equal(facts.history_pending, true);
  assert.equal(Object.hasOwn(facts, 'context'), false);
  assert.deepEqual((await state(`?history=${grandchild}`)).history, task.history);
  assert.deepEqual((await state()).program.tasks.find(row => row.id === grandchild).context, task.context);
  const page = await state(`?history=${grandchild}&after=3&limit=2&window_start=2&window_limit=4&tools=0`);
  assert.deepEqual(page.history, task.history.slice(3, 5));
  assert.equal(page.cursor, task.history.length);
  assert.equal(page.history_evidence.rows.length, 4);
  assert.equal(Object.hasOwn(page, 'tools'), false);
  const evidence = await state(`?history=${grandchild}&after=6&limit=0&window_start=2&window_limit=4&tools=0`);
  assert.deepEqual(evidence.history, []);
  assert.deepEqual(evidence.history_evidence, page.history_evidence);
  await state(`?history=${grandchild}&after=2&limit=257`, {}, 400);
  await state(`?history=${grandchild}&after=1&limit=2&window_start=2&window_limit=3`, {}, 400);
  await state('?history=4294967296&limit=1', {}, 400);
  await state('?history=4294967295&limit=1', {}, 404);

  await running.close();
  const filename = path.join(directory, 'journal.sqlite');
  const database = new DatabaseSync(filename);
  const rejectsDuringPreparation = async () => {
    let requestedOwnership = false;
    await assert.rejects(Journal.open(filename, { waitForOwnership: async () => { requestedOwnership = true; } }),
      /Invalid Selvedge stored state/);
    assert.equal(requestedOwnership, false);
  };
  try {
    const cutoff = database.prepare('SELECT length FROM task_history_prefixes WHERE task_id = ?').get(child).length;
    const otherLength = database.prepare('SELECT history_length FROM tasks WHERE id = ?').get(other).history_length;
    assert.equal(otherLength, cutoff, 'The unrelated task has the same length as the stored prefix');
    const replacePrefixOwner = database.prepare('UPDATE task_history_prefixes SET parent = ? WHERE task_id = ?');
    replacePrefixOwner.run(other, child);
    await rejectsDuringPreparation();
    await assert.rejects(startServer(options), /Invalid Selvedge stored state/);
    replacePrefixOwner.run(parent, child);

    database.prepare('DELETE FROM task_history WHERE task_id = ?').run(grandchild);
    await rejectsDuringPreparation();
  } finally { database.close(); }
});

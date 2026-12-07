import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { readFile, writeFile } from 'node:fs/promises';
import { gunzipSync } from 'node:zlib';
import { DatabaseSync } from 'node:sqlite';
import { defaultConfig, validateConfig } from '../host/config.mjs';
import { withJournalOwnership } from '../host/journal.mjs';
import { startServer } from '../host/server.mjs';
import { convertJournal } from '../scripts/convert-journal-v6.mjs';
import { home } from './support.mjs';

async function sourceJournal(t) {
  const directory = await home(t);
  const filename = path.join(directory, 'journal.sqlite');
  const fixture = await readFile(new URL('./fixtures/journal-v6.sqlite.gz', import.meta.url));
  await writeFile(filename, gunzipSync(fixture));
  return { directory, filename };
}

test('converting a stopped journal retains Work, Workflow, Task Graph, compaction and remote records', async t => {
  const { directory, filename } = await sourceJournal(t);
  const source = new DatabaseSync(filename, { readOnly: true });
  const metadata = source.prepare('SELECT namespace, sequence FROM state').get();
  source.close();

  await convertJournal(filename);
  const converted = new DatabaseSync(filename, { readOnly: true });
  assert.deepEqual(converted.prepare('SELECT namespace, sequence FROM state').get(), metadata);
  converted.close();

  const config = validateConfig({ ...defaultConfig, chatgpt: false, port: 0,
    profiles: { demo: { provider: 'echo', model: 'echo' } } });
  const running = await startServer({ home: directory, cwd: directory, config });
  t.after(() => running.close());

  const headers = { authorization: `Bearer ${running.token}`, 'content-type': 'application/json' };
  async function command(input) {
    const response = await fetch(`${running.address}/api/commands`, {
      method: 'POST', headers, body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply));
    assert.equal(reply.ok, true, JSON.stringify(reply));
    return reply.result;
  }

  const response = await fetch(`${running.address}/api/browser/state`, { headers });
  assert.equal(response.status, 200);
  const { namespace, sequence, program } = await response.json();
  assert.equal(namespace, metadata.namespace);
  assert.ok(sequence >= metadata.sequence);
  assert.equal(program.projects.find(project => project.id === 0).name, 'Migration project 龙');
  const first = await command({ op: 'read_work', work_id: 0 });
  const second = await command({ op: 'read_work', work_id: 1 });
  assert.deepEqual([first.name, first.task_ids, first.graph_ids], ['Plan migration', [1, 3], [0]]);
  assert.deepEqual([second.name, second.task_ids, second.graph_ids], ['Verify migration', [2], []]);
  const graph = await command({ op: 'create_task_graph', name: 'A new migration graph', work_id: 0,
    nodes: [{ key: 'start', task_id: 1 }, { key: 'finish', task_id: 3 }], rules: [] });
  assert.equal(graph.graph_id, 3);
  assert.deepEqual((await command({ op: 'read_work', work_id: 0 })).graph_ids, [0, 3]);
  assert.deepEqual(program.workflows.map(({ workflow_id, name, archived, work_id }) =>
    [workflow_id, name, archived, work_id]), [
    [0, 'Release migration', false, 0],
    [1, 'Prior migration draft', true, 1],
  ]);
  const instance = program.workflow_instances.find(row => row.instance_id === 0);
  assert.equal(instance.definition.name, 'Release migration');
  assert.equal(instance.message_preview, 'Retain a completed instance.');
  const maintenance = program.compaction.tasks.find(row => row.task_id === 4);
  assert.equal(maintenance?.useful_revision, 5);
  assert.equal(maintenance.maintained_revision, 0);
  const remote = await command({ op: 'remote_status' });
  assert.equal(remote.enabled, true);
  assert.equal(remote.receipt_count, 2);
  const [{ controller_id, grant_epoch }] = remote.grants;
  for (const [request_id, card_id] of [['migration 确认\0', 700], ['second fixture edit', 701]]) {
    const intent = { op: 'update_card', card_id, revision: 0, description: 'Retain the refusal.' };
    const replayed = await running.service.remoteCommand(controller_id, grant_epoch, { request_id, command: intent });
    assert.equal(replayed.reply.error?.code, 'card_not_found');
    const conflict = await running.service.remoteCommand(controller_id, grant_epoch, {
      request_id, command: { ...intent, description: 'Different intent.' },
    });
    assert.equal(conflict.reply.error?.code, 'remote_request_conflict');
  }
  assert.equal((await command({ op: 'remote_status' })).receipt_count, 2);
  await command({ op: 'set_workflow_archived', workflow_id: 1, archived: false });
  const history = await fetch(`${running.address}/api/browser/state?history=3`, { headers });
  assert.equal(history.status, 200);
  assert.match(JSON.stringify((await history.json()).history), /Verify inherited Work ownership/);
});

test('conversion uses the journal ownership lock', async t => {
  const { filename } = await sourceJournal(t);
  await withJournalOwnership(filename, async () => {
    await assert.rejects(convertJournal(filename), /locked/);
  });
  await convertJournal(filename);
});

test('conversion rolls back all writes when the converted rows cannot be loaded', async t => {
  const { filename } = await sourceJournal(t);
  const writer = new DatabaseSync(filename);
  writer.exec("UPDATE tasks SET data = x'ff' WHERE id = 0");
  const metadata = writer.prepare('SELECT schema, namespace, sequence FROM state').get();
  writer.close();

  await assert.rejects(convertJournal(filename), /Invalid Selvedge stored state/);

  const reader = new DatabaseSync(filename, { readOnly: true });
  try {
    assert.equal(reader.prepare('PRAGMA user_version').get().user_version, 6);
    assert.deepEqual(reader.prepare('SELECT schema, namespace, sequence FROM state').get(), metadata);
    assert.equal(reader.prepare('SELECT count(*) AS count FROM state_sections').get().count, 18);
    assert.equal(reader.prepare("SELECT count(*) AS count FROM sqlite_schema WHERE name = 'state_entities_v6'").get().count, 0);
  } finally { reader.close(); }
});

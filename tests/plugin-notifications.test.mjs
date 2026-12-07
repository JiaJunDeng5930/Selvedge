import test from 'node:test';
import assert from 'node:assert/strict';
import { open, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';
import { startServer } from '../host/server.mjs';
import { defaultConfig, validateConfig } from '../host/config.mjs';
import { interactiveMarkdownFixture } from './fixtures/interactive-markdown.mjs';
import { home, responsesServer, taskIdle } from './support.mjs';

const done = [{ type: 'message', role: 'assistant', content: [{ type: 'output_text', text: 'Observed.' }] }];
const observer = fileURLToPath(new URL('./fixtures/core-migration-hooks.mjs', import.meta.url));

test('post-commit plugin events keep their order and replay never redelivers the saved batch', { timeout: 30000 }, async t => {
  const directory = await home(t);
  const log = path.join(directory, 'events.jsonl');
  await writeFile(log, '');
  const apiKey = 'SELVEDGE_NOTIFICATION_FIXTURE_KEY';
  const previous = process.env[apiKey];
  process.env[apiKey] = 'loopback-notification-fixture';
  t.after(() => { if (previous === undefined) delete process.env[apiKey]; else process.env[apiKey] = previous; });
  const title = Promise.withResolvers();
  t.after(() => title.resolve());
  const upstream = await responsesServer(t, body => body.input.some(item =>
    item.type === 'function_call_output' && item.call_id === 'notification-read') ? done :
    [{ type: 'function_call', call_id: 'notification-read', name: 'read_current_task', arguments: '{}' }], {
    observeRequest: body => body.text?.format?.name === 'task_title' ? title.promise : undefined,
  });
  const config = validateConfig({ ...defaultConfig, chatgpt: false, port: 0,
    profiles: { fixture: { provider: 'responses', model: 'notification-fixture', endpoint: upstream.endpoint, api_key_env: apiKey } },
    plugins: { observer: { command: process.execPath,
      args: [observer, 'observer', log] } },
  });
  const options = { home: path.join(directory, 'state'), cwd: directory, config };
  let running = await startServer(options);
  t.after(() => running.close());
  const command = async value => {
    const response = await fetch(`${running.address}/api/commands`, { method: 'POST',
      headers: { authorization: `Bearer ${running.token}`, 'content-type': 'application/json' }, body: JSON.stringify(value) });
    return response.json();
  };
  const events = async () => (await readFile(log, 'utf8')).trim().split('\n').filter(Boolean).map(JSON.parse);
  const until = async (observe, complete) => {
    const deadline = Date.now() + 15000;
    let value;
    do { value = await observe(); if (complete(value)) return value; await delay(15); } while (Date.now() < deadline);
    assert.fail(`Notification fixture did not finish: ${JSON.stringify(value)}`);
  };
  const created = await command({ op: 'create', profile: 'fixture', message: 'Read the current task and finish.' });
  assert.equal(created.ok, true, JSON.stringify(created));
  const owner = created.result.task_id;
  await until(() => command({ op: 'read', task_id: owner }), reply =>
    reply.ok && reply.result.task.phase === 'idle' && reply.result.task.operations.length === 0);
  await until(events, values => values.some(value =>
    value.type === 'task_changed' && value.task_id === owner && value.payload.phase === 'idle') &&
    values.some(value => value.type === 'tool_completed'));
  const cookie = (await fetch(running.url)).headers.get('set-cookie').split(';')[0];
  const snapshot = async after => {
    const headers = { cookie, origin: running.address };
    if (after !== undefined) headers['x-selvedge-browser-sequence'] = String(after);
    const response = await fetch(`${running.address}/api/browser/state`, { headers });
    assert.equal(response.status, 200);
    return response.json();
  };
  const beforeTitle = await snapshot();
  title.resolve();
  const delivered = await until(events, values => values.some(value => value.type === 'task_changed' &&
    value.task_id === owner && value.payload.title === 'Name the task'));
  const titleEvent = delivered.find(value => value.type === 'task_changed' && value.task_id === owner &&
    value.payload.title === 'Name the task');
  const { updates } = await snapshot(beforeTitle.sequence);
  const update = updates[titleEvent.sequence - beforeTitle.sequence - 1];
  assert.equal(update.references.find(row => row.id === owner).value.title, titleEvent.payload.title);
  assert.equal(update.tasks.some(row => row.id === owner), false,
    'A title-only commit reaches both the browser and the plugin without replacing the task row');
  assert.deepEqual(upstream.failures, []);
  assert.ok(delivered.some(value => value.type === 'task_created' && value.task_id === owner));
  assert.ok(delivered.some(value => value.type === 'model_started'));
  assert.ok(delivered.some(value => value.type === 'model_completed'));
  assert.ok(delivered.some(value => value.type === 'tool_requested' && value.payload.id === 'notification-read'));
  assert.equal(delivered.some(value => value.type === 'tool_dispatched'), false,
    'An internal native invocation has no physical external-tool dispatch');
  const identities = delivered.map(value => `${value.sequence}:${value.ordinal}`);
  assert.equal(new Set(identities).size, identities.length);
  assert.deepEqual(delivered.map(value => [value.sequence, value.ordinal]),
    delivered.map(value => [value.sequence, value.ordinal]).sort((left, right) => left[0] - right[0] || left[1] - right[1]));

  const listed = await command({ op: 'list' });
  assert.equal(listed.ok, true, JSON.stringify(listed));
  const taskIds = new Set(listed.result.tasks.map(task => task.id));
  let missingTask = 0;
  while (taskIds.has(missingTask)) missingTask++;
  const rejected = await command({ op: 'send', task_id: missingTask, message: 'No task owns this input.' });
  assert.equal(rejected.ok, false);
  assert.equal((await events()).length, delivered.length, 'A rejected unchanged command publishes no invented event');
  await running.close();
  running = await startServer(options);
  const reopened = await command({ op: 'read', task_id: owner });
  assert.equal(reopened.ok, true, JSON.stringify(reopened));
  assert.equal(reopened.result.task.phase, 'idle');
  const recovered = await until(events, values => values.some(value => value.type === 'recovered' &&
    value.sequence > delivered.at(-1).sequence));
  for (const identity of identities) assert.equal(recovered.filter(value =>
    `${value.sequence}:${value.ordinal}` === identity).length, 1, 'Journal replay preserves receipts without repeating observer IO');
});

test('a plugin receives tool results promptly after a long conversation history', { timeout: 120000 }, async t => {
  const log = path.join(await home(t), 'scale-events.jsonl');
  await writeFile(log, '');
  const receipt = await open(log, 'r');
  t.after(() => receipt.close());
  const fixture = await interactiveMarkdownFixture({ plugins: {
    observer: { command: process.execPath, args: [observer, 'observer', log] },
  } });
  t.after(() => fixture.close());
  async function command(input) {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST',
      headers: { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' },
      body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply).slice(0, 400));
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  }
  async function providerRequest(index) {
    const deadline = performance.now() + 15000;
    while (!fixture.requests[index] && performance.now() < deadline) await delay(5);
    assert.ok(fixture.requests[index], `Missing provider request ${index}`);
    return fixture.requests[index];
  }
  let offset = 0;
  async function receive(matches) {
    const deadline = performance.now() + 15000;
    do {
      const bytes = (await receipt.stat()).size - offset;
      if (bytes > 0) {
        const data = Buffer.alloc(bytes);
        const { bytesRead } = await receipt.read(data, 0, bytes, offset);
        const end = data.subarray(0, bytesRead).lastIndexOf(10) + 1;
        offset += end;
        const match = data.subarray(0, end).toString('utf8').split('\n').filter(Boolean).map(JSON.parse).find(matches);
        if (match) return match;
      }
      await delay(5);
    } while (performance.now() < deadline);
    assert.fail('The plugin did not receive the expected notification');
  }
  const call = id => ({ id: `fc_${id}`, type: 'function_call', name: 'list_works', call_id: id, arguments: '{}' });
  async function measure(count) {
    let index = fixture.requests.length;
    const { task_id: task } = await command({ op: 'create', profile: 'interactive', message: 'Check the available Work.' });
    await providerRequest(index);
    for (let start = 0; start < count; start += 64) {
      fixture.finish(index, { output: Array.from({ length: Math.min(count - start, 64) },
        (_, item) => call(`prior_${task}_${start + item}`)) });
      await providerRequest(++index);
    }
    fixture.finish(index, { text: 'The prior Work checks are complete.' });
    await taskIdle(fixture.running.service, task, 30000);
    await receive(event => event.type === 'task_changed' && event.task_id === task && event.payload?.phase === 'idle');
    const summary = 'The previous Work checks completed.';
    await command({ op: 'compact', task_id: task, summary });
    await fixture.restart();

    const samples = [];
    for (let trial = 0; trial < 8; trial++) {
      index = fixture.requests.length;
      const identity = `measured_${task}_${trial}`;
      const started = performance.now();
      await command({ op: 'send', task_id: task, message: 'Check the available Work again.' });
      const model = await providerRequest(index);
      assert.ok(model.input.input.some(item => JSON.stringify(item).includes(summary)));
      assert.ok(model.input.input.every(item => !item.call_id?.startsWith('prior_')));
      const completed = performance.now();
      fixture.finish(index, { output: [call(identity)] });
      const event = await receive(event => event.type === 'tool_completed' && event.payload?.call_id === identity);
      const notified = performance.now();
      assert.equal(event.task_id, task);
      assert.equal(event.payload.requested.id, identity);
      assert.equal(event.payload.authorized.id, identity);
      assert.equal(event.payload.error, false);
      const next = await providerRequest(index + 1);
      assert.ok(next.input.input.some(item => item.type === 'function_call_output' && item.call_id === identity));
      fixture.finish(index + 1, { text: 'The Work check is complete.' });
      await taskIdle(fixture.running.service, task, 30000);
      samples.push({ notice: notified - completed, turn: performance.now() - started });
    }
    const median = name => samples.slice(1).map(sample => sample[name]).sort((a, b) => a - b)[3];
    return { notice: median('notice'), turn: median('turn'), firstTurn: samples[0].turn };
  }
  const smallCount = 16;
  const largeCount = 4096;
  const small = await measure(smallCount);
  const large = await measure(largeCount);
  assert.ok(large.notice < 3 * small.notice + 20,
    `Tool result notification took ${small.notice.toFixed(1)} ms with ${smallCount} older calls and ${large.notice.toFixed(1)} ms with ${largeCount}`);
  assert.ok(large.turn < small.turn + 75,
    `The complete turn took ${small.turn.toFixed(1)} ms with ${smallCount} older calls and ${large.turn.toFixed(1)} ms with ${largeCount}`);
  assert.ok(large.firstTurn < 2 * small.firstTurn + 70,
    `The first turn after restart grew from ${small.firstTurn.toFixed(1)} ms to ${large.firstTurn.toFixed(1)} ms`);
});

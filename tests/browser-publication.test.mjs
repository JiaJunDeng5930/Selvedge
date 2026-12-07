import test from 'node:test';
import assert from 'node:assert/strict';
import { browserFixture } from './fixtures/browser.mjs';
import { defaultConfig, validateConfig } from '../host/config.mjs';
import { events } from '../host/network.mjs';
import { startServer } from '../host/server.mjs';
import { home, taskIdle } from './support.mjs';
import { observeConnection } from '../host/public/connection.mjs';

test('opening the browser reads a conversation history only when that conversation becomes visible', async t => {
  const { page, command, running } = await browserFixture(t);
  const message = 'Selected conversation before the browser opened';
  const { task_id: selected } = await command({ op: 'create', profile: 'demo', message });
  const { task_id: unrelated } = await command({ op: 'create_idle', profile: 'demo' });
  await command({ op: 'send', task_id: unrelated, message: 'Unrelated conversation history primer' });
  const [{ task }] = await Promise.all([taskIdle(running.service, selected), taskIdle(running.service, unrelated)]);
  const snapshotPath = '/api/browser/state';
  const startupReads = [];
  let recordingStartup = false;
  page.on('request', request => {
    const url = new URL(request.url());
    if (recordingStartup && url.pathname === snapshotPath && url.searchParams.has('history')) startupReads.push(url.href);
  });
  const entry = page.getByRole('navigation', { name: 'Task tree', exact: true })
    .getByRole('button', { name: task.title, exact: true });
  async function loadSidebar() {
    recordingStartup = true;
    const opened = page.waitForResponse(response => {
      const url = new URL(response.url());
      const headers = response.request().headers();
      return url.pathname === snapshotPath && !url.search && headers['x-selvedge-browser-outline'] === 'true' &&
        !Object.hasOwn(headers, 'x-selvedge-browser-sequence');
    }).then(response => response.body());
    try {
      const [, body] = await Promise.all([page.reload(), opened]);
      await entry.waitFor();
      return body;
    } finally { recordingStartup = false; }
  }
  const small = await loadSidebar();
  const outline = JSON.parse(small);
  assert.ok(outline.program.tasks.some(row => row.id === selected));
  assert.ok(outline.program.tasks.every(row => !Object.hasOwn(row, 'context')));
  const state = async headers => {
    const response = await fetch(running.address + snapshotPath, {
      headers: { authorization: `Bearer ${running.token}`, ...headers },
    });
    assert.equal(response.status, 200);
    return response.json();
  };
  const complete = await state({});
  assert.ok(Object.hasOwn(complete.program.tasks.find(row => row.id === selected), 'context'));
  const { task_id: introduced } = await command({ op: 'create_idle', profile: 'demo' });
  const introducedRow = observation => observation.updates.flatMap(update => update.tasks)
    .find(row => Number(row.id) === introduced).value;
  const cursor = { 'x-selvedge-browser-sequence': String(complete.sequence) };
  assert.ok(Object.hasOwn(introducedRow(await state(cursor)), 'context'));
  assert.ok(!Object.hasOwn(introducedRow(await state({
    ...cursor, 'x-selvedge-browser-outline': 'true',
  })), 'context'));
  const backgroundMessage = 'Unrelated transcript text. '.repeat(400);
  await command({ op: 'send', task_id: unrelated, message: backgroundMessage });
  await taskIdle(running.service, unrelated);
  const large = await loadSidebar();
  assert.deepEqual(startupReads, [], 'The sidebar opens without requesting a conversation transcript');
  assert.ok(large.length - small.length < Buffer.byteLength(backgroundMessage),
    'Growing a closed conversation must not add its transcript to the page load');

  const captured = Promise.withResolvers();
  const release = Promise.withResolvers();
  t.after(() => release.resolve());
  const scope = url => url.pathname === snapshotPath && url.searchParams.get('history') === String(selected);
  let first = true;
  await page.route(scope, async route => {
    if (!first) return route.continue();
    first = false;
    const response = await route.fetch();
    captured.resolve();
    await release.promise;
    await route.fulfill({ response });
  });
  await entry.click();
  await captured.promise;
  await page.getByText('正在加载对话…', { exact: true }).waitFor();
  const detailsButton = page.getByRole('button', { name: '任务详情', exact: true });
  await detailsButton.click();
  const details = page.getByRole('complementary', { name: '任务详情', exact: true });
  await details.getByText('运行信息', { exact: true }).waitFor();
  assert.equal(await details.getByText('这条对话已不存在', { exact: true }).count(), 0);
  await details.getByRole('button', { name: '关闭任务详情', exact: true }).click();
  const appended = 'Arrived while the selected history was in flight';
  await command({ op: 'send', task_id: selected, message: appended });
  await taskIdle(running.service, selected);
  release.resolve();
  const timeline = page.getByRole('region', { name: 'Conversation', exact: true });
  await timeline.getByText(message, { exact: true }).first().waitFor();
  await timeline.getByText(appended, { exact: true }).first().waitFor();
});

test('the board follows other commits and recovers an acknowledged write when its HTTP receipt is lost or stalled', async t => {
  const { page, command } = await browserFixture(t);
  await command({ op: 'board_settings', automatic: false, draft_profile: '' });
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();

  const dialog = page.getByRole('dialog', { name: '新建卡片', exact: true });
  const card = title => page.getByRole('article', { name: title, exact: true });
  async function submit(title) {
    await page.getByRole('button', { name: '新建卡片', exact: true }).click();
    await dialog.getByRole('textbox', { name: '标题', exact: true }).fill(title);
    await dialog.getByRole('button', { name: '创建卡片', exact: true }).click();
  }
  const initial = 'Initial card from another client';
  await command({ op: 'create_card', title: initial });
  await card(initial).waitFor();

  let stateReads = 0;
  page.on('request', request => {
    if (new URL(request.url()).pathname === '/api/browser/state') stateReads++;
  });
  const received = 'Card with a matching receipt';
  await submit(received);
  await card(received).waitFor();
  assert.equal(stateReads, 0, 'The matching command receipt already carries its committed state');

  const unrelated = 'Unrelated committed card';
  await command({ op: 'create_card', title: unrelated });
  await card(unrelated).waitFor();
  assert.ok(stateReads > 0, 'The browser still reads the state for a commit from another client');

  for (const outcome of ['stalled', 'lost']) {
    const title = `Committed card with a ${outcome} receipt`;
    const release = Promise.withResolvers();
    const delivered = Promise.withResolvers();
    t.after(() => release.resolve());
    const url = '**/api/browser/command';
    const holdReceipt = async route => {
      if (route.request().postDataJSON()?.command?.title !== title) return route.continue();
      try {
        const response = await route.fetch();
        assert.equal((await response.json()).reply.ok, true);
        if (outcome === 'lost') await route.abort('failed');
        else {
          await release.promise;
          await route.fulfill({ response });
        }
      } finally {
        delivered.resolve();
      }
    };
    await page.route(url, holdReceipt);
    const recovered = page.waitForResponse(async response =>
      new URL(response.url()).pathname === '/api/browser/state' && response.ok() && (await response.text()).includes(title));
    await submit(title);
    await recovered;
    release.resolve();
    await delivered.promise;
    await page.unroute(url, holdReceipt);
    if (outcome === 'lost') {
      await page.keyboard.press('Escape');
    }
    await dialog.waitFor({ state: 'hidden' });
    await card(title).waitFor();
  }
});

test('a stale browser confirms creation while synchronization waits and opens the committed conversation once', async t => {
  const { page, command, running } = await browserFixture(t);
  const stateEndpoint = url => url.pathname === '/api/browser/state' && !url.search;
  const stateRequested = Promise.withResolvers();
  const releaseState = Promise.withResolvers();
  t.after(() => releaseState.resolve());
  let delayed = true;
  let blockedReads = 0;
  await page.route(stateEndpoint, async route => {
    if (!delayed) return route.continue();
    blockedReads++;
    const olderState = await route.fetch();
    stateRequested.resolve();
    await releaseState.promise;
    return route.fulfill({ response: olderState });
  });

  const background = 'Unrelated conversation for the stale sidebar';
  const { task_id: backgroundId } = await command({ op: 'create', profile: 'demo', message: background });
  const { task: backgroundTask } = await taskIdle(running.service, backgroundId);
  await stateRequested.promise;
  for (let index = 0; index < 24; index++) await command({ op: 'create_idle', profile: 'demo' });

  const sidebar = page.getByRole('navigation', { name: 'Task tree', exact: true });
  const existing = sidebar.getByRole('button', { name: backgroundTask.title, exact: true });
  await existing.waitFor({ state: 'hidden' });
  const prompt = 'Create once from a stale browser';
  let submissions = 0;
  const creates = request => request.method() === 'POST' && new URL(request.url()).pathname === '/api/browser/command'
    && request.postDataJSON()?.command?.op === 'create';
  page.on('request', request => { if (creates(request)) submissions++; });
  const response = page.waitForResponse(response => creates(response.request()));
  await page.getByRole('combobox', { name: 'Task', exact: true }).fill(prompt);
  await page.getByRole('button', { name: '发送新对话', exact: true }).click();
  const receipt = await (await response).text();
  const { reply } = JSON.parse(receipt);
  assert.equal(reply.ok, true, receipt);
  assert.ok(!receipt.includes(backgroundTask.title), 'The confirmed creation does not carry the unrelated sidebar');

  await page.getByText('消息已提交，正在同步…', { exact: true }).waitFor();
  await existing.waitFor({ state: 'hidden' });
  assert.equal(blockedReads, 1, 'The receipt reuses the synchronization request already in flight');
  delayed = false;
  releaseState.resolve();
  await existing.waitFor();
  await page.getByRole('combobox', { name: 'Message', exact: true }).waitFor();
  await page.getByRole('region', { name: 'Conversation', exact: true }).getByText(prompt, { exact: true }).waitFor();
  await page.getByText('消息已提交，正在同步…', { exact: true }).waitFor({ state: 'hidden' });
  const { messages } = await command({ op: 'read', task_id: reply.result.task_id });
  assert.equal(messages.filter(message => message.role === 'user' && JSON.stringify(message).includes(prompt)).length, 1);
  assert.equal(submissions, 1);
});

test('a browser command marker identifies just its own durable commit', async t => {
  const directory = await home(t);
  const config = validateConfig({ ...defaultConfig, chatgpt: false, port: 0 });
  const running = await startServer({ home: directory, cwd: directory, config });
  t.after(() => running.close());
  const page = await fetch(running.url);
  const headers = { cookie: page.headers.get('set-cookie').split(';')[0], origin: running.address };
  const controller = new AbortController();
  const stream = await fetch(`${running.address}/api/events`, { headers, signal: controller.signal });
  const reader = events(stream.body, running.service.limits.frame_bytes);
  const next = async () => JSON.parse((await reader.next()).value);
  try {
    assert.equal((await next()).type, 'stream-state');
    const initial = await next();
    assert.equal(initial.type, 'commit');
    assert.equal(initial.browser_request_id, undefined);

    const id = '9ef97a10c037693a26e17b3ec523f9a9';
    const response = await fetch(`${running.address}/api/browser/command`, {
      method: 'POST', headers: { ...headers, 'content-type': 'application/json', 'x-selvedge-browser-request-id': id },
      body: JSON.stringify({ command: { op: 'create_card', title: 'Browser request' } }),
    });
    const body = await response.json();
    assert.equal(body.reply.ok, true, JSON.stringify(body.reply));
    const owned = await next();
    assert.equal(owned.type, 'commit');
    assert.equal(owned.sequence, body.sequence);
    assert.equal(owned.browser_request_id, id);

    const unrelated = await running.service.command({ op: 'create_card', title: 'Other request' });
    assert.equal(unrelated.reply.ok, true);
    const other = await next();
    assert.equal(other.type, 'commit');
    assert.equal(other.sequence, unrelated.sequence);
    assert.equal(other.browser_request_id, undefined);
  } finally {
    controller.abort();
    await reader.return().catch(error => { if (error.name !== 'AbortError') throw error; });
  }
});

test('browser command receipts stay small when older conversations and messages grow', async t => {
  const directory = await home(t);
  const config = validateConfig({ ...defaultConfig, chatgpt: false, port: 0,
    profiles: { fixture: { provider: 'echo', model: 'fixture' } } });
  const running = await startServer({ home: directory, cwd: directory, config });
  t.after(() => running.close());
  const { service } = running;
  const selected = await service.command({ op: 'create_idle', profile: 'fixture' });
  assert.equal(selected.reply.ok, true);
  const taskId = Number(selected.reply.result.task_id);
  const { reply: unrelated } = await service.command({ op: 'create_idle', profile: 'fixture' });
  assert.equal(unrelated.ok, true);
  const otherTask = unrelated.result.task_id;
  const cookie = (await fetch(running.url)).headers.get('set-cookie').split(';')[0];
  const headers = { cookie, origin: running.address };
  const state = async () => (await fetch(`${running.address}/api/browser/state`, { headers })).json();

  async function submit(command, after) {
    const sequence = after ?? (await state()).sequence;
    const response = await fetch(`${running.address}/api/browser/command`, {
      method: 'POST', headers: { ...headers, 'content-type': 'application/json',
        'x-selvedge-browser-sequence': String(sequence) },
      body: JSON.stringify({ command }),
    });
    const body = Buffer.from(await response.arrayBuffer());
    const { reply } = JSON.parse(body);
    assert.equal(reply.ok, true, body.toString());
    return body;
  }

  async function freezeAtCurrentSequence() {
    const body = await submit({ op: 'freeze', task_id: taskId });
    const { reply } = await service.command({ op: 'read', task_id: taskId });
    assert.equal(reply.result.task.status, 'frozen');
    return body.length;
  }

  const small = await freezeAtCurrentSequence();
  assert.equal((await service.command({ op: 'unfreeze', task_id: taskId })).reply.ok, true);
  const { sequence: beforeOtherMessage } = await state();
  const message = 'Unrelated conversation history. '.repeat(500);
  assert.equal((await service.command({ op: 'send', task_id: otherTask, message })).reply.ok, true);
  const lagged = await submit({ op: 'freeze', task_id: taskId }, beforeOtherMessage);
  assert.ok(!lagged.includes(message), 'A missing intervening commit must not put its message in this command receipt');
  const { reply: frozen } = await service.command({ op: 'read', task_id: taskId });
  assert.equal(frozen.result.task.status, 'frozen');
  await taskIdle(service, otherTask);
  assert.equal((await service.command({ op: 'unfreeze', task_id: taskId })).reply.ok, true);
  const large = await freezeAtCurrentSequence();
  assert.ok(large - small < Buffer.byteLength(message), 'The receipt must not copy the unrelated message');

  assert.equal((await service.command({ op: 'unfreeze', task_id: taskId })).reply.ok, true);
  const old = 'Earlier selected conversation message '.repeat(120);
  assert.equal((await service.command({ op: 'send', task_id: taskId, message: old })).reply.ok, true);
  await taskIdle(service, taskId);
  const current = 'New selected conversation message';
  const receipt = await submit({ op: 'send', task_id: taskId, message: current });
  assert.ok(!receipt.includes(old), 'Submitting one message must not retransmit the prior transcript');
  await taskIdle(service, taskId);
  const { reply } = await service.command({ op: 'read', task_id: taskId });
  assert.ok(JSON.stringify(reply.result.messages).includes(current), 'The new text is durably readable');
});

test('a state snapshot alone does not report a renewed event connection', async () => {
  const opened = Promise.withResolvers();
  const events = Promise.withResolvers();
  const controller = new AbortController();
  const snapshot = { namespace: 'fixture', sequence: 11 };
  let received = null;
  let ready = false;
  const connection = observeConnection({
    request: async () => snapshot,
    fetchEvents: () => { opened.resolve(); return events.promise; },
    signal: controller.signal,
    sequence: () => snapshot.sequence,
    namespace: () => snapshot.namespace,
    snapshot: value => { received = value; },
    ready: () => { ready = true; controller.abort(); },
  });
  await opened.promise;
  assert.equal(received, snapshot);
  assert.equal(ready, false);
  events.resolve(new Response(new ReadableStream()));
  await connection;
  assert.equal(ready, true);
});

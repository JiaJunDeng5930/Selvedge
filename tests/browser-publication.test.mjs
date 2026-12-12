import test from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';
import { defaultConfig, validateConfig } from '../host/config.mjs';
import { events } from '../host/network.mjs';
import { startServer } from '../host/server.mjs';
import { home, taskIdle } from './support.mjs';
import { observeConnection } from '../host/public/connection.mjs';

function conversationEntry(page, task) {
  return page.getByRole('navigation', { name: 'Task tree', exact: true })
    .locator(`[data-task-id="${task}"] > [data-task-tree-row] > button[data-semantic-key="open"]`);
}
async function beginReply(fixture, message) {
  const index = fixture.requests.length;
  const { task_id } = await fixture.command({ op: 'create', profile: fixture.profile, message });
  const deadline = Date.now() + 10_000;
  while (!fixture.requests[index] && Date.now() < deadline) await delay(10);
  assert.ok(fixture.requests[index], 'The conversation reaches the model');
  return task_id;
}
function assistantOutput(text) {
  return { type: 'message', role: 'assistant', content: [{ type: 'output_text', text }] };
}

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

test('a failed history read leaves the current draft and other conversations available', async t => {
  const { page, running, command } = await browserFixture(t);
  const prompt = 'The first page is temporarily unavailable.';
  const other = 'An independent task can still be opened.';
  const { task_id: selected } = await command({ op: 'create', profile: 'demo', message: prompt });
  const { task_id: second } = await command({ op: 'create', profile: 'demo', message: other });
  await Promise.all([taskIdle(running.service, selected), taskIdle(running.service, second)]);
  let attempts = 0;
  await page.route(url => url.pathname === '/api/browser/state' && url.searchParams.get('history') === String(selected),
    async route => {
      if (++attempts !== 1) return route.continue();
      const response = await route.fetch();
      await route.fulfill({ json: { ...await response.json(), task_id: second } });
    });
  await conversationEntry(page, selected).click();
  const retry = page.getByRole('button', { name: '重试加载', exact: true });
  await retry.waitFor();
  const editor = page.getByRole('main').getByRole('combobox', { name: 'Message', exact: true });
  const draft = 'The local answer has not been sent yet.';
  await editor.fill(draft);
  const reading = page.getByRole('region', { name: 'Conversation', exact: true });
  assert.equal(await reading.count(), 0, 'A misaddressed receipt cannot publish the selected history');
  assert.equal(attempts, 1, 'Editing the draft does not repeat the failed request');
  await conversationEntry(page, second).click();
  await reading.getByText(other, { exact: true }).first().waitFor();
  await conversationEntry(page, selected).click();
  await reading.getByText(prompt, { exact: true }).first().waitFor();
  assert.equal(await editor.inputValue(), draft);
  assert.equal(attempts, 2, 'The new visit can request its own history');
});

test('scrolling and retry preserve the passage and read only new records in either direction', { timeout: 60_000 }, async t => {
  const fixture = await browserFixture(t);
  const { page, running, command } = fixture;
  const { task_id: other } = await command({ op: 'create', profile: 'demo', message: 'Open the second document.' });
  await taskIdle(running.service, other);
  const id = await beginReply(fixture, 'Read an audit in both directions.');
  const text = number => `Audit entry ${number}.`;
  const size = 610;
  fixture.finish(0, { output: Array.from({ length: size }, (_, index) => assistantOutput(text(index + 1))) });
  await taskIdle(running.service, id);
  const reads = [];
  await page.route(url => url.pathname === '/api/browser/state' && url.searchParams.get('history') === String(id),
    async route => {
      const parameters = new URL(route.request().url()).searchParams;
      reads.push({ after: Number(parameters.get('after')), count: Number(parameters.get('limit')),
        start: Number(parameters.get('window_start')), size: Number(parameters.get('window_limit')) });
      if (reads.length === 2) return route.fulfill({ status: 503, json: { error: 'The requested page was unavailable.' } });
      return route.continue();
    });
  await conversationEntry(page, id).click();
  const reader = page.getByRole('region', { name: 'Conversation', exact: true });
  const item = number => reader.getByText(text(number), { exact: true });
  const editor = page.getByRole('main').getByRole('combobox', { name: 'Message', exact: true });
  await item(size).waitFor();
  await editor.fill('Keep this answer.');
  const wheel = async delta => {
    const viewport = await reader.boundingBox();
    await page.mouse.move(viewport.x + viewport.width / 2, viewport.y + viewport.height / 2);
    await page.mouse.wheel(0, delta);
  };
  const first = size - reads[0].count + 1;
  await wheel(-60_000);
  const retry = page.getByRole('button', { name: '重试加载', exact: true });
  await retry.waitFor();
  const offset = node => node.getBoundingClientRect().top - node.closest('[data-reading-root]').getBoundingClientRect().top;
  const initial = await item(first).evaluate(offset);
  assert.equal(await editor.inputValue(), 'Keep this answer.');
  assert.equal(reads.length, 2, 'The failed page stays local until the reader retries it');
  await retry.click();
  await item(first - 1).waitFor();
  await retry.waitFor({ state: 'hidden' });
  assert.deepEqual(reads[1], reads[2], 'Retry asks for the same committed interval');
  assert.equal(reads[2].after + reads[2].count, reads[0].after, 'Prepending does not download the existing suffix again');
  await page.waitForFunction(({ label, previous }) => {
    const node = [...document.querySelectorAll('[data-reading-root] p')].find(element => element.textContent === label);
    return node && Math.abs(node.getBoundingClientRect().top -
      node.closest('[data-reading-root]').getBoundingClientRect().top - previous) < 3;
  }, { label: text(first), previous: initial });
  await wheel(-60_000);
  await item(first - reads[2].count - 1).waitFor();
  const before = reads.at(-1);
  assert.ok(before.size <= 256);
  await wheel(60_000);
  await item(size).waitFor();
  const next = reads.at(-1);
  assert.equal(next.after, before.start + before.size, 'Scrolling forward reuses the resident prefix');
  assert.ok(reads.every(read => read.count <= 96 && read.size <= 256));
  const visible = await reader.getByText(/^Audit entry \d+\.$/).allTextContents();
  assert.deepEqual(visible, Array.from({ length: visible.length }, (_, index) => text(size - visible.length + index + 1)));
  assert.equal(await editor.inputValue(), 'Keep this answer.');

  // Scroll as a reader to a passage outside the initial page. A DOM layout
  // adjustment alone does not ask the reader to stop following the latest reply.
  const saved = item(size - 120);
  await wheel((await saved.evaluate(offset)) - 100);
  await page.waitForFunction(node => {
    const reader = node.closest('[data-reading-root]').getBoundingClientRect();
    return Math.abs(node.getBoundingClientRect().top - reader.top - 100) < 3;
  }, await saved.elementHandle());
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const position = await saved.evaluate(offset);
  await conversationEntry(page, other).click();
  await reader.getByText('Open the second document.', { exact: true }).first().waitFor();
  await conversationEntry(page, id).click();
  await saved.waitFor();
  assert.deepEqual([reads.at(-1).after, reads.at(-1).count], [next.start, next.size],
    'Reopening restores the saved range from the service');
  assert.ok(Math.abs(await saved.evaluate(offset) - position) < 3, 'The same line is still visible');
  assert.equal(await editor.inputValue(), 'Keep this answer.');
});

test('scrolling across hidden records lands on the adjacent visible reply and keeps a failed forward read local',
  { timeout: 60_000 }, async t => {
    const fixture = await browserFixture(t);
    const { page, running } = fixture;
    const id = await beginReply(fixture, 'Review the two halves of the report.');
    const report = section => Array.from({ length: 96 }, (_, index) => assistantOutput(`${section} paragraph ${index + 1}.`));
    const gap = Array.from({ length: 144 }, (_, index) => ({
      type: 'reasoning', id: `rs_${index}`, summary: [], encrypted_content: 'sealed reasoning',
    }));
    fixture.finish(0, { output: [...report('Earlier'), ...gap, ...report('Later')] });
    await taskIdle(running.service, id);
    const reads = [];
    await page.route(url => url.pathname === '/api/browser/state' && url.searchParams.get('history') === String(id),
      async route => {
        reads.push(Object.fromEntries(new URL(route.request().url()).searchParams));
        if (reads.length === 3) return route.fulfill({ status: 503, json: { error: 'The following page was unavailable.' } });
        return route.continue();
      });
    await conversationEntry(page, id).click();
    const reader = page.getByRole('region', { name: 'Conversation', exact: true });
    const earlier = reader.getByText('Earlier paragraph 96.', { exact: true });
    const later = reader.getByText('Later paragraph 1.', { exact: true });
    await later.waitFor();
    const inView = node => {
      const rect = node.getBoundingClientRect();
      const clip = node.closest('[data-reading-root]').getBoundingClientRect();
      return rect.top >= clip.top && rect.bottom <= clip.bottom;
    };
    await reader.getByRole('button', { name: '加载更早的记录' }).click();
    await earlier.waitFor();
    await page.waitForFunction(inView, await earlier.elementHandle());
    assert.equal(await later.count(), 0);
    assert.equal(reads.length, 2, 'The gap itself requires no traversal in the browser');
    await reader.press('End');
    const retry = page.getByRole('button', { name: '重试加载', exact: true });
    await retry.waitFor();
    await reader.press('End');
    await page.getByRole('button', { name: '返回最新消息', exact: true }).waitFor();
    assert.equal(reads.length, 3, 'The bottom of this page is still in the middle of the conversation');
    await retry.click();
    await later.waitFor();
    await page.waitForFunction(inView, await later.elementHandle());
    assert.deepEqual(reads[2], reads[3]);
    assert.equal(await earlier.count(), 0);
  });

test('turning back while a page is in flight keeps the passage at the newly selected end',
  { timeout: 60_000 }, async t => {
    const fixture = await browserFixture(t);
    const { page, running } = fixture;
    const id = await beginReply(fixture, 'Read an appendix in either direction.');
    const text = index => `Appendix paragraph ${index}.`;
    fixture.finish(0, { output: Array.from({ length: 550 }, (_, i) => assistantOutput(text(i + 1))) });
    await taskIdle(running.service, id);
    const reader = page.getByRole('region', { name: 'Conversation', exact: true });
    const earlier = reader.getByRole('button', { name: '加载更早的记录', exact: true });
    const reads = [];
    const blocked = Promise.withResolvers();
    const release = Promise.withResolvers();
    t.after(() => release.resolve());
    await page.route(url => url.pathname === '/api/browser/state' && url.searchParams.get('history') === String(id),
      async route => {
        const params = new URL(route.request().url()).searchParams;
        reads.push({ after: Number(params.get('after')), limit: Number(params.get('limit')) });
        if (reads.length !== 4) return route.continue();
        const response = await route.fetch();
        blocked.resolve();
        await release.promise;
        await route.fulfill({ response });
      });
    const paragraph = index => reader.getByText(text(index), { exact: true });
    await conversationEntry(page, id).click();
    await paragraph(550).waitFor();
    for (let i = 1; i <= 2; ++i) {
      await earlier.click();
      await paragraph(550 - 96 * i).waitFor();
    }
    await reader.evaluate(node => { node.scrollTop = 1; });
    await blocked.promise;
    await reader.evaluate(node => { node.scrollTop = 0; });
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    assert.equal(reads.length, 4, 'Finishing the last pixel of the same scroll keeps the requested page');
    await reader.press('End');
    try {
      await paragraph(550).waitFor();
      assert.equal(reads.length, 5);
      assert.ok(reads[4].after > reads[3].after, 'The later request can proceed before the earlier response arrives');
    } finally { release.resolve(); }
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    assert.ok(await paragraph(500).count());
    assert.equal(await paragraph(200).count(), 0);
    assert.equal(await page.getByRole('button', { name: '重试加载', exact: true }).count(), 0);
  });

test('a preview resolves by its original part even when completion falls outside the current page',
  { timeout: 60_000 }, async t => {
    const fixture = await browserFixture(t);
    const { page, running } = fixture;
    const reader = page.getByRole('region', { name: 'Conversation', exact: true });
    const other = await beginReply(fixture, 'A reply the reader never opened.');
    fixture.emit(0, 'Unopened preview.\n\n');
    const id = await beginReply(fixture, 'Read the first part now.');
    await conversationEntry(page, id).click();
    const first = 'A first published part.';
    const interrupted = 'A separate unfinished part.';
    const last = 'The final part of a long report.';
    fixture.emit(1, first + '\n\n', 0);
    fixture.emit(1, interrupted + '\n\n', 500);
    await reader.getByText(first, { exact: true }).waitFor();
    await reader.getByText(interrupted, { exact: true }).waitFor();
    const reads = [];
    page.on('request', request => {
      const url = new URL(request.url());
      if (url.pathname === '/api/browser/state' && url.searchParams.has('history')) reads.push(url.searchParams);
    });
    fixture.finish(0);
    await taskIdle(running.service, other);
    fixture.finish(1, { output: [assistantOutput(first),
      ...Array.from({ length: 300 }, (_, index) => assistantOutput(`Intermediate item ${index}.`)), assistantOutput(last)] });
    await taskIdle(running.service, id);
    await reader.getByText(last, { exact: true }).waitFor();
    await reader.getByText('回复已中断，仅在本次会话保留', { exact: true }).waitFor();
    assert.equal(await reader.getByText(first, { exact: true }).count(), 0, 'The committed reply has left the page');
    assert.equal(await reader.getByText(interrupted, { exact: true }).count(), 1, 'The missing part remains readable');
    assert.ok(reads.some(query => query.getAll('output').length === 2));
    assert.ok(reads.every(query => query.get('history') === String(id) && Number(query.get('limit')) <= 96));
    await conversationEntry(page, other).click();
    await reader.getByText('Unopened preview.', { exact: true }).waitFor();
    await conversationEntry(page, id).click();
    await reader.getByText(last, { exact: true }).waitFor();
    assert.equal(await reader.getByText(interrupted, { exact: true }).count(), 1);
    assert.equal(await reader.getByText(first, { exact: true }).count(), 0);
  });

test('leaving a streaming reply resolves each seen part without bringing its history back into the browser',
  { timeout: 60_000 }, async t => {
    const fixture = await browserFixture(t);
    const { page, running, command } = fixture;
    const elsewhere = 'Read this other conversation while waiting.';
    const { task_id: other } = await command({ op: 'create', profile: 'demo', message: elsewhere });
    await taskIdle(running.service, other);
    const id = await beginReply(fixture, 'Inspect a reply and come back after it finishes.');
    await conversationEntry(page, id).click();
    const reader = page.getByRole('region', { name: 'Conversation', exact: true });
    const first = 'This part will be committed.';
    const missing = 'Keep this uncommitted fragment.';
    const last = 'The end of the published document.';
    fixture.emit(0, first + '\n\n', 0);
    fixture.emit(0, missing + '\n\n', 500);
    await reader.getByText(first, { exact: true }).waitFor();
    await reader.getByText(missing, { exact: true }).waitFor();
    await conversationEntry(page, other).click();
    await reader.getByText(elsewhere, { exact: true }).first().waitFor();
    const reads = [];
    const capture = request => {
      const url = new URL(request.url());
      if (url.pathname === '/api/browser/state' && url.searchParams.get('history') === String(id))
        reads.push(url.searchParams);
    };
    page.on('request', capture);
    const resolved = page.waitForResponse(response => {
      const url = new URL(response.url());
      return url.pathname === '/api/browser/state' && url.searchParams.get('history') === String(id);
    });
    fixture.finish(0, { output: [assistantOutput(first),
      ...Array.from({ length: 300 }, (_, i) => assistantOutput(`Another passage ${i}.`)), assistantOutput(last)] });
    await taskIdle(running.service, id);
    const answer = await (await resolved).json();
    assert.deepEqual(answer.history, []);
    assert.ok(!Object.hasOwn(answer, 'tools'));
    assert.deepEqual(answer.outputs.map(part => part.committed).sort(), [false, true]);
    const editor = page.getByRole('main').getByRole('combobox', { name: 'Message', exact: true });
    await editor.fill('A draft on the other task.');
    page.off('request', capture);
    assert.equal(reads.length, 1);
    assert.equal(reads[0].get('limit'), '0');
    assert.equal(reads[0].getAll('output').length, 2);
    await conversationEntry(page, id).click();
    await reader.getByText(last, { exact: true }).waitFor();
    await reader.getByText('回复已中断，仅在本次会话保留', { exact: true }).waitFor();
    assert.equal(await reader.getByText(missing, { exact: true }).count(), 1);
    assert.equal(await reader.getByText(first, { exact: true }).count(), 0);
    await conversationEntry(page, other).click();
    await reader.getByText(elsewhere, { exact: true }).first().waitFor();
    assert.equal(await editor.inputValue(), 'A draft on the other task.');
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

test('a streamed paragraph stays readable while its committed page is in transit', async t => {
  const fixture = await browserFixture(t);
  const { page, running } = fixture;
  const task = await beginReply(fixture, 'Keep the report in view as it finishes.');
  await conversationEntry(page, task).click();
  const reader = page.getByRole('region', { name: 'Conversation', exact: true });
  const paragraph = 'The last visible paragraph of the report.';
  const conclusion = 'The recorded conclusion.';
  fixture.emit(0, paragraph + '\n\n');
  const preview = reader.getByText(paragraph, { exact: true });
  await preview.waitFor();

  const committed = Promise.withResolvers();
  const release = Promise.withResolvers();
  t.after(() => release.resolve());
  await page.route(url => url.pathname === '/api/browser/state' && url.searchParams.get('history') === String(task),
    async route => {
      const response = await route.fetch();
      committed.resolve();
      await release.promise;
      await route.fulfill({ response });
    });
  fixture.finish(0, { suffix: conclusion + '\n\n' });
  try {
    await taskIdle(running.service, task);
    await committed.promise;
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    assert.ok(await preview.isVisible(), 'The original paragraph remains visible until the reader receives the page');
    assert.equal(await reader.getByText(conclusion, { exact: true }).count(), 0);
    assert.equal(await reader.getByText('回复已中断，仅在本次会话保留', { exact: true }).count(), 0);
  } finally { release.resolve(); }
  await reader.getByText(conclusion, { exact: true }).waitFor();
  assert.equal(await preview.count(), 1);
});

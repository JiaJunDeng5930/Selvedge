import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { interactiveMarkdownFixture } from './fixtures/interactive-markdown.mjs';
import { browserFixture } from './fixtures/browser.mjs';
import { taskIdle } from './support.mjs';

async function until(observe, description) {
  const deadline = Date.now() + 10_000;
  do {
    const value = observe();
    if (value) return value;
    await delay(10);
  } while (Date.now() < deadline);
  throw new Error(`Timed out waiting for ${description}`);
}

test('HTTP and native agent search retain scoped original message locations across a restart', async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());
  const raw = async (command, status = 200) => {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers: { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' },
      body: JSON.stringify(command),
    });
    assert.equal(response.status, status);
    return response.json();
  };
  const command = async input => {
    const reply = await raw(input);
    assert.equal(reply.ok, true, JSON.stringify(reply));
    return reply.result;
  };
  const requestFor = marker => until(() => fixture.requests.find(request => !request.closed
    && JSON.stringify(request.input.input).includes(marker)), `model request containing ${marker}`);
  const complete = async (task, marker, text) => {
    const request = await requestFor(marker);
    fixture.finish(request.index, { text });
    return taskIdle(fixture.running.service, task);
  };
  const project = async name => {
    const root = path.join(fixture.root, name);
    await mkdir(root);
    return (await command({ op: 'create_project', name, workspace: { roots: [root] } })).project_id;
  };
  const projectA = await project('Alpha Project');
  const projectB = await project('Beta Project');
  const workA = (await command({ op: 'create_work', name: 'First Work' })).work_id;
  const workB = (await command({ op: 'create_work', name: 'Second Work' })).work_id;
  const records = [];
  const readable = item => {
    if (item.role === 'user') return { role: 'user',
      text: item.content.filter(part => part.type === 'text').map(part => part.text).join('') };
    assert.equal(item.role, 'model_context');
    assert.equal(item.content.type, 'provider_receipt');
    assert.equal(item.content.item.type, 'message');
    assert.equal(item.content.item.role, 'assistant');
    return { role: 'assistant', text: item.content.item.content.map(part => part.text).join('') };
  };
  const create = async (label, project_id, work_id) => {
    const message = `${label} user context before. 星河 NeEdLe user match. Context after.`;
    const { task_id } = await command({ op: 'create_work_task', work_id, profile: 'interactive',
      settings: { project_id }, message });
    const assistant = `${label} assistant context before. 星河 nEeDlE assistant match. Context after.`;
    const page = await complete(task_id, message, assistant);
    for (const [message_index, item] of page.messages.entries()) {
      if ((item.role === 'user' && readable(item).text === message) || (item.role === 'model_context' && item.content.type === 'provider_receipt'
          && item.content.item.type === 'message' && item.content.item.content[0].text === assistant)) {
        records.push({ task_id, message_index, ...readable(item), wire_role: item.role, project_id, work_id });
      }
    }
    return task_id;
  };
  const first = await create('First conversation', projectA, workA);
  await create('Second conversation', projectB, workA);
  await create('Third conversation', projectA, workB);
  assert.equal(records.length, 6, 'The real model transport must record each user and assistant message');
  await command({ op: 'send', task_id: first, message: 'Continue the oldest conversation without the keyword.' });
  await complete(first, 'Continue the oldest conversation', 'Later response without the keyword.');

  const expected = records.toSorted((left, right) => right.task_id - left.task_id || right.message_index - left.message_index);
  const identify = hits => hits.map(hit => [hit.task.id, hit.message_index, hit.role]);
  const rows = list => list.map(item => [item.task_id, item.message_index, item.role]);
  const search = args => command({ op: 'search_history', query: 'needle', ...args });
  const all = await search({});
  assert.deepEqual(identify(all.hits), rows(expected));
  assert.equal(all.has_more, false);
  assert.equal(all.next_after, null);
  for (const hit of all.hits) {
    const source = expected.find(item => item.task_id === hit.task.id && item.message_index === hit.message_index);
    assert.equal(hit.task.settings.project_id, source.project_id);
    assert.equal(hit.task.work_id, source.work_id);
    assert.equal(typeof hit.task.title, 'string');
    assert.match(hit.snippet, /needle/i);
    assert.equal(typeof hit.before, 'string');
    assert.equal(typeof hit.after, 'string');
    const original = await command({ op: 'read', task_id: hit.task.id, after: hit.message_index, limit: 1 });
    assert.equal(original.messages.length, 1);
    assert.equal(original.messages[0].role, source.wire_role);
    assert.deepEqual(readable(original.messages[0]), { role: hit.role, text: source.text });
  }
  const firstAssistant = all.hits.find(hit => hit.task.id === first && hit.role === 'assistant');
  assert.match(firstAssistant.before, /First conversation user/);
  assert.match(firstAssistant.after, /Continue the oldest conversation/);
  assert.deepEqual(identify((await search({ project_id: projectA })).hits), rows(expected.filter(item => item.project_id === projectA)));
  assert.deepEqual(identify((await search({ work_id: workA })).hits), rows(expected.filter(item => item.work_id === workA)));
  const intersection = await search({ project_id: projectA, work_id: workA });
  assert.deepEqual(identify(intersection.hits), rows(expected.filter(item => item.task_id === first)));
  assert.deepEqual(identify((await search({ query: '  星河  ' })).hits), rows(expected));
  const pageOne = await search({ limit: 3 });
  assert.equal(pageOne.has_more, true);
  assert.equal(typeof pageOne.next_after, 'number');
  const pageTwo = await search({ after: pageOne.next_after, limit: 3 });
  assert.deepEqual(identify([...pageOne.hits, ...pageTwo.hits]), rows(expected));
  assert.equal(pageTwo.next_after, null);
  for (const input of [{ query: ' \n ' }, { project_id: 999999 }, { work_id: 999999 }]) {
    const rejected = await raw({ op: 'search_history', query: 'needle', ...input }, 400);
    assert.equal(rejected.ok, false, JSON.stringify(rejected));
  }

  await fixture.restart();
  assert.deepEqual(await search({ project_id: projectA, work_id: workA }), intersection,
    'Reopening SQLite preserves searchable original message offsets and task metadata');
  const marker = 'Find the earlier discussion using the native search tool.';
  const scopedPage = await search({ project_id: projectA, work_id: workA, limit: 1 });
  const scopedRemainder = await search({ project_id: projectA, work_id: workA,
    cursor: scopedPage.next_cursor, limit: 1 });
  const { task_id: agent } = await command({ op: 'create', profile: 'interactive', message: marker });
  const request = await requestFor(marker);
  const tool = request.input.tools.find(tool => tool.name === 'search_history');
  assert.ok(tool, 'The actual provider request advertises the native search_history tool');
  assert.ok(tool.parameters.required.includes('query'));
  assert.ok(tool.parameters.properties.project_id);
  assert.ok(tool.parameters.properties.work_id);
  assert.ok(tool.parameters.properties.cursor);
  fixture.finish(request.index, { output: [{ type: 'function_call', call_id: 'search-original-history',
    name: 'search_history', arguments: JSON.stringify({ query: 'needle', project_id: projectA, work_id: workA,
      cursor: scopedPage.next_cursor, limit: 1 }) }] });
  const continuation = await until(() => fixture.requests.find(item => !item.closed
    && item.input.input.some(input => input.type === 'function_call_output' && input.call_id === 'search-original-history')),
  'the native tool result delivered to the model');
  const output = continuation.input.input.find(item => item.type === 'function_call_output' && item.call_id === 'search-original-history');
  const result = JSON.parse(output.output);
  assert.equal(result.is_error, false, JSON.stringify(result));
  assert.equal(result.value.ok, true, JSON.stringify(result.value));
  assert.deepEqual(result.value.result, scopedRemainder, 'HTTP and the agent tool accept the same continuation');
  fixture.finish(continuation.index, { text: 'Located the earlier conversation.' });
  await taskIdle(fixture.running.service, agent);
  assert.deepEqual(fixture.failures, []);
});

test('Search resumes at the original result across distant history blocks and intervening writes', async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());
  const command = async (input, status = 200) => {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers: { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' },
      body: JSON.stringify(input),
    });
    assert.equal(response.status, status);
    const reply = await response.json();
    assert.equal(reply.ok, status === 200, JSON.stringify(reply));
    return reply.result;
  };
  const finish = async (task, prompt, output) => {
    const request = await until(() => fixture.requests.find(entry => !entry.closed
      && JSON.stringify(entry.input.input).includes(prompt)), prompt);
    fixture.finish(request.index, { output: output.map(text => ({ type: 'message', role: 'assistant',
      content: [{ type: 'output_text', text }] })) });
    await taskIdle(fixture.running.service, task);
  };
  const query = 'Ledger citation';
  const prompt = `${query} for the archived entries.`;
  const { task_id } = await command({ op: 'create', profile: 'interactive', message: prompt });
  const output = Array.from({ length: 158 }, (_, index) =>
    `Archive entry ${index}${[12, 73, 157].includes(index) ? ` · ${query}` : ''}`);
  await finish(task_id, prompt, output);
  const search = options => command({ op: 'search_history', query, ...options });
  const positions = hits => hits.map(hit => [hit.task.id, hit.message_index, hit.snippet, hit.before, hit.after]);
  const original = await search({});
  assert.deepEqual(original.hits.map(hit => hit.snippet), [output[157], output[73], output[12], prompt]);
  assert.equal(original.hits[1].before, output[72]);
  assert.equal(original.hits[1].after, output[74]);
  const initial = await search({ limit: 1 });
  assert.equal(typeof initial.next_cursor, 'string');
  assert.deepEqual(positions(initial.hits), positions(original.hits.slice(0, 1)));

  const followup = 'Cross-check the existing archive.';
  await command({ op: 'send', task_id, message: followup });
  await finish(task_id, followup, [`${query} appended to the original task.`]);
  const newPrompt = `${query} in a newly created task.`;
  const { task_id: newTask } = await command({ op: 'create', profile: 'interactive', message: newPrompt });
  await finish(newTask, newPrompt, ['The new archive is ready.']);
  const fresh = await search({});
  assert.equal(fresh.hits[0].task.id, newTask);
  assert.match(fresh.hits[1].snippet, /appended to the original task/);

  await fixture.restart();
  const continued = await search({ cursor: initial.next_cursor, limit: 1 });
  assert.deepEqual(positions(continued.hits), positions(original.hits.slice(1, 2)));
  const last = await search({ cursor: continued.next_cursor, limit: 2 });
  assert.deepEqual(positions(last.hits), positions(original.hits.slice(2)));
  assert.equal(last.next_cursor, null);

  const titles = await search({ include_titles: true, limit: 1 });
  assert.equal(titles.hits[0].task.id, newTask);
  assert.equal(titles.hits[0].kind, 'title');
  const { task_id: lateTask } = await command({ op: 'create', profile: 'demo',
    message: `${query} written while reading title results.` });
  await taskIdle(fixture.running.service, lateTask);
  const lastTitle = await search({ include_titles: true, cursor: titles.next_cursor, limit: 1 });
  assert.equal(lastTitle.hits[0].kind, 'title');
  assert.equal(lastTitle.hits[0].task.id, task_id);
  const atMessageBoundary = await search({});
  await command({ op: 'send', task_id: lateTask, message: `${query} added after selecting the message position.` });
  await taskIdle(fixture.running.service, lateTask);
  const messages = await search({ include_titles: true, cursor: lastTitle.next_cursor });
  assert.equal(messages.hits[0].task.id, lateTask);
  assert.deepEqual(positions(messages.hits), positions(atMessageBoundary.hits));
  await command({ op: 'search_history', query, cursor: 'invalid' }, 400);
  const inflatedCursor = initial.next_cursor.replace(/[0-9]+/g, '9'.repeat(40));
  await command({ op: 'search_history', query, cursor: inflatedCursor }, 400);
  const inflatedPosition = initial.next_cursor.replace(/[0-9]+$/, '9'.repeat(40));
  await command({ op: 'search_history', query, cursor: inflatedPosition }, 400);
  await command({ op: 'search_history', query, cursor: initial.next_cursor, after: initial.next_after }, 400);
});

test('Search finds the displayed conversation title and lets the user retry a lost reply', async t => {
  const title = '极光排班计划';
  const fixture = await browserFixture(t, { taskTitle: () => title });
  const { page, command } = fixture;
  const prompt = 'Summarize last week’s availability.';
  const { task_id } = await command({ op: 'create', profile: fixture.profile, message: prompt });
  const modelRequest = await until(() => fixture.requests.find(entry => !entry.closed
    && JSON.stringify(entry.input.input).includes(prompt)), 'the conversation model request');
  fixture.finish(modelRequest.index, { text: 'The team is available Monday morning.' });
  await taskIdle(fixture.running.service, task_id);
  const tree = page.getByRole('navigation', { name: 'Task tree', exact: true });
  await tree.getByRole('button', { name: title, exact: true }).waitFor();
  await page.getByRole('button', { name: '搜索对话', exact: true }).click();
  const query = page.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  const submit = page.getByRole('button', { name: '搜索', exact: true });
  assert.equal(await submit.isDisabled(), true, 'A blank query cannot be submitted');
  const endpoint = '**/api/browser/command';
  let requests = 0;
  let finishReply;
  const untilReply = new Promise(resolve => { finishReply = resolve; });
  const dropReply = async route => {
    if (route.request().postDataJSON()?.command?.op !== 'search_history') return route.continue();
    requests++;
    await route.fetch();
    await untilReply;
    return route.abort('failed');
  };
  await page.route(endpoint, dropReply);
  try {
    await query.fill(title);
    await query.press('Enter');
    const pending = submit.and(page.locator('[aria-busy="true"]'));
    await pending.waitFor();
    assert.equal(await pending.evaluate(button => getComputedStyle(button, '::before').animationName), 'interactive-spin');
    assert.equal(await page.getByRole('status').filter({ hasText: /^正在搜索…$/u }).count(), 0);
    assert.equal(await submit.isDisabled(), true, 'A pending search disables repeated submission');
    await query.press('Enter');
    await until(() => requests, 'the search request');
  } finally { finishReply(); }
  await page.getByRole('status').filter({ hasText: '未能完成搜索，请重试。' }).waitFor();
  await page.unroute(endpoint, dropReply);
  assert.equal(requests, 1, 'Repeated Enter did not send another search');
  await submit.click();
  const match = page.getByRole('main').getByRole('button', { name: title, exact: true });
  await match.click();
  await page.getByRole('main').getByText('The team is available Monday morning.', { exact: true }).waitFor();
  const back = page.getByRole('button', { name: '返回搜索结果', exact: true });
  await back.click();
  await match.and(page.locator(':focus')).waitFor();
  assert.equal(await query.inputValue(), title);
  await tree.getByRole('button', { name: title, exact: true }).click();
  await page.getByRole('main').getByText('The team is available Monday morning.', { exact: true }).waitFor();
  assert.equal(await back.count(), 0, 'An ordinary sidebar visit has no return to search');
  await page.getByRole('button', { name: '新建对话', exact: true }).click();
  await page.getByRole('main').getByRole('combobox', { name: 'Task', exact: true }).waitFor();
  assert.equal(await page.getByText('This command is already pending.', { exact: true }).count(), 0);
});

test('Open conversation search recovers when the event connection returns', { timeout: 45000 }, async t => {
  const { browser, running } = await browserFixture(t);
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  t.after(() => page.close());
  await page.addInitScript(() => {
    const fetchRequest = window.fetch.bind(window);
    window.fetch = (input, init = {}) => {
      const url = new URL(input instanceof Request ? input.url : input, location.href);
      if (url.pathname !== '/api/events' || window.endFixtureStream) return fetchRequest(input, init);
      const controller = new AbortController();
      window.endFixtureStream = () => controller.abort();
      return fetchRequest(input, { ...init,
        signal: init.signal ? AbortSignal.any([init.signal, controller.signal]) : controller.signal });
    };
  });
  await page.goto(running.url);
  await page.getByRole('button', { name: '搜索对话', exact: true }).click();
  const query = page.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  const search = page.getByRole('button', { name: '搜索', exact: true });
  await query.fill('same keyword after reconnect');
  await search.and(page.locator(':enabled')).waitFor();
  const gate = Promise.withResolvers();
  try {
    await page.route('**/api/events?*', async route => {
      await gate.promise;
      await route.continue();
    });
    await page.evaluate(() => window.endFixtureStream());
    const reconnect = page.locator('[data-semantic-key="history-reconnect"]');
    await reconnect.waitFor();
    assert.ok(await search.isDisabled());
    assert.equal(await query.inputValue(), 'same keyword after reconnect');
    gate.resolve();
    await reconnect.waitFor({ state: 'hidden', timeout: 20000 });
    await search.click();
    await page.getByText('没有匹配结果', { exact: true }).waitFor();
    assert.equal(await query.inputValue(), 'same keyword after reconnect');
  } finally { gate.resolve(); }
});

test('Search gives the keyword room and keeps long scope choices usable on narrow screens', { timeout: 60000 }, async t => {
  const title = '季度复核的交付记录';
  const projectName = '季度复核与正式发布前需要逐项确认的文档归档项目';
  const workName = '负责整理季度复核材料以及核对发布计划的协作工作组';
  const fixture = await browserFixture(t, { taskTitle: () => title });
  const { page, command } = fixture;
  const root = path.join(fixture.root, 'release-review');
  await mkdir(root);
  const { project_id } = await command({ op: 'create_project', name: projectName, workspace: { roots: [root] } });
  const { work_id } = await command({ op: 'create_work', name: workName });
  const { task_id } = await command({ op: 'create_work_task', work_id, profile: fixture.profile,
    settings: { project_id }, message: 'Record the delivery requirements.' });
  const request = await until(() => fixture.requests[0], 'the scoped conversation request');
  fixture.finish(request.index, { text: 'Delivery checklist recorded.' });
  await taskIdle(fixture.running.service, task_id);

  await page.getByRole('button', { name: '搜索对话', exact: true }).click();
  const main = page.getByRole('main');
  const query = main.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  const project = main.getByRole('combobox', { name: '项目', exact: true });
  const work = main.getByRole('combobox', { name: '工作组', exact: true });
  const submit = main.getByRole('button', { name: '搜索', exact: true });
  await query.fill('季度复核');
  const bounds = async () => Promise.all([query, project, work, submit].map(control => control.boundingBox()));

  for (const width of [1280, 390, 320]) {
    await page.setViewportSize({ width, height: 820 });
    if (width < 600) await page.locator('[data-semantic-key="compact-header"]').waitFor();
    await project.selectOption('');
    await work.selectOption('');
    const [keyword, projectField, workField, action] = await bounds();
    assert.ok(projectField.width <= 96 && workField.width <= 96, 'Short scopes only use a compact width');
    if (width === 1280) {
      assert.ok(keyword.width >= 2 * (projectField.width + workField.width), 'The keyword gets most of the toolbar');
      assert.ok(Math.abs(keyword.y - action.y) <= 2, 'Search stays on the same row on desktop');
    } else {
      assert.ok(keyword.y + keyword.height <= projectField.y, 'The keyword moves to its own row at narrow widths');
      assert.ok([keyword, projectField, workField, action].every(box => box.height >= 44 && box.width >= 44),
        'All four controls retain touch targets');
    }

    await project.selectOption({ label: projectName });
    await work.selectOption({ label: workName });
    assert.equal(await project.locator('option:checked').textContent(), projectName);
    assert.equal(await work.locator('option:checked').textContent(), workName);
    assert.ok((await bounds()).every(box => box.x >= 0 && box.x + box.width <= width + 1),
      'Long selected scopes stay in view');
    assert.ok(await main.evaluate(node => node.scrollWidth <= node.clientWidth), 'The page has no horizontal overflow');
  }
  await submit.click();
  await main.getByRole('button', { name: title, exact: true }).waitFor();
});

test('Returning from a search hit restores its filtered results page and reading position', { timeout: 60000 }, async t => {
  const title = 'Archive reading fixture';
  const fixture = await browserFixture(t, { taskTitle: () => title });
  const { page, command } = fixture;
  const projectName = 'Archive project';
  const resultWork = 'Archive group';
  const sourceWork = 'Source group';
  const marker = '档案检索';
  const directory = path.join(fixture.root, 'archive');
  await mkdir(directory);
  const { project_id } = await command({ op: 'create_project', name: projectName, workspace: { roots: [directory] } });
  await command({ op: 'create_work', name: sourceWork });
  const { work_id } = await command({ op: 'create_work', name: resultWork });
  const prompt = 'Gather notes in the archive.';
  const { task_id } = await command({ op: 'create_work_task', work_id, profile: fixture.profile,
    settings: { project_id }, message: prompt });
  const request = await until(() => fixture.requests.find(entry => !entry.closed
    && JSON.stringify(entry.input.input).includes(prompt)), 'the archive model request');
  fixture.finish(request.index, { output: Array.from({ length: 45 }, (_, index) => ({
    type: 'message', role: 'assistant', content: [{ type: 'output_text',
      text: `${marker} ${index + 1}. ${'Searchable notes for the project archive. '.repeat(4)}` }],
  })) });
  await taskIdle(fixture.running.service, task_id);

  const main = page.getByRole('main');
  const query = main.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  const project = main.getByRole('combobox', { name: '项目', exact: true });
  const work = main.getByRole('combobox', { name: '工作组', exact: true });
  const previous = main.getByRole('button', { name: '上一页', exact: true });
  const next = main.getByRole('button', { name: '更多结果', exact: true });
  const back = main.getByRole('button', { name: '返回搜索结果', exact: true });
  const hit = main.getByRole('button', { name: /^Archive reading fixture · (用户|助手)$/u }).nth(16);
  const picker = page.getByRole('button', { name: /^对话范围 · / });
  const scope = page.getByRole('menu', { name: '对话范围', exact: true });
  await picker.click();
  await scope.getByRole('menuitemradio', { name: sourceWork, exact: true }).click();
  await page.getByRole('button', { name: `对话范围 · ${sourceWork}`, exact: true }).waitFor();
  const search = page.getByRole('button', { name: '搜索对话', exact: true });
  const enterSearch = async () => {
    if (!(await search.isVisible()))
      await page.getByRole('button', { name: '全局导航', exact: true }).click();
    await search.click();
  };
  await enterSearch();
  await project.selectOption({ label: projectName });
  await work.selectOption({ label: resultWork });
  await query.fill(marker);
  await query.press('Enter');
  await next.click();
  await previous.waitFor();
  const hitName = await hit.textContent();
  const checkSearch = async offset => {
    await hit.waitFor();
    await previous.waitFor();
    assert.equal(await main.locator('input[data-semantic-key="history-query"]').inputValue(), marker);
    const storedScopes = main.locator('select[data-semantic-key="history-scope"]');
    assert.equal(await storedScopes.nth(0).inputValue(), String(project_id));
    assert.equal(await storedScopes.nth(1).inputValue(), String(work_id));
    assert.equal(await hit.textContent(), hitName);
    assert.ok(Math.abs((await main.evaluate(node => node.scrollTop)) - offset) <= 2,
      'The search list returns to its previous scroll position');
  };
  const readPosition = async () => {
    await hit.scrollIntoViewIfNeeded();
    return hit.evaluate(node => {
      node.scrollIntoView({ block: 'center', behavior: 'instant' });
      return node.closest('main').scrollTop;
    });
  };

  for (const viewport of [{ width: 1280, height: 900 }, { width: 390, height: 844 }, { width: 844, height: 390 }]) {
    await page.setViewportSize(viewport);
    const offset = await readPosition();
    assert.ok(offset > 100, 'The selected result is well below the first visible results');
    await hit.click();
    if (viewport.width === 1280)
      await page.getByRole('button', { name: `对话范围 · ${resultWork}`, exact: true }).waitFor();
    await back.click();
    await hit.and(page.locator(':focus')).waitFor();
    await checkSearch(offset);
    if (viewport.width === 1280)
      await page.getByRole('button', { name: `对话范围 · ${sourceWork}`, exact: true }).waitFor();
  }

  const offset = await readPosition();
  await hit.click();
  await back.waitFor();
  await enterSearch();
  await checkSearch(offset);

  await next.click();
  await main.getByText(`${marker} 5.`, { exact: false }).first().waitFor();
  await previous.waitFor();
  assert.equal(await hit.count(), 0, 'The last page contains fewer results');
  await previous.click();
  await hit.waitFor();
  await previous.click();
  await previous.waitFor({ state: 'hidden' });
  await next.waitFor();

  await query.fill('档案');
  await query.press('Enter');
  await next.waitFor();
  assert.equal(await previous.count(), 0);
  assert.equal(await main.evaluate(node => node.scrollTop), 0);
});

test('A failed fourth search page keeps the third page and retries the same cursor', { timeout: 60000 }, async t => {
  const fixture = await browserFixture(t, { taskTitle: () => 'Search recovery archive' });
  const { page, command } = fixture;
  const query = '档案证据';
  const prompt = 'Read all the entries from the recovery archive.';
  const { task_id } = await command({ op: 'create', profile: fixture.profile, message: prompt });
  const request = await until(() => fixture.requests.find(entry => !entry.closed
    && JSON.stringify(entry.input.input).includes(prompt)), 'the recovery archive model request');
  fixture.finish(request.index, { output: Array.from({ length: 65 }, (_, index) => ({
    type: 'message', role: 'assistant', content: [{ type: 'output_text',
      text: `${query} entry ${index + 1}. ${'Read the archived evidence and confirm the number. '.repeat(3)}` }],
  })) });
  await taskIdle(fixture.running.service, task_id);

  const main = page.getByRole('main');
  const keyword = main.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  const more = main.getByRole('button', { name: '更多结果', exact: true });
  const previous = main.getByRole('button', { name: '上一页', exact: true });
  const focusedFirst = main.locator('[data-semantic-key="result"]').first().getByRole('button').first()
    .and(page.locator(':focus'));
  const entry = number => main.getByText(`${query} entry ${number}.`, { exact: false }).first();
  await page.getByRole('button', { name: '搜索对话', exact: true }).click();
  await keyword.fill(query);
  await keyword.press('Enter');
  await entry(65).waitFor();
  await more.click();
  await entry(45).waitFor();
  await focusedFirst.waitFor();
  await more.click();
  await entry(25).waitFor();

  const requested = [];
  const rejectFourth = Promise.withResolvers();
  const returnToThird = Promise.withResolvers();
  t.after(() => rejectFourth.resolve());
  t.after(() => returnToThird.resolve());
  await page.route('**/api/browser/command', async route => {
    const request = route.request().postDataJSON()?.command;
    if (request?.op !== 'search_history') return route.continue();
    requested.push(request.cursor);
    if (requested.length === 3) await returnToThird.promise;
    if (requested.length !== 1) return route.continue();
    await rejectFourth.promise;
    return route.fulfill({ status: 503, json: { error: 'temporary service failure' } });
  });
  await more.scrollIntoViewIfNeeded();
  const previousPosition = await main.evaluate(node => node.scrollTop);
  await more.click();
  await main.getByRole('status').filter({ hasText: '正在搜索对话…' }).waitFor();
  await entry(25).waitFor();
  assert.equal(await previous.isDisabled(), true);
  assert.equal(await more.isDisabled(), true);
  rejectFourth.resolve();

  const error = main.getByRole('status').filter({ hasText: '未能加载目标页，请重试。' });
  const retry = main.getByRole('button', { name: '重试加载此页', exact: true });
  await error.waitFor();
  await entry(25).waitFor();
  assert.equal(await entry(5).count(), 0);
  assert.equal(await previous.isEnabled(), true);
  assert.equal(await more.isEnabled(), true);
  assert.equal(await keyword.inputValue(), query);
  assert.ok(Math.abs((await main.evaluate(node => node.scrollTop)) - previousPosition) <= 2);
  assert.ok(await retry.evaluate(button => button.getBoundingClientRect().bottom <= innerHeight));
  await retry.click();
  await entry(5).waitFor();
  await focusedFirst.waitFor();
  assert.equal(typeof requested[0], 'string');
  assert.deepEqual(requested, [requested[0], requested[0]]);
  assert.equal(await error.count(), 0);
  await previous.click();
  await main.getByRole('status').filter({ hasText: '正在搜索对话…' }).waitFor();
  await keyword.focus();
  returnToThird.resolve();
  await entry(25).waitFor();
  assert.equal(await keyword.evaluate(node => node === document.activeElement), true);
});

test('returning to a search result keeps its title readable below the large-type query summary', { timeout: 30000 }, async t => {
  const { browser, running, command } = await browserFixture(t);
  const keyword = '发布前';
  for (let index = 1; index <= 8; index++) {
    await command({ op: 'create', profile: 'demo', message: `${keyword} 核对清单，第 ${index} 条记录。` });
  }
  const context = await browser.newContext({ viewport: { width: 420, height: 720 }, isMobile: true, hasTouch: true });
  const page = await context.newPage();
  await page.addInitScript(() => {
    document.addEventListener('readystatechange', () => document.documentElement.style.setProperty('font-size', '200%', 'important'), { once: true });
  });
  await page.goto(running.url);
  await page.getByRole('button', { name: '全局导航', exact: true }).tap();
  await page.getByRole('button', { name: '搜索对话', exact: true }).tap();
  const main = page.getByRole('main');
  const finder = main.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  await finder.fill(keyword);
  await finder.press('Enter');
  const result = main.locator('[data-semantic-key="result"]').nth(1);
  const hit = result.getByRole('button', { name: /用户$/ }).first();
  const firstResult = main.locator('[data-semantic-key="result"]').first().getByRole('button').first();
  await hit.waitFor();
  await finder.waitFor({ state: 'hidden' });
  await firstResult.and(page.locator(':focus')).waitFor();
  const firstHit = main.locator('[data-semantic-key="result"]').first().getByRole('button', { name: /用户$/ }).first();
  assert.ok(await firstHit.evaluate(button => button.getBoundingClientRect().bottom <= innerHeight));
  await main.getByRole('button', { name: '修改搜索条件', exact: true }).tap();
  await finder.and(page.locator(':focus')).waitFor();
  assert.equal(await finder.inputValue(), keyword);
  const refresh = Promise.withResolvers();
  let failRefresh = false;
  t.after(() => refresh.resolve());
  await page.route('**/api/browser/command', async route => {
    if (route.request().postDataJSON()?.command?.op !== 'search_history') return route.continue();
    await refresh.promise;
    if (failRefresh) return route.fulfill({ status: 503, json: { error: 'temporary service failure' } });
    return route.continue();
  });
  await main.getByRole('button', { name: '搜索', exact: true }).tap();
  await main.getByRole('status').filter({ hasText: '正在搜索对话…' }).waitFor();
  assert.equal(await finder.isVisible(), true);
  assert.equal(await hit.isDisabled(), true);
  refresh.resolve();
  await finder.waitFor({ state: 'hidden' });
  await firstResult.and(page.locator(':focus')).waitFor();
  assert.equal(await hit.isEnabled(), true);
  await result.evaluate(card => {
    const main = card.closest('main');
    const summary = main.querySelector('[data-semantic-key="history-query-summary"]');
    main.scrollTop += card.firstElementChild.getBoundingClientRect().top -
      main.getBoundingClientRect().top - summary.getBoundingClientRect().height + 25;
  });
  await hit.tap();
  await main.getByRole('button', { name: '返回搜索结果', exact: true }).tap();
  await hit.and(page.locator(':focus')).waitFor();
  const visibleTitle = await result.evaluate(card => {
    const summary = card.closest('main').querySelector('[data-semantic-key="history-query-summary"]');
    return card.firstElementChild.getBoundingClientRect().top >= summary.getBoundingClientRect().bottom - 1;
  });
  assert.equal(visibleTitle, true);
  await main.getByRole('button', { name: '修改搜索条件', exact: true }).tap();
  await finder.and(page.locator(':focus')).waitFor();
  failRefresh = true;
  await finder.press('Enter');
  const retry = main.getByRole('button', { name: '重试搜索', exact: true });
  await retry.waitFor();
  assert.equal(await finder.inputValue(), keyword);
  assert.equal(await hit.isEnabled(), true);
  assert.ok(await retry.evaluate(button => button.getBoundingClientRect().bottom <= innerHeight));
  failRefresh = false;
  await retry.tap();
  await firstResult.and(page.locator(':focus')).waitFor();
  assert.equal(await finder.isVisible(), false);
});

test('a short touch search visit gives history room until the user begins a reply', { timeout: 30000 }, async t => {
  const title = '发布现场备忘';
  const fixture = await browserFixture(t, { taskTitle: () => title });
  const { browser, running, command, profile } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: '把发布现场说明列出来。' });
  const request = await until(() => fixture.requests[0], 'the assistant reply');
  fixture.finish(request.index, { text: [
    '## 发布现场说明', ...Array.from({ length: 12 }, (_, index) => '核对现场操作 ' + index),
  ].join('\n\n') });
  await taskIdle(running.service, task_id);
  const context = await browser.newContext({ viewport: { width: 667, height: 375 }, hasTouch: true });
  t.after(() => context.close());
  const page = await context.newPage();
  await page.goto(running.url);
  const search = page.getByRole('button', { name: '搜索对话', exact: true }).filter({ visible: true });
  const global = page.getByRole('button', { name: '全局导航', exact: true }).filter({ visible: true });
  await search.or(global).first().waitFor();
  if (!await search.count()) await global.tap();
  await search.tap();
  const main = page.getByRole('main');
  const query = main.getByRole('searchbox');
  await query.fill('发布现场说明');
  await query.press('Enter');
  const result = main.getByRole('button', { name: title + ' · 助手', exact: true });
  await result.tap();
  const reply = main.getByRole('combobox', { name: 'Message', exact: true });
  const reader = main.getByRole('region', { name: 'Conversation', exact: true });
  const toolbar = main.locator('[data-semantic-key="composer/actions"]');
  const readerHeight = () => reader.evaluate(node => node.clientHeight);
  await toolbar.waitFor({ state: 'hidden' });
  const readingHeight = await readerHeight();
  await reply.tap();
  await toolbar.waitFor();
  assert.ok(await readerHeight() + 25 <= readingHeight, 'The empty reply leaves more room for reading');
  await reply.fill('继续核对现场说明。');
  await main.getByRole('button', { name: '返回搜索结果', exact: true }).tap();
  await result.tap();
  await toolbar.waitFor();
  assert.equal(await reply.inputValue(), '继续核对现场说明。');
});

test('magnifying a reply keeps its visible status table across message boundaries', { timeout: 35000 }, async t => {
  const title = '上线检查手册';
  const query = '发布前实施清单';
  const passage = (keyword, checks) => [
    '## ' + keyword,
    Array.from({ length: checks }, (_, index) => '- [ ] **检查项 ' + (index + 1) + '：** ' +
      '核对当前屏幕上的操作和状态提示，记录正常路径和异常反馈。'.repeat(checks === 12 ? 3 : 1)).join('\n'),
    '## 状态表（两条记录，示例）',
    '| 阶段 | 状态 |\n| --- | --- |\n| 产品走查 | 待执行 |\n| 发布审批 | 待走查通过 |',
    ...Array.from({ length: 22 }, (_, index) => '其他发布记录 ' + index),
  ].join('\n\n');
  const fixture = await browserFixture(t, { taskTitle: () => title });
  const { browser, command, profile, running } = fixture;
  const shortQuery = '发布现场的简短清单';
  for (const [index, keyword, checks] of [[0, query, 12], [1, shortQuery, 3]]) {
    const { task_id } = await command({ op: 'create', profile, message: '整理上线检查。请列出交付前需要查验的事项。' });
    const request = await until(() => fixture.requests[index], 'the assistant reply');
    fixture.finish(request.index, { text: passage(keyword, checks) });
    await taskIdle(running.service, task_id);
  }
  for (const [width, tableOffset] of [[420, 78], [900, 78], [420, 244], [900, 328], [420, null], [900, null]]) {
    const page = await browser.newPage({ viewport: { width, height: 720 } });
    try {
      await page.goto(running.url);
      const search = page.getByRole('button', { name: '搜索对话', exact: true }).filter({ visible: true });
      const menu = page.getByRole('button', { name: '全局导航', exact: true }).filter({ visible: true });
      await search.or(menu).first().waitFor();
      if (!await search.count()) await menu.click();
      await search.click();
      const main = page.getByRole('main');
      const finder = main.getByRole('searchbox');
      await finder.fill(tableOffset === null ? shortQuery : query);
      await finder.press('Enter');
      await main.getByRole('button', { name: title + ' · 助手', exact: true }).click();
      const reader = main.getByRole('region', { name: 'Conversation', exact: true });
      const heading = await main.getByRole('heading', { name: '状态表（两条记录，示例）', exact: true }).elementHandle();
      const row = await main.getByRole('row', { name: '产品走查 待执行' }).elementHandle();
      const position = () => heading.evaluate(node =>
        node.getBoundingClientRect().top - node.closest('[data-reading-root]').getBoundingClientRect().top);
      await reader.hover({ position: { x: 94, y: 60 } });
      if (tableOffset === null) {
        await page.mouse.wheel(0, -600);
        await page.waitForFunction(({ row }) => {
          const reader = row.closest('[data-reading-root]');
          const viewport = reader.getBoundingClientRect();
          const first = reader.querySelector('[data-surface-role="user-message"]').getBoundingClientRect();
          const bounds = row.getBoundingClientRect();
          return reader.scrollTop === 0 && first.bottom > viewport.top &&
            bounds.top > viewport.top + 100 && bounds.bottom <= viewport.bottom;
        }, { row });
      } else {
        await page.mouse.wheel(0, await position() - tableOffset);
        await page.waitForFunction(({ heading, tableOffset }) =>
          Math.abs(heading.getBoundingClientRect().top -
            heading.closest('[data-reading-root]').getBoundingClientRect().top - tableOffset) < 5,
        { heading, tableOffset });
      }
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
      await page.waitForFunction(({ heading, row }) => {
        const viewport = heading.closest('[data-reading-root]').getBoundingClientRect();
        return parseFloat(getComputedStyle(row.firstElementChild).fontSize) >= 26 &&
          heading.getBoundingClientRect().top >= viewport.top - 1 &&
          row.getBoundingClientRect().bottom <= viewport.bottom;
      }, { heading, row });
    } finally {
      await page.close();
    }
  }
});

test('search opens a readable question above its highlighted match on narrow screens', { timeout: 30000 }, async t => {
  const title = '整理发布前检查清单';
  const question = '产品走查测试。请给出发布前检查清单，包含三条检查项、一个两行状态表和一段演示 JSON。只回复文本，不要改动文件。';
  const identifierTitle = '发布排查 VPSUX10BLONGREFERENCE';
  const identifierQuestion = '请核实访问配置，列出发布前应当检查的事项。';
  const fixture = await browserFixture(t, { taskTitle: prompt => prompt.includes('核实访问配置') ? identifierTitle : title });
  const { page, command, requests, profile, finish, running } = fixture;
  for (const message of [question, identifierQuestion]) {
    const { task_id } = await command({ op: 'create', profile, message });
    const request = await until(() => requests.find(entry => !entry.closed), 'the reply to the test question');
    const checks = Array.from({ length: 18 }, (_, index) => `核对项 ${index + 1}，记录看到的实际结果。`);
    finish(request.index, { text: [...checks, '```json\n{"checked":true}\n```'].join('\n\n') });
    await taskIdle(running.service, task_id);
  }
  const main = page.getByRole('main');
  await page.getByRole('button', { name: '搜索对话', exact: true }).click();
  const finder = main.getByRole('searchbox');
  await finder.fill('发布前');
  await finder.press('Enter');
  await main.getByRole('button', { name: title + ' · 用户', exact: true }).waitFor();
  await finder.and(page.locator(':focus')).waitFor();
  for (const [width, height, textScale, expectedTitle, expectedQuestion] of [
    [320, 568, 100, title, question], [420, 720, 200, title, question],
    [420, 720, 200, identifierTitle, identifierQuestion],
  ]) {
    await page.setViewportSize({ width, height });
    await page.evaluate(scale => document.documentElement.style.setProperty('font-size', scale + '%', 'important'), textScale);
    const match = main.getByRole('button', { name: expectedTitle + ' · 用户', exact: true });
    await match.press('Enter');
    await page.waitForFunction(() => CSS.highlights?.has('selvedge-history-match'));
    const original = main.locator('[data-reading-anchor] .markdown').getByText(expectedQuestion, { exact: true });
    const placement = await original.evaluate(node => {
      const readerElement = node.closest('[data-reading-root]');
      const reader = readerElement.getBoundingClientRect();
      const bubble = node.closest('[data-surface-role="user-message"]').getBoundingClientRect();
      const range = document.createRange();
      range.selectNodeContents(node);
      const lines = Array.from(range.getClientRects()).filter(rect => rect.width > 0 && rect.height > 0);
      return { top: reader.top, bottom: reader.bottom,
        readerWidth: reader.width, bubbleWidth: bubble.width, bubbleRight: bubble.right, readerRight: reader.right,
        lines: lines.map(({ top, bottom }) => ({ top, bottom })) };
    });
    assert.ok(placement.lines.length > 1 && placement.lines.every(line =>
      line.top >= placement.top && line.bottom <= placement.bottom), JSON.stringify(placement));
    if (width === 420 && expectedTitle === title) {
      assert.ok(placement.bubbleWidth >= placement.readerWidth * .87 &&
        placement.bubbleRight <= placement.readerRight, JSON.stringify(placement));
    }
    const heading = main.getByRole('heading', { name: expectedTitle, exact: true });
    assert.ok(await heading.evaluate(node => {
      const text = document.createTreeWalker(node, NodeFilter.SHOW_TEXT).nextNode();
      const lines = new Map();
      const range = document.createRange();
      const bounds = node.getBoundingClientRect();
      for (let index = 0; index < text.length; index++) {
        range.setStart(text, index);
        range.setEnd(text, index + 1);
        const { top, right, bottom } = range.getBoundingClientRect();
        if (right > bounds.right + 1 || bottom > bounds.bottom + 1) return false;
        lines.set(top, (lines.get(top) ?? 0) + 1);
      }
      return Array.from(lines.values()).every(count => count > 1);
    }), 'The complete title is visible without a single-character line');
    const reader = main.locator('[data-reading-root]');
    const scrollTop = await reader.evaluate(node => node.scrollTop);
    await page.keyboard.press('Tab');
    const latest = main.getByRole('button', { name: '返回最新消息', exact: true });
    await latest.and(page.locator(':focus')).waitFor();
    assert.equal(await reader.evaluate(node => node.scrollTop), scrollTop,
      'Tab reaches a visible action without scrolling away from the original question');
    assert.ok(await latest.evaluate(button => {
      const reader = button.closest('[data-page-region="timeline-content"]').querySelector('[data-reading-root]');
      const tooltip = getComputedStyle(button, '::after');
      const top = parseFloat(tooltip.top) + parseFloat(tooltip.marginTop);
      return top >= reader.getBoundingClientRect().bottom - 1;
    }), 'The return hint leaves the original message unobstructed');
    if (width === 420 && expectedTitle === title) {
      const code = reader.getByRole('toolbar', { name: '代码操作', exact: true });
      await code.scrollIntoViewIfNeeded();
      for (const name of ['复制代码', '代码换行']) {
        const control = code.getByRole('button', { name, exact: true });
        assert.ok(await control.evaluate(node => {
          const text = [...node.childNodes].find(child => child.nodeType === Node.TEXT_NODE);
          const range = document.createRange();
          range.selectNodeContents(text);
          const box = node.getBoundingClientRect();
          const lines = [...range.getClientRects()].filter(rect => rect.width > 0);
          return lines.length === 1 && lines[0].left >= box.left && lines[0].right <= box.right;
        }), name);
      }
      await code.getByRole('button', { name: '代码换行', exact: true }).click();
      assert.equal(await code.getByRole('button', { name: '取消换行', exact: true }).getAttribute('aria-pressed'), 'true');
    }
    await main.getByRole('button', { name: '返回搜索结果', exact: true }).click();
    await match.and(page.locator(':focus')).waitFor();
  }

  const fresh = await fixture.browser.newContext({ viewport: { width: 420, height: 720 } });
  t.after(() => fresh.close());
  const loadingPage = await fresh.newPage();
  const heldHistory = Promise.withResolvers();
  const historyStarted = Promise.withResolvers();
  t.after(() => heldHistory.resolve());
  await loadingPage.route(url => url.pathname === '/api/browser/state' && url.searchParams.has('history'), async route => {
    historyStarted.resolve();
    await heldHistory.promise;
    await route.continue();
  });
  await loadingPage.goto(running.url);
  await loadingPage.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await loadingPage.getByRole('button', { name: '全局导航', exact: true }).click();
  await loadingPage.getByRole('button', { name: '搜索对话', exact: true }).click();
  const loadingMain = loadingPage.getByRole('main');
  const loadingQuery = loadingMain.getByRole('searchbox');
  await loadingQuery.fill('发布前');
  await loadingQuery.press('Enter');
  await loadingMain.getByRole('button', { name: title + ' · 用户', exact: true }).press('Enter');
  await historyStarted.promise;
  await loadingMain.getByText('正在加载对话…', { exact: true }).waitFor();
  const detail = loadingMain.getByRole('button', { name: '任务详情', exact: true });
  await loadingPage.keyboard.press('Tab');
  await detail.and(loadingPage.locator(':focus')).waitFor();
  heldHistory.resolve();
  await loadingPage.waitForFunction(() => CSS.highlights?.has('selvedge-history-match'));
  await loadingMain.getByText(question, { exact: true }).waitFor();
  assert.ok(await detail.evaluate(button => document.activeElement === button),
    'The search match preserves the focus chosen while its history was loading');
});

test('A search result opens and highlights a deep visible match while later replies render', { timeout: 60000 }, async t => {
  const title = 'Conversation reading fixture';
  const fixture = await browserFixture(t, { taskTitle: () => title });
  const { page, command } = fixture;
  const marker = '追加式数据集';
  const enteredQuery = `　${marker}　`;
  const firstPrompt = 'Start a conversation with a long introduction.';
  const { task_id } = await command({ op: 'create', profile: fixture.profile, message: firstPrompt });
  const requestFor = prompt => until(() => fixture.requests.find(entry => !entry.closed
    && JSON.stringify(entry.input.input).includes(prompt)), `the model request for ${prompt}`);
  const longText = (prefix, count) => Array.from({ length: count }, (_, index) =>
    `${prefix} ${index + 1}. ${'Text with enough detail to wrap across multiple lines. '.repeat(8)}`).join('\n\n');
  const calculator = [
    '```selvedge-ui',
    '<ui id="budget">',
    '<state id="seats" type="integer" initial={5} min={1} max={20} />',
    '<slider id="seat-slider" bind="seats" label="Budget seats" />',
    `<button id="follow-up" label="Prepare a question" action="draft" message="${marker}" />`,
    '</ui>',
    '```',
  ].join('\n');
  const visibleMatch = `The audit record uses **${marker}** to keep the earlier entries readable. [Read the record](https://example.com/record).`;
  fixture.finish((await requestFor(firstPrompt)).index, { text: [calculator, longText('Introduction', 48),
    '## Audit record', visibleMatch, longText('Audit details', 24)].join('\n\n') });
  const history = await taskIdle(fixture.running.service, task_id);
  const index = history.messages.findIndex(message => JSON.stringify(message).includes(visibleMatch));
  assert.ok(index >= 0, 'The real conversation contains the selected message');
  const livePrompt = 'Add a long follow-up to the budget.';
  await command({ op: 'send', task_id, message: livePrompt });
  const live = await requestFor(livePrompt);
  fixture.emit(live.index, longText('Live follow-up', 25));

  const timelineSelector = `[data-reading-root][data-task-id="${task_id}"]`;
  const timeline = page.locator(timelineSelector);
  const atLatest = () => page.waitForFunction(selector => {
    const root = document.querySelector(selector);
    return root && root.scrollHeight - root.clientHeight - root.scrollTop <= 2;
  }, timelineSelector);
  const tree = page.getByRole('navigation', { name: 'Task tree', exact: true });
  await tree.getByRole('button', { name: title, exact: true }).click();
  await timeline.getByRole('slider', { name: 'Budget seats', exact: true }).waitFor();
  await timeline.getByText(/Live follow-up 25/).waitFor();
  await atLatest();

  await page.getByRole('button', { name: '搜索对话', exact: true }).click();
  const query = page.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  await query.fill(enteredQuery);
  await query.press('Enter');
  const hit = page.getByRole('main').getByRole('button', { name: `${title} · 助手`, exact: true });
  await hit.press('Enter');
  const keyword = timeline.getByText(marker, { exact: true });
  await keyword.waitFor();
  const highlighted = () => page.waitForFunction(({ task, marker }) => {
    const root = document.querySelector(`[data-reading-root][data-task-id="${task}"]`);
    const range = Array.from(CSS.highlights.values()).flatMap(highlight => [...highlight])
      .find(range => range.toString() === marker
        && range.startContainer.parentElement.closest('p')?.textContent.startsWith('The audit record uses'));
    if (!root || !range || !root.contains(range.startContainer)) return false;
    const viewport = root.getBoundingClientRect(), bounds = range.getBoundingClientRect();
    return bounds.top >= viewport.top && bounds.bottom <= viewport.bottom;
  }, { task: task_id, marker });
  const matchedMessage = timeline.getByRole('article', { name: 'Message', exact: true })
    .filter({ hasText: 'The audit record uses' });
  const isInViewport = node => {
    const viewport = node.closest('[data-reading-root]')?.getBoundingClientRect();
    const match = node.getBoundingClientRect();
    return Boolean(viewport && match.top >= viewport.top && match.bottom <= viewport.bottom);
  };
  await highlighted();
  await page.setViewportSize({ width: 390, height: 844 });
  await highlighted();
  const completion = longText('Finished follow-up', 30);
  fixture.emit(live.index, '\n\n' + completion);
  fixture.finish(live.index, {});
  await taskIdle(fixture.running.service, task_id);
  await timeline.getByText(/Finished follow-up 30/).waitFor();
  assert.equal(await keyword.evaluate(isInViewport), true, 'The search match stays in view as later replies arrive');

  const scrolledPast = previous => page.waitForFunction(({ selector, previous }) => {
    const root = document.querySelector(selector);
    return root && root.scrollTop > previous;
  }, { selector: timelineSelector, previous });
  await matchedMessage.and(page.locator(':focus-visible')).waitFor();
  const arrived = await timeline.evaluate(root => root.scrollTop);
  await page.keyboard.press('PageDown');
  await scrolledPast(arrived);
  const afterPaging = await timeline.evaluate(root => root.scrollTop);
  await timeline.hover();
  await page.mouse.wheel(0, 180);
  await scrolledPast(afterPaging);

  await page.getByRole('button', { name: '返回搜索结果', exact: true }).click();
  await hit.and(page.locator(':focus')).waitFor();
  assert.equal(await page.locator('input[data-semantic-key="history-query"]').inputValue(), enteredQuery);
  await hit.press('Enter');
  await highlighted();
  await matchedMessage.and(page.locator(':focus-visible')).waitFor();
  await page.keyboard.press('Tab');
  const focusedControl = matchedMessage.getByRole('link', { name: 'Read the record', exact: true })
    .and(page.locator(':focus'));
  await focusedControl.waitFor();
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  assert.equal(await focusedControl.evaluate(isInViewport), true, 'Tab reveals the focused control in the matched message');
  await page.getByRole('button', { name: '返回最新消息', exact: true }).click();
  await atLatest();
});

test('A stalled first connection keeps its failure and reconnect control across automatic attempts', async t => {
  const { browser, running } = await browserFixture(t);
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  t.after(() => page.close());
  const attempts = [];
  let recover = false;
  await page.route('**/api/browser/state', route => {
    if (recover) return route.continue();
    // Hold requests so the test can observe the UI during each attempt.
    attempts.push(route);
  });
  await page.goto(running.url);
  await page.getByRole('status').filter({ hasText: /^正在连接 Selvedge…$/u }).waitFor();
  const status = page.getByRole('status').filter({ hasText: /^无法连接到 Selvedge，正在自动重试。$/u });
  const retry = page.getByRole('button', { name: '立即重连', exact: true });
  // The first request ends when the browser's own deadline fires.
  await status.waitFor({ timeout: 25000 });
  await retry.focus();
  const control = await retry.elementHandle();
  const position = await retry.boundingBox();
  const main = page.getByRole('main');
  const failure = await main.innerText();
  for (const index of [1, 2]) {
    const attempt = await until(() => attempts[index], 'an automatic reconnection attempt');
    assert.equal(await status.isVisible(), true);
    assert.equal(await control.evaluate(node => node === document.activeElement), true);
    assert.deepEqual(await retry.boundingBox(), position);
    assert.equal(await main.innerText(), failure);
    if (index === 1) await attempt.abort('failed');
  }
  recover = true;
  await retry.click();
  await page.getByRole('navigation', { name: 'Global navigation', exact: true }).waitFor({ timeout: 10000 });
});

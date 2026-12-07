import test from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';

async function until(observe, detail) {
  const deadline = Date.now() + 8000;
  do {
    const value = await observe();
    if (value != null && value !== false) return value;
    await delay(25);
  } while (Date.now() < deadline);
  assert.fail(detail);
}

function requestFor(fixture, text, after = -1) {
  return until(() => fixture.requests.find(request => request.index > after && !request.closed &&
    request.input.input.some(item => item.role === 'user' && JSON.stringify(item.content).includes(text))),
  `Expected a model request containing ${text}`);
}

test('a card can select a workflow entrance as soon as an unpin is published', { timeout: 60000 }, async t => {
  const { command, page, profile } = await browserFixture(t);
  const name = 'Card workflow entrance';
  await command({ op: 'create_workflow', name,
    nodes: [{ key: 'start', kind: 'entrance' }, { key: 'work', kind: 'task', profile, creation: 'once' },
      { key: 'finish', kind: 'exit' }],
    connections: [{ key: 'begin', source: 'start', target: 'work' },
      { key: 'complete', source: 'work', target: 'finish' }] });
  const title = 'Card that changes before selecting an entrance';
  const description = 'Review the acceptance notes before starting the workflow.';
  await command({ op: 'create_card', title, description });
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.getByRole('button', { name: `打开 ${title}`, exact: true }).click();
  const details = page.getByRole('dialog', { name: '卡片详情', exact: true });
  const unpin = details.getByRole('button', { name: '取消置顶', exact: true });
  const select = details.getByRole('button', { name: `选择 ${name} · start`, exact: true });
  await details.getByText(description, { exact: true }).waitFor();
  await select.waitFor({ state: 'hidden' });
  await details.getByText('选择工作流入口', { exact: true }).click();
  await select.waitFor();
  await details.getByRole('button', { name: '置顶卡片', exact: true }).click();
  await unpin.and(page.locator(':enabled')).waitFor();
  const committed = Promise.withResolvers();
  const release = Promise.withResolvers();
  t.after(() => release.resolve());
  await page.route('**/api/browser/command', async route => {
    const { command } = route.request().postDataJSON();
    if (command.op !== 'pin_card' || command.pinned) return route.continue();
    const response = await route.fetch();
    committed.resolve({ command, reply: (await response.json()).reply });
    await release.promise;
    await route.fulfill({ response });
  });
  await unpin.click();
  const unpinned = await committed.promise;
  assert.equal(unpinned.reply.ok, true, JSON.stringify(unpinned.reply));
  await details.getByRole('status', { name: '正在更新这张卡片，请稍候。', exact: true }).waitFor();
  assert.equal(await select.isDisabled(), true);
  assert.equal(await details.getByRole('button', { name: '移动卡片', exact: true }).isDisabled(), true);
  release.resolve();
  const selected = page.waitForResponse(response => response.url().endsWith('/api/browser/command')
    && response.request().postDataJSON()?.command?.op === 'configure_ticket_workflow');
  await select.click();
  const receipt = await selected;
  const { reply } = await receipt.json();
  assert.equal(reply.ok, true, JSON.stringify(reply));
  assert.ok(receipt.request().postDataJSON().command.revision > unpinned.command.revision);
  await details.getByText(`${name} · start`, { exact: true }).waitFor();
});

test('closing a completed workflow returns focus to the same card in its new lane', { timeout: 60000 }, async t => {
  const fixture = await browserFixture(t);
  const { command, page, profile } = fixture;
  const workflow = 'Close workflow at the finished card';
  await command({ op: 'create_workflow', name: workflow,
    nodes: [{ key: 'start', kind: 'entrance' }, { key: 'work', kind: 'task', profile, creation: 'once' },
      { key: 'finish', kind: 'exit' }],
    connections: [{ key: 'begin', source: 'start', target: 'work' },
      { key: 'complete', source: 'work', target: 'finish' }] });
  const title = 'Review the acceptance notes';
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  const board = page.getByRole('main');
  await board.getByRole('heading', { name: '卡片看板', exact: true }).waitFor();
  await page.setViewportSize({ width: 640, height: 740 });
  await board.getByRole('button', { name: '新建卡片', exact: true }).click();
  const editor = page.getByRole('dialog', { name: '新建卡片', exact: true });
  await editor.getByRole('textbox', { name: '标题', exact: true }).fill(title);
  await editor.getByRole('button', { name: '创建卡片', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  const card = board.getByRole('button', { name: `打开 ${title}`, exact: true });
  await card.click();
  const details = page.getByRole('dialog', { name: '卡片详情', exact: true });
  await details.getByText('选择工作流入口', { exact: true }).click();
  await details.getByRole('button', { name: `选择 ${workflow} · start`, exact: true }).click();
  await details.getByRole('button', { name: '启动工作流实例', exact: true }).click();
  const work = await requestFor(fixture, title);
  await details.getByRole('button', { name: /^实例 #\d+ · 进行中$/ }).click();
  const instance = page.getByRole('dialog', { name: /^实例 #\d+$/ });
  await instance.waitFor();
  fixture.finish(work.index, { text: 'Reviewed the acceptance notes.' });
  await instance.getByText('已完成', { exact: true }).first().waitFor();
  await instance.getByRole('button', { name: '关闭面板', exact: true }).click();
  await details.getByRole('button', { name: '关闭面板', exact: true }).click();
  await card.and(page.locator(':focus')).waitFor();
  assert.equal(await card.evaluate(button => button.closest('[data-board-stage]').dataset.boardStage), 'done');
  await board.getByRole('status').filter({ hasText: /工作流已完成，卡片当前位于「已完成」/ }).waitFor();
  await card.click();
  await details.getByRole('button', { name: '归档卡片', exact: true }).click();
  await page.keyboard.press('Escape');
  const archive = board.getByRole('status').filter({ hasText: `「${title}」已归档。` });
  await archive.waitFor();
  assert.doesNotMatch(await archive.textContent(), /当前筛选未显示/);
  await board.getByRole('button', { name: '查看归档卡片', exact: true }).click();
  await page.getByRole('dialog', { name: '归档卡片', exact: true }).getByText(title, { exact: true }).waitFor();
});

test('a ticket waits for every exit, with a fresh reviewer and a reused implementer', { timeout: 60000 }, async t => {
  const fixture = await browserFixture(t);
  const { command, page, profile } = fixture;
  const { work_id } = await command({ op: 'create_work', name: 'Workflow acceptance' });
  const task = (key, creation) => ({ key, kind: 'task', profile, creation });
  const edge = (key, source, target, description) => ({ key, source, target, ...(description && { description }) });
  await page.getByRole('button', { name: '任务图', exact: true }).click();
  await page.getByRole('button', { name: '创建工作流', exact: true }).click();
  const editor = page.getByRole('dialog', { name: '创建工作流', exact: true });
  const definition = {
    work_id, name: 'Implement and review',
    nodes: [{ key: 'start', kind: 'entrance' }, { key: 'alternative', kind: 'entrance' }, { key: 'finish', kind: 'exit' },
      task('implement', 'once'), task('review', 'each'), task('parallel', 'once')],
    connections: [
      edge('start-implementation', 'start', 'implement'),
      edge('alternative-implementation', 'alternative', 'implement'),
      { ...edge('start-parallel', 'start', 'parallel'), message: { kind: 'literal', value: 'Parallel acceptance work' } },
      edge('submit', 'implement', 'review'),
      edge('changes', 'review', 'implement', 'Changes are required'),
      edge('pass', 'review', 'finish', 'The implementation passes'),
      edge('parallel-done', 'parallel', 'finish'),
    ],
  };
  await editor.getByText('高级选项', { exact: true }).click();
  await editor.getByRole('textbox', { name: 'JSON 定义', exact: true }).fill(JSON.stringify(definition, null, 2));
  await editor.getByRole('button', { name: '创建工作流', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  const { card_id } = await command({ op: 'create_card', title: 'Workflow acceptance ticket' });
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  const workflowAssessments = [];
  await page.route('**/api/assess', async route => {
    const operation = route.request().postDataJSON()?.command?.op;
    if (operation === 'configure_ticket_workflow' || operation === 'start_ticket_workflow') {
      workflowAssessments.push(operation);
      return route.abort();
    }
    await route.continue();
  });
  await page.getByRole('button', { name: '打开 Workflow acceptance ticket', exact: true }).click();
  const details = page.getByRole('dialog', { name: '卡片详情', exact: true });
  await details.getByText('选择工作流入口', { exact: true }).click();
  await details.getByRole('button', { name: '选择 Implement and review · alternative', exact: true }).click();
  await details.getByText('Implement and review · alternative', { exact: true }).waitFor();
  await page.setViewportSize({ width: 768, height: 1024 });
  const change = details.getByText('更改工作流入口', { exact: true });
  assert.equal(await change.evaluate(el => el.getBoundingClientRect().bottom <= innerHeight), true);
  await change.click();
  await details.getByRole('button', { name: '选择 Implement and review · start', exact: true }).click();
  await details.getByText('Implement and review · start', { exact: true }).waitFor();
  await page.setViewportSize({ width: 360, height: 640 });
  let allowStart;
  const startGate = new Promise(resolve => { allowStart = resolve; });
  t.after(() => allowStart());
  await page.route('**/api/browser/command', async route => {
    if (route.request().postDataJSON()?.command?.op !== 'start_ticket_workflow') return route.continue();
    const receipt = await route.fetch();
    const payload = await receipt.json();
    await startGate;
    await route.fulfill({ status: receipt.status(), json: payload });
  });
  const launch = details.getByRole('button', { name: '启动工作流实例', exact: true });
  assert.equal(await launch.evaluate(el => el.getBoundingClientRect().bottom <= innerHeight), true);
  await launch.click();
  const waitingForReceipt = details.getByRole('button', { name: /正在等待启动回执|服务已收到请求/ });
  await waitingForReceipt.waitFor();
  const instance_id = await until(async () => {
    const ticket = await command({ op: 'read_card', card_id });
    return Number.isInteger(ticket.workflow_instance_id) ? ticket.workflow_instance_id : null;
  }, 'Starting from the board attaches a workflow instance');
  await details.getByRole('button', { name: `实例 #${instance_id} · 进行中`, exact: true }).waitFor();
  await waitingForReceipt.waitFor({ state: 'hidden' });
  assert.deepEqual(workflowAssessments, []);
  allowStart();
  const read = () => command({ op: 'read_workflow_instance', instance_id });
  const card = () => command({ op: 'read_card', card_id });
  const active = (instance, node) => instance.paths.find(path => path.node === node && path.active);
  const first = await requestFor(fixture, 'Workflow acceptance ticket');
  const parallel = await requestFor(fixture, 'Parallel acceptance work');
  await details.getByRole('button', { name: `实例 #${instance_id} · 进行中`, exact: true }).waitFor();
  assert.equal(await details.locator('[data-semantic-key="activity"]').count(), 0);
  await page.setViewportSize({ width: 1280, height: 900 });
  const initial = await read();
  assert.equal(initial.message_preview, 'Workflow acceptance ticket');
  assert.ok(Number.isInteger(initial.started_at) && initial.started_at > 0);
  const implementer = active(initial, 'implement').task_id;
  assert.notEqual(implementer, active(initial, 'parallel').task_id);
  await page.keyboard.press('Escape');
  await page.getByRole('button', { name: '任务图', exact: true }).click();
  const graph = page.getByRole('region', { name: 'Implement and review', exact: true });
  const dots = graph.locator('[data-semantic-key="workflow-instance-dot"]:visible');
  await until(async () => await dots.count() === 2, 'The active instance appears at both nodes');
  const color = dot => dot.evaluate(el => getComputedStyle(el).backgroundColor);
  assert.notEqual(await color(dots.first()), 'rgba(0, 0, 0, 0)');
  assert.equal(await color(dots.first()), await color(dots.nth(1)));
  const marker = graph.getByRole('button', { name: /实例 #\d+ · 对话/ }).first();
  await marker.focus();
  await page.keyboard.press('Enter');
  const instance = page.getByRole('dialog', { name: `实例 #${instance_id}`, exact: true });
  await instance.getByText('进行中', { exact: true }).waitFor();
  const linkedTask = instance.locator('button[data-semantic-key^="task/"]').first();
  const taskTitle = await linkedTask.innerText();
  await linkedTask.click();
  const conversation = page.locator('dialog[data-semantic-key="side-conversation"]');
  await conversation.waitFor();
  assert.equal(await conversation.locator('h1,h2,h3').first().innerText(), taskTitle);
  await conversation.getByRole('button', { name: /关闭|Close/ }).first().click();
  await instance.getByRole('button', { name: '关闭面板', exact: true }).click();

  fixture.finish(first.index, { text: 'Implementation version one' });
  let review = await requestFor(fixture, 'Implementation version one');
  const reviewer = active(await read(), 'review').task_id;
  assert.match(JSON.stringify(review.input.input), /Changes are required/);
  fixture.finish(review.index, { text: 'Forgot to choose' });
  review = await requestFor(fixture, 'Then send the final answer again', review.index);
  assert.equal(active(await read(), 'review').task_id, reviewer);
  function choose(request, connection) {
    fixture.finish(request.index, { output: [{
      type: 'function_call', name: 'choose_workflow_connection', call_id: `route_${request.index}`,
      arguments: JSON.stringify({ connection }),
    }] });
  }
  choose(review, 'changes');
  review = await until(() => fixture.requests.find(request => request.index > review.index && !request.closed &&
    request.input.input.some(item => item.type === 'function_call_output' && item.call_id === `route_${review.index}`)),
  'The reviewer receives the route tool result');
  fixture.finish(review.index, { text: 'Fix the validation' });
  const fix = await requestFor(fixture, 'Fix the validation');
  assert.equal(active(await read(), 'implement').task_id, implementer);
  fixture.finish(fix.index, { text: 'Implementation version two' });
  review = await requestFor(fixture, 'Implementation version two');
  assert.notEqual(active(await read(), 'review').task_id, reviewer);
  assert.doesNotMatch(JSON.stringify(review.input.input), /Implementation version one/);
  choose(review, 'pass');
  const selected = review.index;
  review = await until(() => fixture.requests.find(request => request.index > selected && !request.closed &&
    request.input.input.some(item => item.type === 'function_call_output' && item.call_id === `route_${selected}`)),
  'The second reviewer receives the route tool result');
  fixture.finish(review.index, { text: 'Approved version two' });
  await until(async () => (await read()).paths.some(path => path.result === 'Approved version two'),
    'The review path reaches its exit');
  assert.equal((await read()).state, 'running');
  assert.equal((await card()).status, 'in_progress');
  fixture.finish(parallel.index, { text: 'Parallel work complete' });
  await until(async () => (await card()).status === 'done', 'The ticket completes after its last path reaches an exit');
  assert.equal((await read()).state, 'completed');
  assert.deepEqual((await read()).paths.map(path => path.result).sort(), ['Approved version two', 'Parallel work complete']);
  await dots.first().waitFor({ state: 'detached' });
  await page.getByRole('main').getByRole('button', { name: '运行记录', exact: true }).click();
  const history = page.getByRole('dialog', { name: '运行记录', exact: true });
  await history.getByRole('button', { name: `实例 #${instance_id} · 已完成`, exact: true }).click();
  await instance.getByText('review → finish', { exact: true }).waitFor();
  await instance.getByText('parallel → finish', { exact: true }).waitFor();
  await instance.getByRole('button', { name: '关闭面板', exact: true }).click();
  await history.getByRole('button', { name: '关闭面板', exact: true }).click();

  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.setViewportSize({ width: 390, height: 844 });
  await page.getByRole('combobox', { name: '跳到状态列' }).selectOption({ label: '已完成' });
  const openedCard = page.getByRole('button', { name: '打开 Workflow acceptance ticket', exact: true });
  await openedCard.waitFor();
  assert.equal(await openedCard.evaluate(el => {
    const track = el.closest('[data-page-region="board-stages"]').getBoundingClientRect();
    const card = el.getBoundingClientRect();
    return card.left < track.right && card.right > track.left;
  }), true);
});

test('large-type workflow views share a readable name and expose history without a horizontal gesture', async t => {
  const { page, command, profile } = await browserFixture(t);
  const names = ['Release workflow · 交接会议甲', 'Release workflow · 交接会议乙'];
  const alternate = '海外提货入口';
  const primaryTask = '检查发布活动并完成现场装运交接';
  const alternateTask = '核对临时调整';
  for (const name of names) {
    await command({ op: 'create_workflow', name,
      nodes: [{ key: 'start', kind: 'entrance' }, { key: 'done', kind: 'exit' }, { key: alternate, kind: 'entrance' },
        { key: primaryTask, kind: 'task', profile, creation: 'once' },
        { key: alternateTask, kind: 'task', profile, creation: 'once' }],
      connections: [{ key: 'begin', source: 'start', target: primaryTask },
        { key: 'alternate', source: alternate, target: alternateTask },
        { key: 'direct', source: 'start', target: 'done' },
        { key: 'complete', source: primaryTask, target: 'done' },
        { key: 'finish-alternate', source: alternateTask, target: 'done' }] });
  }
  await page.getByRole('button', { name: '任务图', exact: true }).click();
  const main = page.getByRole('main');
  await main.getByRole('button', { name: '创建工作流', exact: true }).waitFor();
  const picker = main.getByRole('combobox', { name: '定位工作流', exact: true });
  await picker.selectOption({ label: names[0] });
  const nodes = main.getByRole('button', { name: '节点与连线', exact: true });
  await nodes.waitFor();
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  const nameDisplay = main.locator('[data-workflow-selected-name]');
  async function requireWholeName(name) {
    await nameDisplay.filter({ hasText: name }).waitFor();
    assert.ok(await nameDisplay.evaluate(label => {
      const picker = label.parentElement.getBoundingClientRect();
      const range = document.createRange();
      range.selectNodeContents(label.querySelector('[data-single-line-content]'));
      return getComputedStyle(label).maskImage === 'none' &&
        Array.from(range.getClientRects()).filter(rect => rect.width > 0).every(rect =>
          rect.left >= picker.left - 1 && rect.right <= picker.right - 2 &&
          rect.top >= picker.top - 1 && rect.bottom <= picker.bottom + 1);
    }), name);
  }
  for (const width of [420, 900]) {
    await page.setViewportSize({ width, height: 720 });
    await nodes.click();
    for (const name of names) {
      await picker.selectOption({ label: name });
      await requireWholeName(name);
    }
    const relationships = main.getByRole('region', { name: '节点与连线', exact: true });
    assert.deepEqual(await relationships.getByRole('heading').allTextContents(),
      ['start', alternate, primaryTask, alternateTask, 'done']);
    const node = name => relationships.getByRole('region', { name, exact: true });
    const next = node('start').getByRole('button', { name: primaryTask, exact: true });
    assert.ok(await next.evaluate(button => {
      const label = button.querySelector('span').getBoundingClientRect();
      const arrow = button.querySelector('svg').getBoundingClientRect();
      return arrow.left >= label.right - 1 && arrow.top < label.bottom && label.top < arrow.bottom;
    }), 'The connector arrow stays beside its target');
    await next.click();
    await node(primaryTask).and(page.locator(':focus')).waitFor();
    assert.ok(await node(primaryTask).getByRole('heading').evaluate(heading => {
      const view = heading.closest('[data-workflow-canvas]').getBoundingClientRect();
      const box = heading.getBoundingClientRect();
      return box.top >= view.top && box.bottom <= view.bottom;
    }));
    await node(primaryTask).getByRole('button', { name: 'done', exact: true }).press('Enter');
    await node('done').and(page.locator(':focus')).waitFor();
    await main.getByRole('button', { name: '返回工作流画布', exact: true }).click();
    await requireWholeName(names[1]);
    for (const action of ['适应工作流', '查看所有工作流', '节点与连线']) {
      assert.ok(await main.getByRole('button', { name: action, exact: true }).evaluate(button => {
        const range = document.createRange();
        range.selectNodeContents(button);
        const bounds = button.getBoundingClientRect();
        const text = Array.from(range.getClientRects()).filter(rect => rect.width > 0);
        return text.length === 1 && text[0].left >= bounds.left && text[0].right <= bounds.right;
      }), action);
    }
    const diagramActions = main.getByRole('button', { name: '显示工作流操作', exact: true });
    const canvas = main.getByRole('region', { name: '工作流画布', exact: true });
    const toolPosition = await diagramActions.boundingBox();
    await main.getByRole('button', { name: '放大画布', exact: true }).click();
    await canvas.focus();
    await canvas.press('ArrowRight');
    const artPosition = () => canvas.evaluate(node => [
      node.getBoundingClientRect().toJSON(),
      getComputedStyle(node.querySelector('[data-workflow-plane]')).transform,
    ]);
    const initial = await artPosition();
    await diagramActions.click();
    assert.equal(await diagramActions.getAttribute('aria-expanded'), 'true');
    assert.deepEqual(await diagramActions.boundingBox(), toolPosition);
    assert.deepEqual(await artPosition(), initial);
    const edit = main.getByRole('button', { name: '编辑工作流', exact: true });
    await edit.and(page.locator(':focus')).waitFor();
    await edit.click();
    const editor = page.getByRole('dialog', { name: '编辑工作流', exact: true });
    await editor.getByRole('button', { name: '取消', exact: true }).click();
    await editor.waitFor({ state: 'hidden' });
    assert.equal(await diagramActions.getAttribute('aria-expanded'), 'true');
    await page.keyboard.press('Escape');
    await diagramActions.and(page.locator(':focus')).waitFor();
    assert.equal(await diagramActions.getAttribute('aria-expanded'), 'false');
    assert.deepEqual(await artPosition(), initial);
    await diagramActions.click();
    await diagramActions.click();
    assert.equal(await diagramActions.getAttribute('aria-expanded'), 'false');
    await main.getByRole('button', { name: '节点与连线', exact: true }).click();
    await requireWholeName(names[1]);
    const actions = main.getByRole('button', { name: '工作流操作', exact: true });
    if (width === 420) {
      await actions.waitFor();
      await main.getByRole('button', { name: '编辑工作流', exact: true }).waitFor({ state: 'hidden' });
      const firstNode = main.locator('[data-workflow-selected] [data-semantic-key="workflow-relationship"]').first();
      assert.ok((await firstNode.boundingBox()).y < 500, 'The node list begins in the first screen');
    }
    const openHistory = main.getByRole('button', { name: '运行记录', exact: true });
    assert.ok(await openHistory.evaluate(button => {
      const toolbar = button.closest('[data-workflow-actions]').getBoundingClientRect();
      const rect = button.getBoundingClientRect();
      const target = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
      return rect.left >= toolbar.left - 1 && rect.right <= toolbar.right + 1 && button.contains(target);
    }));
    await openHistory.click();
    const history = page.getByRole('dialog', { name: '运行记录', exact: true });
    await history.waitFor();
    await history.getByRole('button', { name: '关闭面板', exact: true }).click();
    let selectionPosition;
    const manage = main.locator('summary').filter({ hasText: /^任务图管理$/u });
    const create = main.getByRole('button', { name: '创建工作流', exact: true });
    if (width === 420) {
      selectionPosition = await picker.boundingBox();
      await create.waitFor({ state: 'hidden' });
      await actions.click();
      assert.deepEqual(await picker.boundingBox(), selectionPosition);
      await create.waitFor({ state: 'hidden' });
    }
    for (const action of ['编辑工作流', '启动工作流', '归档工作流'])
      await main.getByRole('button', { name: action, exact: true }).waitFor();
    if (width === 420) {
      await actions.click();
      await manage.click();
      assert.deepEqual(await picker.boundingBox(), selectionPosition);
      await create.click();
      const form = page.getByRole('dialog', { name: '创建工作流', exact: true });
      await form.waitFor();
      await page.keyboard.press('Escape');
      await form.waitFor({ state: 'hidden' });
      await manage.click();
    }
    await main.getByRole('button', { name: '返回工作流画布', exact: true }).click();
  }
});

test('workflows identify an unconnected task before launch and in the completed result', async t => {
  const { page } = await browserFixture(t);
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await page.getByRole('button', { name: '全局导航', exact: true }).click();
  await page.getByRole('button', { name: '任务图', exact: true }).click();
  const main = page.getByRole('main');
  await main.getByRole('button', { name: '创建工作流', exact: true }).click();
  const create = page.getByRole('dialog', { name: '创建工作流', exact: true });
  await create.getByRole('textbox', { name: '工作流名称', exact: true }).fill('核对展台工作流');
  await create.getByRole('button', { name: '添加任务', exact: true }).click();
  const added = create.getByRole('region', { name: '任务 3', exact: true });
  const model = added.getByRole('combobox', { name: '模型', exact: true });
  await model.selectOption({ label: await model.getByRole('option', { name: /interactive-fixture/ }).innerText() });
  await added.getByRole('textbox', { name: '节点名称', exact: true }).fill('确认灯光');
  const warning = create.getByText('这些任务没有连入任何入口：确认灯光。请在「连线」中接入执行路径。', { exact: true });
  const submit = create.getByRole('button', { name: '创建工作流', exact: true });
  await warning.waitFor();
  assert.ok(await warning.evaluate(node => {
    const actions = node.closest('[data-surface-role="dialog-actions"]');
    const box = node.getBoundingClientRect();
    const port = actions.getBoundingClientRect();
    return box.top >= port.top && box.bottom <= Math.min(port.bottom, innerHeight) && node.scrollHeight <= node.clientHeight + 1;
  }));
  await submit.click({ trial: true });
  await create.getByRole('button', { name: '去添加连线', exact: true }).click();
  const addConnection = create.getByRole('button', { name: '添加连线', exact: true });
  await addConnection.and(page.locator(':focus')).waitFor();
  await addConnection.click({ trial: true });
  await submit.click();
  await create.waitFor({ state: 'hidden' });
  await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
  await page.setViewportSize({ width: 1100, height: 680 });
  await main.getByRole('button', { name: '启动工作流', exact: true }).click();
  const launch = page.getByRole('dialog', { name: '启动工作流', exact: true });
  await launch.getByRole('combobox', { name: '入口', exact: true }).selectOption('start');
  await launch.getByText('从入口「start」启动会跳过：确认灯光。如要运行这些任务，请先补全连线。', { exact: true }).waitFor();
  await launch.getByRole('textbox', { name: '发给入口的消息', exact: true }).fill('走完当前已连接的路径。');
  await launch.getByRole('button', { name: '启动工作流', exact: true }).click();
  const result = page.getByRole('dialog', { name: /^实例 #\d+$/ });
  await result.getByText('已完成 · 有任务未执行', { exact: true }).waitFor();
  await result.getByText('以下任务未执行，从入口「start」不可到达：确认灯光。', { exact: true }).waitFor();
  await result.getByText('start → finish', { exact: true }).first().waitFor();
});

test('restoring a workflow shows pending feedback and a named receipt in the archive', async t => {
  const { page, command } = await browserFixture(t);
  const name = '验收用恢复工作流';
  const { workflow_id } = await command({ op: 'create_workflow', name,
    nodes: [{ key: 'start', kind: 'entrance' }, { key: 'finish', kind: 'exit' }],
    connections: [{ key: 'complete', source: 'start', target: 'finish' }] });
  await command({ op: 'set_workflow_archived', workflow_id, archived: true });
  await page.getByRole('button', { name: '任务图', exact: true }).click();
  const main = page.getByRole('main');
  await main.getByRole('button', { name: '已归档工作流', exact: true }).click();
  const archive = page.getByRole('dialog', { name: '已归档工作流', exact: true });
  const row = archive.getByRole('region', { name, exact: true });
  const submitted = Promise.withResolvers();
  const release = Promise.withResolvers();
  t.after(() => release.resolve());
  let requests = 0;
  await page.route('**/api/browser/command', async route => {
    const request = route.request().postDataJSON()?.command;
    if (request?.op !== 'set_workflow_archived' || request.archived !== false) return route.continue();
    requests++;
    const response = await route.fetch();
    submitted.resolve();
    await release.promise;
    await route.fulfill({ response });
  });
  await row.getByRole('button', { name: '恢复工作流', exact: true }).click();
  await submitted.promise;
  const busy = row.getByRole('button', { name: '正在恢复…', exact: true });
  await busy.waitFor();
  assert.equal(await busy.isDisabled(), true);
  await busy.press('Enter');
  assert.equal(requests, 1);
  release.resolve();
  const receipt = archive.getByRole('status').filter({
    hasText: `已恢复「${name}」。可在活动工作流中选择。`,
  });
  await receipt.and(page.locator(':focus')).waitFor();
  await row.waitFor({ state: 'hidden' });
  await archive.getByRole('button', { name: '关闭面板', exact: true }).click();
  await main.getByRole('combobox', { name: '定位工作流', exact: true }).selectOption({ label: name });
});

test('workflows can be authored and started in place from the browser', { timeout: 60000 }, async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile } = fixture;
  await page.getByRole('button', { name: '任务图', exact: true }).click();
  await page.setViewportSize({ width: 588, height: 744 });
  const main = page.getByRole('main');
  await main.getByRole('button', { name: '创建工作流', exact: true }).click();
  const create = page.getByRole('dialog', { name: '创建工作流', exact: true });
  await create.getByRole('textbox', { name: '工作流名称' }).fill('Browser workflow');
  await create.getByRole('button', { name: '创建工作流', exact: true }).click();
  const graph = main.getByRole('region', { name: 'Browser workflow', exact: true });
  await graph.waitFor();
  const canvas = main.getByRole('region', { name: '工作流画布', exact: true });
  for (const [width, height] of [[360, 640], [390, 844]]) {
    await page.setViewportSize({ width, height });
    await main.getByRole('button', { name: '适应工作流', exact: true }).click();
    await until(() => canvas.evaluate(port => {
      const summary = port.querySelector('[data-workflow-selected] summary');
      const controls = port.parentElement.querySelector('[data-workflow-actions]').getBoundingClientRect();
      return summary.getAttribute('aria-disabled') === 'true' &&
        Math.abs(port.getBoundingClientRect().top - controls.bottom) < 1;
    }), 'A workflow with complete labels gives all remaining height to the canvas');
  }
  await page.setViewportSize({ width: 588, height: 744 });
  const canvasBox = await canvas.boundingBox();
  assert.ok(canvasBox.height > page.viewportSize().height / 2);
  const transform = () => canvas.locator('[data-workflow-plane]').evaluate(el => getComputedStyle(el).transform);
  const initialTransform = await transform();
  const panAt = { x: canvasBox.x + canvasBox.width / 2, y: canvasBox.y + canvasBox.height - 36 };
  await page.mouse.move(panAt.x, panAt.y);
  await page.mouse.down();
  await page.mouse.move(panAt.x + 70, panAt.y - 18);
  await page.mouse.up();
  assert.notEqual(await transform(), initialTransform);
  const panned = await transform();
  await page.mouse.wheel(0, -130);
  await until(async () => await transform() !== panned, 'The wheel zooms the shared canvas');
  const zoomedAndPanned = await transform();
  await main.getByRole('button', { name: '节点与连线', exact: true }).click();
  await canvas.getByRole('region', { name: '节点与连线', exact: true }).waitFor();
  await main.getByRole('button', { name: '返回工作流画布', exact: true }).click();
  assert.equal(await transform(), zoomedAndPanned);
  await main.getByRole('button', { name: '查看所有工作流', exact: true }).click();
  await canvas.getByRole('button', { name: 'Browser workflow', exact: true }).click();
  assert.equal(await transform(), zoomedAndPanned);
  await canvas.focus();
  await canvas.press('0');

  const otherWorkflow = 'UI 走查 · 入口直达出口（测试）';
  const longEntrance = '完成并返回工作流检查结果，需要复查足够长的名称直到末尾';
  const shortExit = '复查出口（第四轮）';
  await command({ op: 'create_workflow', name: otherWorkflow,
    nodes: [{ key: 'entry', kind: 'entrance' }, { key: longEntrance, kind: 'entrance' }, { key: shortExit, kind: 'exit' },
      { key: 'one', kind: 'task', profile, creation: 'once' }, { key: 'two', kind: 'task', profile, creation: 'once' }],
    connections: [
      { key: 'first', source: 'entry', target: 'one' },
      { key: 'second', source: longEntrance, target: 'two' },
      { key: 'third', source: 'two', target: shortExit },
      { key: 'fourth', source: 'one', target: shortExit },
      { key: 'direct-first', source: 'entry', target: shortExit },
      { key: 'direct-second', source: longEntrance, target: shortExit },
    ] });
  const picker = main.getByRole('combobox', { name: '定位工作流', exact: true });
  await picker.selectOption({ label: 'Browser workflow' });
  await main.getByRole('button', { name: '查看所有工作流', exact: true }).click();
  const otherPreview = canvas.locator('[data-workflow-tile]').filter({
    has: page.getByRole('button', { name: otherWorkflow, exact: true }),
  });
  const zoomIn = main.getByRole('button', { name: '放大画布', exact: true });
  await zoomIn.click();
  assert.equal(await main.getByRole('button', { name: '启动工作流', exact: true }).isVisible(), false);
  assert.ok(await otherPreview.evaluate(tile => {
    const frame = tile.getBoundingClientRect();
    return [...tile.querySelectorAll('[data-semantic-key="workflow-preview"] [data-semantic-key="workflow-node"]')].every(node => {
      const box = node.getBoundingClientRect();
      return box.left >= frame.left && box.right <= frame.right && box.bottom <= frame.bottom;
    });
  }), 'The overview renders the whole workflow');
  const thumbnail = otherPreview.locator('[data-semantic-key="workflow-preview"] [data-semantic-key="task-graph/canvas"]');
  const originalWidth = (await thumbnail.boundingBox()).width;
  await zoomIn.click();
  assert.ok((await thumbnail.boundingBox()).width > originalWidth);
  await zoomIn.click();
  assert.equal(await zoomIn.isDisabled(), true);
  await otherPreview.click({ position: { x: 30, y: 70 } });
  assert.equal(await picker.locator(':checked').innerText(), otherWorkflow);
  const entranceCard = canvas.locator('[data-semantic-key="workflow-node"]')
    .filter({ has: page.locator('summary:visible').filter({ hasText: longEntrance }) });
  for (const [width, height] of [[320, 568], [360, 640], [844, 390]]) {
    await page.setViewportSize({ width, height });
    await main.getByRole('button', { name: '适应工作流', exact: true }).click();
    await until(() => canvas.evaluate(viewport => {
      const frame = viewport.getBoundingClientRect();
      const exit = viewport.querySelector('[data-workflow-selected] [data-semantic-key="workflow-node-kind/exit"]');
      if (!exit) return false;
      const node = exit.parentElement.getBoundingClientRect();
      const diagram = exit.closest('[data-semantic-key="task-graph/viewport"]').getBoundingClientRect();
      const readable = ![320, 360, 640].includes(innerWidth) ||
        parseFloat(getComputedStyle(exit.parentElement.querySelector('summary')).fontSize) * node.width / exit.parentElement.offsetWidth >= 11.95;
      return readable && node.left >= frame.left && node.right <= Math.min(innerWidth, frame.right) &&
        node.top >= frame.top && node.bottom <= Math.min(innerHeight, frame.bottom, diagram.bottom);
    }), `Fit shows a complete, readable exit at ${width}×${height}`);
    if (width === 360) {
      const shortName = canvas.locator('summary:visible').filter({ hasText: /^entry$/ });
      await until(() => shortName.getAttribute('aria-disabled'), 'A complete short title has no disclosure');
      await shortName.click({ force: true });
      assert.ok(await shortName.evaluate(el => !el.parentElement.open));
    }
    if (width === 320) {
      const label = canvas.locator('summary:visible').filter({ hasText: longEntrance });
      const detail = main.getByRole('region', { name: '完整节点名称', exact: true });
      const graphPosition = () => canvas.evaluate(port => {
        const graph = port.querySelector('[data-workflow-selected] [data-semantic-key="task-graph/canvas"]');
        return [port.getBoundingClientRect().toJSON(), graph.getBoundingClientRect().toJSON()];
      });
      const beforeDisclosure = await graphPosition();
      await entranceCard.getByText('入口', { exact: true }).click();
      const content = detail.getByText(longEntrance, { exact: true });
      await content.waitFor();
      await until(() => content.evaluate(text => {
        const region = text.parentElement;
        const panel = region.getBoundingClientRect();
        const port = region.parentElement.querySelector('[data-workflow-canvas]');
        const canvas = port.getBoundingClientRect();
        const close = region.querySelector('button').getBoundingClientRect();
        const contents = port.querySelector('[data-workflow-selected] [data-semantic-key="task-graph/canvas"]');
        const graph = contents.getBoundingClientRect();
        const label = contents.querySelector('summary');
        const size = parseFloat(getComputedStyle(label).fontSize) * graph.width / contents.offsetWidth;
        return panel.left >= 0 && panel.right <= innerWidth && panel.bottom <= canvas.top + 1 &&
          close.top >= panel.top && close.bottom <= panel.bottom &&
          text.scrollHeight <= text.clientHeight + 1 && size >= 11.95 &&
          graph.top >= canvas.top && graph.bottom <= Math.min(canvas.bottom, innerHeight);
      }), 'The full name and close control stay above the complete, readable graph');
      assert.deepEqual(await graphPosition(), beforeDisclosure);
      for (const name of ['编辑工作流', '启动工作流', '运行记录']) {
        assert.ok(await main.getByRole('button', { name, exact: true }).isVisible());
      }
      await detail.getByRole('button', { name: '关闭完整节点名称', exact: true }).click();
      await detail.waitFor({ state: 'hidden' });
      assert.ok(await label.evaluate(node => !node.parentElement.open && node === document.activeElement));
      await label.click();
      await detail.waitFor();
      await main.getByRole('button', { name: '启动工作流', exact: true }).click();
      const launch = page.getByRole('dialog', { name: '启动工作流', exact: true });
      await launch.getByRole('button', { name: '取消', exact: true }).click();
      await detail.waitFor({ state: 'hidden' });
      await label.click();
      await detail.waitFor();
      await main.getByRole('button', { name: '适应工作流', exact: true }).click();
      await detail.waitFor({ state: 'hidden' });
      await until(() => label.evaluate(node => !node.parentElement.open), 'Outside click also closes the node name');
      await zoomIn.click();
      const zoomed = await graphPosition();
      assert.notDeepEqual(zoomed, beforeDisclosure);
      await label.click();
      await detail.waitFor();
      assert.deepEqual(await graphPosition(), zoomed);
      await page.keyboard.press('Escape');
      await detail.waitFor({ state: 'hidden' });
      assert.deepEqual(await graphPosition(), zoomed);
    }
    if (width === 568) {
      const kind = entranceCard.getByText('入口', { exact: true });
      const fullName = main.getByRole('region', { name: '完整节点名称', exact: true });
      await kind.click();
      await fullName.getByText(longEntrance, { exact: true }).waitFor();
      await page.keyboard.press('Escape');
      await fullName.waitFor({ state: 'hidden' });
      const body = await kind.boundingBox();
      const x = body.x + body.width * 0.25;
      const y = body.y + body.height / 2;
      const beforePan = await transform();
      await page.mouse.move(x, y);
      await page.mouse.down();
      await page.mouse.move(x + body.width * 0.5, y, { steps: 5 });
      await page.mouse.up();
      assert.notEqual(await transform(), beforePan);
      assert.equal(await fullName.isVisible(), false);
      await main.getByRole('button', { name: '适应工作流', exact: true }).click();
      await kind.click();
      await fullName.getByText(longEntrance, { exact: true }).waitFor();
      await page.keyboard.press('Escape');
      await fullName.waitFor({ state: 'hidden' });
    }
    if (width === 640) {
      const name = main.locator('[data-workflow-selected-name]');
      assert.equal(await name.innerText(), otherWorkflow);
      assert.ok(await name.evaluate(title => title.scrollWidth <= title.clientWidth + 1));
      assert.ok((await zoomIn.boundingBox()).width >= 36);
      assert.equal(await main.getByRole('button', { name: '编辑工作流', exact: true }).innerText(), '编辑工作流');
      const landscapeName = canvas.locator('summary:visible').filter({ hasText: longEntrance });
      await until(async () => await landscapeName.getAttribute('data-workflow-overflow') !== null,
        'The long landscape node title offers a disclosure');
      const frame = await canvas.boundingBox();
      assert.ok(frame.height >= 185);
      await landscapeName.click();
      const fullName = main.getByRole('region', { name: '完整节点名称', exact: true });
      await fullName.getByText(longEntrance, { exact: true }).waitFor();
      assert.ok((await fullName.boundingBox()).x + 1 >= frame.x + frame.width);
      assert.deepEqual(await canvas.boundingBox(), frame);
      await page.keyboard.press('Escape');
      await fullName.waitFor({ state: 'hidden' });
      await main.getByRole('button', { name: '启动工作流', exact: true }).click();
      const launchPanel = page.getByRole('dialog', { name: '启动工作流', exact: true });
      await launchPanel.getByRole('combobox', { name: '入口', exact: true }).selectOption({ label: 'entry' });
      const message = launchPanel.getByRole('textbox', { name: '发给入口的消息', exact: true });
      assert.ok(await message.evaluate(input => {
        const port = input.closest('[data-surface-role="dialog-body"]').getBoundingClientRect();
        const field = input.getBoundingClientRect();
        return field.top >= port.top && field.bottom <= port.bottom + 1;
      }));
      const originalPosition = (await message.boundingBox()).y;
      await message.fill('x');
      const feedback = launchPanel.locator('[data-semantic-key="workflow-start-feedback"]');
      await until(async () => (await feedback.textContent()) === '', 'The missing-message feedback clears');
      assert.ok(Math.abs((await message.boundingBox()).y - originalPosition) < 2);
      await launchPanel.getByRole('button', { name: '取消', exact: true }).click();
    }
    if (width === 844) {
      const tasks = page.getByRole('button', { name: '打开对话列表', exact: true });
      await tasks.waitFor();
      const frame = await canvas.boundingBox();
      assert.ok(frame.width >= 550);
      await tasks.click();
      const drawer = page.getByRole('dialog', { name: '对话', exact: true });
      await drawer.waitFor();
      await page.keyboard.press('Escape');
      await drawer.waitFor({ state: 'hidden' });
      assert.deepEqual(await canvas.boundingBox(), frame);
    }
    await main.getByRole('button', { name: '查看所有工作流', exact: true }).click();
    assert.ok(await canvas.evaluate(viewport => {
      const picker = viewport.closest('[data-workflow-workspace]').querySelector('[data-workflow-target]');
      return viewport.getBoundingClientRect().right <= innerWidth && picker.getBoundingClientRect().right <= innerWidth;
    }));
    if (width === 390) {
      await until(() => canvas.evaluate(viewport => {
        const preview = viewport.querySelector('[data-workflow-selected] [data-semantic-key="workflow-preview"]');
        const name = preview.querySelector('[data-semantic-key="workflow-preview-name"]');
        const actual = name.getBoundingClientRect().width / name.offsetWidth;
        return actual * parseFloat(getComputedStyle(name).fontSize) >= 9 && name.title === name.textContent;
      }), 'Mobile overview preserves readable node labels');
      const label = canvas.getByRole('button', { name: longEntrance, exact: true });
      await label.locator('..').getByText('入口', { exact: true }).click();
      const detail = canvas.getByRole('region', { name: '完整节点名称', exact: true });
      await detail.getByText(longEntrance, { exact: true }).waitFor();
      assert.ok(await detail.evaluate(node => {
        const tile = node.closest('[data-workflow-tile]').getBoundingClientRect();
        const port = node.closest('[data-workflow-canvas]').getBoundingClientRect();
        const detail = node.getBoundingClientRect();
        return detail.top >= Math.max(tile.top, port.top) &&
          detail.bottom <= Math.min(tile.bottom, port.bottom, innerHeight) + 1;
      }));
      assert.equal(await main.getByRole('button', { name: '启动工作流', exact: true }).isVisible(), false);
      await command({ op: 'create_workflow', name: 'Added during overview',
        nodes: [{ key: 'start', kind: 'entrance' }, { key: 'finish', kind: 'exit' }],
        connections: [{ key: 'finish', source: 'start', target: 'finish' }],
      });
      await canvas.getByRole('button', { name: 'Added during overview', exact: true }).waitFor();
      assert.equal(await label.getAttribute('aria-expanded'), 'true');
      assert.equal(await detail.innerText(), longEntrance);
      await page.keyboard.press('Escape');
      await detail.waitFor({ state: 'hidden' });
      assert.ok(await label.evaluate(node => node === document.activeElement));
    }
    if (width === 768) {
      const zoomOut = main.getByRole('button', { name: '缩小画布', exact: true });
      await zoomOut.click();
      await zoomOut.click();
      await zoomOut.click();
      const titles = canvas.locator('[data-workflow-open]');
      assert.ok(await titles.evaluateAll(buttons => {
        const [first, second] = buttons.map(button => button.getBoundingClientRect());
        return first.top === second.top && first.right < second.left;
      }));
    }
    if (width === 640) {
      const label = canvas.getByRole('button', { name: longEntrance, exact: true });
      const detail = canvas.getByRole('region', { name: '完整节点名称', exact: true });
      const offset = () => canvas.evaluate(node => node.scrollTop);
      const original = await label.evaluate(node => {
        const port = node.closest('[data-workflow-canvas]');
        port.scrollTop += node.getBoundingClientRect().bottom - port.getBoundingClientRect().bottom + 12;
        return port.scrollTop;
      });
      await label.click();
      await detail.waitFor();
      assert.ok(await offset() > original);
      await detail.getByRole('button', { name: '关闭完整节点名称', exact: true }).click();
      await detail.waitFor({ state: 'hidden' });
      assert.ok(Math.abs(await offset() - original) <= 1);
      assert.equal(await label.getAttribute('aria-expanded'), 'false');
      await label.click();
      await detail.waitFor();
      await page.keyboard.press('Escape');
      await detail.waitFor({ state: 'hidden' });
      assert.ok(Math.abs(await offset() - original) <= 1);
    }
  }
  await page.setViewportSize({ width: 390, height: 844 });
  await picker.selectOption({ label: otherWorkflow });
  await main.getByRole('button', { name: '编辑工作流', exact: true }).click();
  const mobileEditor = page.getByRole('dialog', { name: '编辑工作流', exact: true });
  await mobileEditor.getByRole('combobox', { name: '定位节点或连线', exact: true }).selectOption({ label: `连线 6 · ${longEntrance} → ${shortExit}` });
  assert.ok(await mobileEditor.getByRole('region', { name: '连线 6', exact: true }).evaluate(row => {
    const anchor = row.closest('[data-surface-role="dialog-body"]').querySelector('[data-workflow-editor-anchor]');
    const gap = row.getBoundingClientRect().top - anchor.getBoundingClientRect().bottom;
    return gap >= 0 && gap <= 12;
  }));
  await mobileEditor.getByRole('button', { name: '取消', exact: true }).click();
  await page.setViewportSize({ width: 588, height: 744 });
  await main.getByRole('button', { name: '查看所有工作流', exact: true }).click();
  await canvas.getByRole('button', { name: 'Browser workflow', exact: true }).click();
  assert.match(await picker.inputValue(), /^workflow\//);
  assert.equal(await picker.locator(':checked').innerText(), 'Browser workflow');
  assert.equal(await main.getByRole('region', { name: otherWorkflow, exact: true }).isVisible(), false);
  const launchControl = main.getByRole('button', { name: '启动工作流', exact: true });
  const buttonLocation = await launchControl.boundingBox();
  await main.getByRole('button', { name: '适应工作流', exact: true }).click();
  await launchControl.hover();
  assert.deepEqual(await launchControl.boundingBox(), buttonLocation);
  assert.ok(buttonLocation.height >= 36);
  await page.setViewportSize({ width: 1440, height: 900 });

  const start = async (name, message, awaitingStart) => {
    const workflow = main.getByRole('region', { name, exact: true });
    await picker.selectOption({ label: name });
    await launchControl.click();
    const dialog = page.getByRole('dialog', { name: '启动工作流', exact: true });
    await dialog.getByText(name, { exact: true }).waitFor();
    await dialog.getByRole('combobox', { name: '入口', exact: true }).selectOption({ label: 'start' });
    await dialog.getByRole('textbox', { name: '发给入口的消息', exact: true }).fill(message);
    await dialog.getByRole('button', { name: '启动工作流', exact: true }).click();
    if (awaitingStart) await awaitingStart(dialog);
    await dialog.waitFor({ state: 'hidden' });
    const instance = page.getByRole('dialog', { name: /^实例 #\d+$/ });
    await instance.waitFor();
    return { workflow, instance };
  };
  const first = 'First line\nSecond line';
  const failedCheck = Promise.withResolvers();
  t.after(() => failedCheck.resolve());
  let startAttempts = 0;
  let launchChecks = 0;
  let queuedStart;
  await page.route('**/api/assess', async route => {
    if (route.request().postDataJSON()?.command?.op === 'start_workflow') launchChecks++;
    await route.continue();
  });
  await page.route('**/api/browser/command', async route => {
    const assessed = route.request().postDataJSON()?.command;
    if (assessed?.op === 'start_workflow' && assessed.message === first) {
      if (++startAttempts === 1) {
        await failedCheck.promise;
        await route.fulfill({ status: 400, json: { ok: false,
          error: { code: 'command_not_submitted', message: '启动请求未提交。' } } });
        return;
      }
      const marker = route.request().headers()['x-selvedge-browser-request-id'];
      assert.match(marker, /^[0-9a-f]{32}$/);
      queuedStart = { url: route.request().url(), body: route.request().postDataJSON(), marker };
      return route.abort();
    }
    await route.continue();
  });
  const { instance: firstRun } = await start('Browser workflow', first, async dialog => {
    await dialog.getByRole('status').getByText('正在等待启动回执…', { exact: true }).waitFor();
    const checkFeedback = dialog.getByRole('alert').filter({ hasText: '启动请求未提交。' });
    failedCheck.resolve();
    await checkFeedback.waitFor();
    const beforeLoss = (await canvas.boundingBox()).width;
    await dialog.getByRole('button', { name: '启动工作流', exact: true }).click();
    await dialog.getByRole('status').getByText('启动结果待确认。可在运行记录中查看。', { exact: true }).waitFor();
    await dialog.getByRole('button', { name: '查看运行记录', exact: true }).waitFor();
    assert.equal(await checkFeedback.isVisible(), false);
    const afterLoss = (await canvas.boundingBox()).width;
    assert.ok(Math.abs(afterLoss - beforeLoss) < 2, `Canvas width changed from ${beforeLoss} to ${afterLoss}`);
    const accepted = await page.request.post(queuedStart.url, {
      data: queuedStart.body, headers: { 'x-selvedge-browser-request-id': queuedStart.marker },
    });
    assert.equal(accepted.ok(), true);
  });
  assert.equal(launchChecks, 0);
  const receipt = firstRun.locator('summary').filter({ hasText: 'start → finish' });
  const receiptTop = await receipt.evaluate(el => el.getBoundingClientRect().top);
  await receipt.click();
  assert.ok(Math.abs(await receipt.evaluate(el => el.getBoundingClientRect().top) - receiptTop) <= 1);
  assert.equal(await firstRun.getByText(first, { exact: true }).innerText(), first);
  await firstRun.getByRole('button', { name: '关闭面板', exact: true }).click();
  assert.equal(await graph.getByRole('button', { name: /^实例 #/ }).count(), 0);
  const workflow_id = (await command({ op: 'list_workflows' })).definitions.find(entry => entry.name === 'Browser workflow').workflow_id;
  const later = 'Second run with a different input';
  await command({ op: 'start_workflow', workflow_id, entrance: 'start', message: later });
  await page.setViewportSize({ width: 390, height: 844 });
  await main.getByRole('button', { name: '适应工作流', exact: true }).click();
  const beforeHistory = await transform();
  await main.getByRole('button', { name: '运行记录', exact: true }).click();
  const history = page.getByRole('dialog', { name: '运行记录', exact: true });
  const laterRow = history.getByRole('button', { name: /^实例 #\d+ · 已完成$/ }).filter({ hasText: later });
  await laterRow.click();
  await page.getByRole('dialog', { name: /^实例 #\d+$/ })
    .getByRole('button', { name: '关闭面板', exact: true }).click();
  const row = history.getByRole('button', { name: /^实例 #\d+ · 已完成$/ }).filter({ hasText: first.replace('\n', ' ') });
  assert.match(await row.locator('time').getAttribute('datetime'), /^\d{4}-\d{2}-\d{2}T/);
  await row.getByText(first, { exact: true }).waitFor();
  assert.ok(await row.evaluate(button => [...button.children].every(child =>
    child.getBoundingClientRect().bottom <= button.getBoundingClientRect().bottom)));
  await row.getByText('入口 · start', { exact: true }).click();
  await receipt.click();
  assert.equal(await firstRun.getByText(first, { exact: true }).innerText(), first);
  await firstRun.getByRole('button', { name: '关闭面板', exact: true }).click();
  await history.getByRole('button', { name: '关闭面板', exact: true }).click();
  assert.equal(await transform(), beforeHistory);
  await page.setViewportSize({ width: 1440, height: 900 });

  await main.getByRole('button', { name: '编辑工作流', exact: true }).click();
  const editor = page.getByRole('dialog', { name: '编辑工作流', exact: true });
  await editor.getByRole('combobox', { name: '定位节点或连线', exact: true }).selectOption({ label: '连线 1 · start → finish' });
  assert.ok(await editor.getByRole('region', { name: '连线 1', exact: true }).getByRole('combobox', { name: '来源节点' })
    .evaluate(el => el === document.activeElement));
  await editor.getByRole('textbox', { name: '工作流名称' }).fill('Renamed workflow');
  const exit = editor.getByRole('region', { name: '出口 2', exact: true });
  const exitName = exit.getByRole('textbox', { name: '节点名称', exact: true });
  const save = editor.getByRole('button', { name: '保存', exact: true });
  await editor.getByText('高级选项', { exact: true }).click();
  const json = editor.getByRole('textbox', { name: 'JSON 定义', exact: true });
  const definition = await json.inputValue();
  await json.fill('{');
  await editor.getByText('修正 JSON 定义', { exact: true }).waitFor();
  assert.equal(await json.isVisible(), true);
  assert.equal(await save.isEnabled(), false);
  await json.fill(definition);
  await exitName.waitFor();
  assert.deepEqual(await json.evaluate(el => ({
    focused: el === document.activeElement,
    expanded: el.closest('details').open,
  })), { focused: true, expanded: true });
  await editor.getByText('高级选项', { exact: true }).click();
  await exitName.fill('start');
  await exit.getByText('此名称已被其他节点使用。请选择不同的名称。', { exact: true }).waitFor();
  assert.equal(await save.isEnabled(), false);
  const longExit = 'finish-renamed-with-a-long-label-that-wraps-across-several-lines-even-on-a-tablet-screen';
  await exitName.fill(longExit);
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await editor.getByRole('button', { name: '添加任务', exact: true }).click();
  const node = editor.getByRole('region', { name: '任务 3', exact: true });
  const model = node.getByRole('combobox', { name: '模型', exact: true });
  await model.getByRole('option', { name: '请选择模型', exact: true }).waitFor({ state: 'attached' });
  await model.and(page.locator(':focus')).waitFor();
  assert.ok(await model.evaluate(select => {
    const port = select.closest('[data-surface-role="dialog-body"]').getBoundingClientRect();
    const box = select.getBoundingClientRect();
    return box.top >= port.top - 1 && box.bottom <= port.bottom + 1;
  }), 'Adding a task reveals the model selector before asking the user to choose one');
  assert.equal(await save.isEnabled(), false);
  const modelLabel = await model.getByRole('option', { name: /interactive-fixture/ }).innerText();
  await model.selectOption({ label: modelLabel });
  await page.setViewportSize({ width: 1440, height: 900 });
  await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
  assert.equal(await editor.getByRole('region', { name: '连线 1', exact: true })
    .getByRole('combobox', { name: '来源节点' }).getByRole('option', { name: longExit }).count(), 0);
  await editor.getByRole('region', { name: '连线 1', exact: true })
    .getByRole('combobox', { name: '接收节点', exact: true }).selectOption({ label: 'task-1' });
  await editor.getByRole('button', { name: '添加连线', exact: true }).click();
  const route = editor.getByRole('region', { name: '连线 2', exact: true });
  await route.getByRole('combobox', { name: '来源节点', exact: true }).selectOption({ label: 'task-1' });
  await route.getByRole('combobox', { name: '接收节点', exact: true }).selectOption({ label: longExit });
  await save.click();
  const renamedGraph = main.getByRole('region', { name: 'Renamed workflow', exact: true });
  const longNode = renamedGraph.locator('[data-semantic-key="workflow-node"]:visible').filter({ hasText: longExit });
  const nodeBounds = () => longNode.evaluate(el => {
    const box = el.getBoundingClientRect();
    const name = el.querySelector('details').getBoundingClientRect();
    const kind = el.querySelector('[data-semantic-key^="workflow-node-kind/"]').getBoundingClientRect();
    return { nameBottom: name.bottom - box.top, kindTop: kind.top - box.top,
      kindBottom: kind.bottom - box.top, nodeHeight: box.height };
  });
  const verifyNodeBounds = async width => {
    const bounds = await nodeBounds();
    assert.ok(bounds.nameBottom <= bounds.kindTop + 1 && bounds.kindBottom <= bounds.nodeHeight + 1,
      `Node label at ${width}px: ${JSON.stringify(bounds)}`);
  };
  for (const width of [360, 768]) {
    await page.setViewportSize({ width, height: 900 });
    await picker.selectOption({ label: 'Renamed workflow' });
    assert.ok((await main.getByRole('button', { name: '运行记录', exact: true }).boundingBox()).height >= (width <= 440 ? 44 : 36));
    await verifyNodeBounds(width);
    assert.ok(await longNode.locator('summary').evaluate(el =>
      el.offsetHeight <= 4 * parseFloat(getComputedStyle(el).lineHeight) + 1));
    await longNode.getByText(longExit, { exact: true }).click();
    const expanded = main.getByRole('region', { name: '完整节点名称', exact: true });
    await expanded.getByText(longExit, { exact: true }).waitFor();
    await verifyNodeBounds(width);
    await page.keyboard.press('Escape');
    await expanded.waitFor({ state: 'hidden' });
  }
  const { workflow: renamed, instance: modelRun } = await start('Renamed workflow', 'Run with the selected model');
  assert.equal(await renamed.locator('[data-semantic-key="task-graph/viewport"]:visible').count(), 1);
  const request = await requestFor(fixture, 'Run with the selected model');
  const answer = 'Model output\nSecond line';
  fixture.finish(request.index, { text: answer });
  await modelRun.getByText(`task-1 → ${longExit}`, { exact: true }).click();
  assert.equal(await modelRun.getByText(answer, { exact: true }).innerText(), answer);
});

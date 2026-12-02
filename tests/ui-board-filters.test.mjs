import test from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';
import { taskIdle } from './support.mjs';

async function assertConversationActivity(card, caption) {
  const status = card.getByText(caption, { exact: true });
  await status.waitFor();
  const action = card.getByRole('button', { name: '打开对话', exact: true });
  await action.waitFor();
  const [button, text] = await Promise.all([action.boundingBox(), status.boundingBox()]);
  assert.ok(button && text && text.x >= button.x && text.y > button.y &&
    text.x + text.width <= button.x + button.width && text.y + text.height <= button.y + button.height,
  'The conversation status sits inside the single open action');
  const statusId = await status.getAttribute('id');
  assert.ok(statusId && (await action.getAttribute('aria-describedby'))?.split(/\s+/).includes(statusId));
}

test('the large-type touch board shows the full query and opens views and filters', async t => {
  const { browser, running, command } = await browserFixture(t);
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, hasTouch: true, isMobile: true });
  t.after(() => context.close());
  const page = await context.newPage();
  const { task_id } = await command({ op: 'create_idle', profile: 'demo' });
  const query = '发布前检查';
  const title = `${query}清单`;
  await command({ op: 'create_card', title, task_id, priority: 'urgent' });
  await page.goto(running.url);
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  const board = page.getByRole('main');
  await board.getByRole('heading', { name: '卡片看板', exact: true }).waitFor();
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  const views = board.getByRole('combobox', { name: '看板视图', exact: true });
  const filters = board.getByRole('button', { name: '筛选卡片', exact: true });
  const stages = board.getByRole('combobox', { name: '跳到状态列', exact: true });
  await views.waitFor();
  await filters.getByText('筛选', { exact: true }).waitFor();
  const search = board.getByRole('searchbox', { name: '搜索卡片', exact: true });
  const linked = board.getByRole('article', { name: title, exact: true }).getByRole('button', { name: '打开对话', exact: true });
  for (const width of [420, 900]) {
    await page.setViewportSize({ width, height: 720 });
    const [searchBox, viewBox, filterBox, stageBox, cardAction] = await Promise.all([
      search.boundingBox(), views.boundingBox(), filters.boundingBox(), stages.boundingBox(), linked.boundingBox(),
    ]);
    assert.ok(Math.abs(searchBox.y - filterBox.y) < Math.max(searchBox.height, filterBox.height));
    assert.ok(Math.abs(viewBox.y - stageBox.y) < Math.max(viewBox.height, stageBox.height));
    if (width === 420) assert.ok(viewBox.y >= searchBox.y + searchBox.height);
    else assert.ok(Math.abs(viewBox.y - searchBox.y) < Math.max(viewBox.height, searchBox.height));
    assert.ok(cardAction.y + cardAction.height <= 718, `The linked conversation action is visible at ${width}px`);
  }
  await page.setViewportSize({ width: 420, height: 720 });
  await search.fill(query);
  await linked.click();
  await page.getByRole('button', { name: '返回看板', exact: true }).click();
  await search.waitFor();
  assert.equal(await search.inputValue(), query);
  assert.ok(await search.evaluate(input => {
    const style = getComputedStyle(input);
    const canvas = document.createElement('canvas').getContext('2d');
    canvas.font = style.font;
    const usable = input.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
    return input.scrollLeft === 0 && canvas.measureText(input.value).width + parseFloat(style.fontSize) <= usable;
  }), 'The full query and its clear affordance fit after returning from the linked conversation');
  assert.equal(await filters.evaluate(button => {
    const box = button.getBoundingClientRect();
    return document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2)?.closest('button') === button;
  }), true);
  await search.fill('');
  await views.selectOption('working');
  await board.getByText('没有正在执行的卡片', { exact: true }).waitFor();
  const dialog = page.getByRole('dialog', { name: '筛选卡片', exact: true });
  const options = dialog.getByRole('region', { name: '状态', exact: true }).getByRole('checkbox');
  for (const [width, height, scale] of [[420, 720, 200], [667, 375, 100]]) {
    await page.setViewportSize({ width, height });
    await page.evaluate(scale => document.documentElement.style.setProperty('font-size', scale + '%', 'important'), scale);
    await filters.click();
    await options.first().waitFor();
    if (width === 420) assert.equal(await options.evaluateAll(choices => new Set(
      choices.map(choice => Math.round(choice.getBoundingClientRect().top))).size), 3);
    assert.ok(await options.evaluateAll(choices => choices.every(choice =>
      choice.getAttribute('aria-checked') === 'false' &&
      getComputedStyle(choice).backgroundColor === 'rgba(0, 0, 0, 0)')));
    const inProgress = dialog.getByRole('checkbox', { name: '进行中', exact: true });
    await inProgress.tap();
    await inProgress.and(page.locator('[aria-checked="true"]')).locator('[data-choice-mark] svg').waitFor();
    await page.keyboard.press('Escape');
    await board.getByText('状态 · 进行中', { exact: true }).waitFor();
    await board.getByRole('button', { name: '清除高级筛选', exact: true }).tap();
  }
});

test('a short landscape board leaves room for a complete card and its actions on first view', async t => {
  const { page, command } = await browserFixture(t);
  const title = '发布之前核对所有交付卡片';
  await command({ op: 'create_card', title, description: '查看剩余条件后打开对话。', priority: 'high' });
  await command({ op: 'create_card', title: '备份完成本次交接操作', status: 'todo' });
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  const board = page.getByRole('main');
  const card = board.getByRole('article', { name: title, exact: true });
  await card.waitFor();
  for (const [width, height] of [[667, 375], [844, 390], [760, 420]]) {
    await page.setViewportSize({ width, height });
    const bounds = await card.boundingBox();
    assert.ok(bounds.y >= 0 && bounds.y + bounds.height <= height + 1,
      `The first card fits without scrolling at ${width}×${height}`);
    assert.ok(await board.getByRole('button', { name: '筛选卡片', exact: true }).evaluate(button => {
      const rect = button.getBoundingClientRect();
      const hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
      return button.contains(hit);
    }));
  }
});

test('the board explains an empty advanced filter and clearing it preserves the search', async t => {
  const { page, command } = await browserFixture(t);
  const title = 'Repair the launch notes';
  await command({ op: 'create_card', title });
  await command({ op: 'create_card', title: 'Another maintenance card' });
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  const board = page.getByRole('main');
  const search = board.getByRole('searchbox', { name: '搜索卡片', exact: true });
  await search.fill('launch');
  await board.getByRole('button', { name: '筛选卡片', exact: true }).click();
  const filters = page.getByRole('dialog', { name: '筛选卡片', exact: true });
  for (const condition of ['紧急', '最近 24 小时']) {
    const choice = filters.getByRole('checkbox', { name: condition, exact: true });
    await choice.click();
    await choice.and(page.locator('[aria-checked="true"]')).waitFor();
  }
  await page.keyboard.press('Escape');
  await filters.waitFor({ state: 'hidden' });
  const applied = board.getByRole('region', { name: '当前高级筛选', exact: true });
  await applied.getByText('优先级 · 紧急', { exact: true }).waitFor();
  await applied.getByText('更新时间 · 最近 24 小时', { exact: true }).waitFor();
  await board.getByText('没有卡片符合当前筛选。', { exact: true }).waitFor();
  await board.getByRole('button', { name: '清除高级筛选', exact: true }).click();
  await board.getByRole('article', { name: title, exact: true }).waitFor();
  assert.equal(await search.inputValue(), 'launch');
  assert.equal(await board.getByRole('article', { name: 'Another maintenance card', exact: true }).count(), 0);
  assert.equal(await board.getByRole('button', { name: '清除高级筛选', exact: true }).count(), 0);
});

test('identically named project filters select different cards and stay distinguishable on the board', async t => {
  const { page, command } = await browserFixture(t);
  const name = '站台交接';
  const { project_id: active } = await command({ op: 'create_project', name, workspace: { roots: [] } });
  const { project_id: archived } = await command({ op: 'create_project', name, workspace: { roots: [] } });
  await command({ op: 'create_card', title: '当前交接清单', project: String(active) });
  await command({ op: 'create_card', title: '历史交接清单', project: String(archived) });
  await command({ op: 'set_project_archived', project_id: archived, archived: true });
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.setViewportSize({ width: 667, height: 375 });
  const board = page.getByRole('main');
  const open = board.getByRole('button', { name: '筛选卡片', exact: true });
  const filters = page.getByRole('dialog', { name: '筛选卡片', exact: true });
  const choices = [
    [name + ' · #' + active, '当前交接清单', '历史交接清单'],
    [name + ' · #' + archived + ' · 已归档', '历史交接清单', '当前交接清单'],
  ];
  for (const [label, expected, excluded] of choices) {
    await open.click();
    const choice = filters.getByRole('checkbox', { name: label, exact: true });
    await choice.click();
    await choice.and(page.locator('[aria-checked="true"]')).waitFor();
    await page.keyboard.press('Escape');
    await filters.waitFor({ state: 'hidden' });
    await board.getByText('项目 · ' + label, { exact: true }).waitFor();
    await board.getByRole('article', { name: expected, exact: true }).waitFor();
    assert.equal(await board.getByRole('article', { name: excluded, exact: true }).count(), 0);
    await board.getByRole('button', { name: '清除高级筛选', exact: true }).click();
  }
});

test('the new-card destination remains visible before submission in large type', async t => {
  const { page } = await browserFixture(t);
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await page.getByRole('main').getByRole('button', { name: '新建卡片', exact: true }).click();
  const editor = page.getByRole('dialog', { name: '新建卡片', exact: true });
  await editor.getByRole('textbox', { name: '标题', exact: true }).fill('核对发布记录');
  await editor.getByRole('textbox', { name: '描述', exact: true }).fill('检查剩余条件后补一条说明。');
  const project = editor.getByRole('combobox', { name: '所属项目', exact: true });
  assert.equal(await project.locator('option:checked').textContent(), '不关联项目');
  for (const field of ['状态', '所属项目']) {
    assert.ok(await editor.getByRole('combobox', { name: field, exact: true }).evaluate(input => {
      const rect = input.getBoundingClientRect();
      const body = input.closest('[data-surface-role="dialog-body"]').getBoundingClientRect();
      const hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
      return rect.top >= body.top - 1 && rect.bottom <= body.bottom + 1 && input.contains(hit);
    }), field);
  }
  await page.setViewportSize({ width: 900, height: 720 });
  await page.waitForFunction(() => {
    const body = document.querySelector('dialog[open] [data-semantic-key="card-option-pair"]');
    const [stage, project] = body?.querySelectorAll('select') ?? [];
    const attachments = document.querySelector('dialog[open] [data-semantic-key="card-content"] [data-file-picker]');
    if (!stage || !project || !attachments) return false;
    const stageBox = stage.getBoundingClientRect();
    const projectBox = project.getBoundingClientRect();
    const bodyBox = body.closest('[data-surface-role="dialog-body"]').getBoundingClientRect();
    const attachmentBox = attachments.getBoundingClientRect();
    return Math.abs(stageBox.y - projectBox.y) < 1 && projectBox.left > stageBox.left &&
      attachmentBox.top >= bodyBox.top && attachmentBox.bottom <= bodyBox.bottom;
  });
  await editor.getByRole('button', { name: '创建卡片', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
});

test('continuous capture confirms each created card inside the open editor', async t => {
  const { page } = await browserFixture(t);
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.setViewportSize({ width: 320, height: 568 });
  const board = page.getByRole('main');
  const open = board.getByRole('button', { name: '新建卡片', exact: true });
  const editor = page.getByRole('dialog', { name: '新建卡片', exact: true });
  const title = editor.getByRole('textbox', { name: '标题', exact: true });
  const stage = editor.getByRole('combobox', { name: '状态', exact: true });
  const continuous = editor.getByRole('checkbox', { name: '创建后继续添加', exact: true });
  const feedback = editor.locator('[data-semantic-key="card-capture-receipt"]');
  await open.click();
  const cancel = editor.getByRole('button', { name: '取消', exact: true });
  const create = editor.getByRole('button', { name: '创建卡片', exact: true });
  const [optionBox, cancelBox, createBox] = await Promise.all([
    continuous.boundingBox(), cancel.boundingBox(), create.boundingBox(),
  ]);
  assert.ok(optionBox.y + optionBox.height <= cancelBox.y && Math.abs(cancelBox.y - createBox.y) <= 2,
    'Cancel and Create share an action row below the continuous-capture option');
  await stage.selectOption('todo');
  await continuous.check();
  for (const name of ['Review the release draft', 'Collect the remaining replies']) {
    await title.fill(name);
    await editor.getByRole('button', { name: '创建卡片', exact: true }).click();
    await feedback.filter({ hasText: `已创建「${name}」，位于「待办」列。` }).waitFor();
    assert.equal(await title.inputValue(), '');
    assert.equal(await stage.inputValue(), 'todo');
    await title.and(page.locator(':focus')).waitFor();
  }
  await editor.getByRole('button', { name: '取消', exact: true }).click();
  await open.click();
  await continuous.check();
  assert.equal(await feedback.count(), 0, 'A new editor does not announce a card saved in a previous editor');
});

test('board filters provide a compact keyboard-searchable assignee list', async t => {
  const fixture = await browserFixture(t);
  const { page } = fixture;
  const profiles = fixture.running.service.config.profiles;
  const variants = Object.fromEntries(Array.from({ length: 14 }, (_, index) => {
    const model = `review-worker-${String(index + 1).padStart(2, '0')}-with-a-long-display-name`;
    return [model, { ...profiles.interactive, model }];
  }));
  await fixture.restart({ profiles: { ...profiles, ...variants } });
  await page.goto(fixture.running.url);
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.getByRole('button', { name: '筛选卡片', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: '筛选卡片', exact: true });
  await dialog.waitFor();
  const clear = dialog.getByRole('button', { name: '清除筛选', exact: true });
  assert.equal(await clear.count(), 0, 'An untouched board has nothing to clear');
  const desktop = await dialog.boundingBox();
  assert.ok(desktop && desktop.width < 600 && desktop.height < 450, 'Collapsed filters fit a compact desktop dialog');
  for (const [stage, label] of [['in_progress', '进行中'], ['in_review', '待审核']]) {
    const lane = page.locator(`[data-board-stage="${stage}"] [data-board-stage-mark] svg path`);
    const choice = dialog.getByRole('checkbox', { name: label, exact: true }).locator('svg path').first();
    const symbol = await lane.getAttribute('d');
    assert.ok(symbol && symbol === await choice.getAttribute('d'), `${label} uses the same icon in its column and filter`);
  }
  const assignee = dialog.locator('details').filter({ hasText: '负责人' });
  const summary = assignee.locator('summary');
  const search = dialog.getByRole('searchbox', { name: '搜索负责人', exact: true });
  const options = dialog.getByRole('region', { name: '负责人选项', exact: true });
  await search.waitFor({ state: 'hidden' });
  await summary.press('Enter');
  await search.waitFor();
  await options.getByRole('region', { name: '人员', exact: true }).getByRole('checkbox', { name: '我', exact: true }).waitFor();
  await options.getByRole('region', { name: '模型', exact: true }).getByRole('checkbox', { name: 'interactive-fixture', exact: true }).waitFor();
  const unassigned = options.getByRole('checkbox', { name: '未分配', exact: true });
  await unassigned.focus();
  assert.equal(await unassigned.getAttribute('aria-checked'), 'false');
  assert.ok(await unassigned.evaluate(button => button.matches(':focus-visible') &&
    getComputedStyle(button).outlineStyle === 'solid' && getComputedStyle(button).backgroundColor === 'rgba(0, 0, 0, 0)'),
  'Keyboard focus does not use the checked appearance');
  await search.focus();
  const models = options.getByRole('region', { name: '模型', exact: true });
  assert.ok(await models.evaluate(group => {
    const viewport = group.closest('[aria-label="负责人选项"]').getBoundingClientRect();
    const heading = group.querySelector('h3').getBoundingClientRect();
    const choices = [...group.querySelectorAll('button')].map(row => row.getBoundingClientRect());
    return heading.height < choices[0].height && choices.filter(row => row.top >= viewport.top - 1 &&
      row.bottom <= viewport.bottom + 1).length >= 2;
  }), 'Compact group headings leave room for at least two model choices at first open');
  await dialog.evaluate(node => {
    window.fixtureBoardResize = new Promise(resolve => {
      window.addEventListener('resize', () => {
        const { top, bottom, height } = node.getBoundingClientRect();
        const visibleTop = window.visualViewport?.offsetTop ?? 0;
        const visibleBottom = visibleTop + (window.visualViewport?.height ?? innerHeight);
        resolve({ top, bottom, height, visibleTop, visibleBottom });
      }, { once: true });
    });
  });
  await page.setViewportSize({ width: 760, height: 420 });
  const initial = await page.evaluate(() => window.fixtureBoardResize);
  assert.ok(initial.height > 0 && initial.top >= initial.visibleTop && initial.bottom <= initial.visibleBottom,
    `The first resized layout fits the visible viewport: ${JSON.stringify(initial)}`);
  const compact = await dialog.boundingBox();
  assert.ok(compact && compact.y >= 0 && compact.y + compact.height <= 420);
  await options.evaluate(list => list.scrollIntoView({ block: 'center' }));
  await options.hover();
  await page.mouse.wheel(0, 95);
  await page.waitForFunction(id => document.getElementById(id)?.scrollTop > 0, await options.getAttribute('id'));
  const rows = options.getByRole('checkbox');
  const last = rows.last();
  await search.focus();
  for (let index = 0, count = await rows.count(); index < count; index++) await page.keyboard.press('Tab');
  await page.waitForFunction(({ listId, optionId }) => {
    const list = document.getElementById(listId);
    const option = document.getElementById(optionId);
    if (!list || document.activeElement !== option || list.scrollTop <= 0) return false;
    const row = option.getBoundingClientRect(), bounds = list.getBoundingClientRect();
    const body = list.closest('[data-surface-role="dialog-body"]').getBoundingClientRect();
    return row.top >= Math.max(0, bounds.top, body.top) - 1
      && row.bottom <= Math.min(innerHeight, bounds.bottom, body.bottom) + 1;
  }, { listId: await options.getAttribute('id'), optionId: await last.getAttribute('id') });
  const worker = options.getByRole('checkbox', { name: 'review-worker-14-with-a-long-display-name', exact: true });
  await search.fill('WORKER-14');
  await worker.waitFor();
  assert.equal(await options.getByRole('checkbox').count(), 1);
  await search.press('Tab');
  await page.waitForFunction(id => document.activeElement?.id === id, await worker.getAttribute('id'));
  await page.keyboard.press('Space');
  await worker.and(page.locator('[aria-checked="true"]')).waitFor();
  await search.fill('does not match a model');
  assert.equal(await worker.getAttribute('aria-checked'), 'true');
  await summary.press('Enter');
  assert.equal(await summary.textContent(), '负责人 · 1');
  await summary.press('Enter');
  await worker.waitFor();
  await clear.click();
  await clear.waitFor({ state: 'hidden' });
  await options.getByText('没有匹配的负责人。', { exact: true }).waitFor();
  await search.clear();
  for (const label of ['interactive-fixture', '未分配', '未分配项目']) {
    const choice = dialog.getByRole('checkbox', { name: label, exact: true });
    await choice.click();
    await choice.and(page.locator('[aria-checked="true"]')).waitFor();
    await choice.click();
    await choice.and(page.locator('[aria-checked="false"]')).waitFor();
  }
});

test('narrow board search brings a matching card into view again after opening its conversation', async t => {
  const { page, command } = await browserFixture(t);
  const title = 'Completed milestone for board search';
  const { task_id } = await command({ op: 'create_idle', profile: 'demo' });
  await command({ op: 'create_card', title, status: 'done', task_id });
  await page.setViewportSize({ width: 320, height: 568 });
  const visitBoard = async () => {
    await page.getByRole('button', { name: '全局导航', exact: true }).click();
    await page.getByRole('button', { name: '卡片看板', exact: true }).filter({ visible: true }).click();
  };
  await visitBoard();
  const search = page.getByRole('searchbox', { name: '搜索卡片', exact: true });
  const assertCardInView = () => page.waitForFunction(text => {
    const card = [...document.querySelectorAll('[data-card-id]')].find(node => node.dataset.cardTitle === text);
    if (!card) return false;
    const track = card.closest('[data-page-region="board-stages"]');
    const bounds = card.getBoundingClientRect();
    const port = track.getBoundingClientRect();
    return bounds.left >= port.left - 1 && bounds.right <= port.right + 1;
  }, title);
  await search.fill(title);
  await assertCardInView();
  const open = page.getByRole('article', { name: title, exact: true })
    .getByRole('button', { name: '打开对话', exact: true });
  await open.click();
  const reader = page.locator(`main[data-view="main-task/${task_id}"], main [data-view="main-task/${task_id}"]`);
  await reader.waitFor();
  await page.goBack();
  const verifyReturn = async () => {
    await open.and(page.locator(':focus')).waitFor();
    assert.equal(await search.inputValue(), title);
    await assertCardInView();
  };
  await verifyReturn();
  await page.goForward();
  await reader.waitFor();
  await reader.getByRole('button', { name: '返回看板', exact: true }).click();
  await verifyReturn();
});

test('returning from a linked conversation restores the card detail and its scroll position', { timeout: 60000 }, async t => {
  const { page, command } = await browserFixture(t);
  const title = '发布前检查的关联对话';
  const { task_id } = await command({ op: 'create_idle', profile: 'demo' });
  const { task: { title: linkedTitle } } = await command({ op: 'read', task_id });
  await command({ op: 'create_card', title, status: 'done', task_id,
    description: '请记录本次验收的版本和关键操作。'.repeat(90) });
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await page.getByRole('button', { name: '全局导航', exact: true }).click();
  await page.getByRole('button', { name: '卡片看板', exact: true }).filter({ visible: true }).click();
  const search = page.getByRole('searchbox', { name: '搜索卡片', exact: true });
  const opener = page.getByRole('button', { name: `打开 ${title}`, exact: true });
  const dialog = page.getByRole('dialog', { name: '卡片详情', exact: true });
  const link = dialog.getByRole('button', { name: linkedTitle, exact: true });
  const body = dialog.locator(':scope > [data-surface-role="dialog-body"]');
  const reader = page.locator(`[data-view="main-task/${task_id}"]`).filter({ visible: true });
  await search.fill('发布前检查');
  for (const width of [420, 900]) {
    await page.setViewportSize({ width, height: 720 });
    await opener.click();
    await link.waitFor();
    assert.equal(await dialog.getByText('生成', { exact: true }).count(), 0);
    for (const field of ['项目', '负责人', '标签']) {
      assert.equal(await dialog.getByText(field, { exact: true }).count(), 0);
    }
    for (const control of [link, dialog.getByRole('button', { name: '编辑卡片', exact: true })]) {
      assert.ok(await control.evaluate(node => {
        const box = node.getBoundingClientRect();
        return node.contains(document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2));
      }), 'The link and common card action are on the first screen');
    }
    await body.hover({ position: { x: 15, y: 80 } });
    await page.mouse.wheel(0, 38);
    await page.waitForFunction(() =>
      document.querySelector('dialog[data-semantic-key="card-details"] > [data-surface-role="dialog-body"]').scrollTop > 15);
    const position = await body.evaluate(node => node.scrollTop);
    await link.click();
    await reader.waitFor();
    if (width === 420) await reader.getByRole('button', { name: '返回看板', exact: true }).click();
    else await page.goBack();
    await link.and(page.locator(':focus')).waitFor();
    assert.equal(await body.evaluate(node => node.scrollTop), position);
    assert.equal(await search.inputValue(), '发布前检查');
    await dialog.getByRole('button', { name: '关闭面板', exact: true }).click();
    await opener.and(page.locator(':focus')).waitFor();
  }
});

test('a renamed card remains accessible when the current query excludes it', async t => {
  const { page, command } = await browserFixture(t);
  const oldTitle = 'Prior release check';
  const newTitle = 'VPSUXDA8 · 窄屏新卡去向';
  const { card_id } = await command({ op: 'create_card', title: oldTitle });
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  const board = page.getByRole('main');
  const search = board.getByRole('searchbox', { name: '搜索卡片', exact: true });
  await search.fill(oldTitle);
  await board.getByRole('article', { name: oldTitle, exact: true })
    .getByRole('button', { name: '卡片操作', exact: true }).click();
  await page.getByRole('menu', { name: '卡片操作', exact: true })
    .getByRole('button', { name: '编辑卡片', exact: true }).click();
  const editor = page.getByRole('dialog', { name: '编辑卡片', exact: true });
  await editor.getByRole('textbox', { name: '标题', exact: true }).fill(newTitle);
  await editor.getByRole('button', { name: '保存', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  const saved = board.getByRole('status').filter({ hasText: `「${newTitle}」已保存。当前筛选未显示这张卡片。` });
  await saved.waitFor();
  assert.equal(await search.inputValue(), oldTitle);
  assert.equal((await command({ op: 'read_card', card_id })).title, newTitle);
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await board.getByRole('button', { name: '查看已保存的卡片', exact: true }).click();
  const details = page.getByRole('dialog', { name: '卡片详情', exact: true });
  const rendered = details.getByText(newTitle, { exact: true });
  await rendered.waitFor();
  assert.deepEqual(await rendered.evaluate(node => [...node.children].map(part => {
    const range = document.createRange();
    range.selectNodeContents(part);
    return { text: part.textContent, lines: [...range.getClientRects()].filter(rect => rect.width > 0).length };
  })), [{ text: 'VPSUXDA8 ·', lines: 1 }, { text: '窄屏新卡去向', lines: 1 }]);
  await page.keyboard.press('Escape');
  await details.waitFor({ state: 'hidden' });
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
  await search.fill(newTitle);
  await board.getByRole('article', { name: newTitle, exact: true }).waitFor();
  await saved.waitFor({ state: 'hidden' });
});

test('enabling board automation includes existing eligible cards and disabling preserves active conversations', async t => {
  const { page, command, running, requests, finish } = await browserFixture(t);
  await command({ op: 'board_settings', automatic: false, draft_profile: '' });
  const title = 'Run the existing priority card';
  const assigned = { assignee: 'profile/interactive' };
  const active = await command({ op: 'create_card', title, status: 'todo', priority: 'urgent', ...assigned });
  const waiting = await command({ op: 'create_card', title: 'Wait for the assigned model', status: 'in_progress', ...assigned });
  const planning = await command({ op: 'create_card', title: 'Keep the card in planning', status: 'backlog', ...assigned });
  const unassigned = await command({ op: 'create_card', title: 'Leave the card unassigned', status: 'todo' });
  const read = ({ card_id }) => command({ op: 'read_card', card_id });
  assert.equal((await read(active)).task_id, null);
  assert.equal(requests.length, 0);

  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.setViewportSize({ width: 390, height: 620 });
  await page.getByRole('button', { name: '看板设置', exact: true }).click();
  const settings = page.getByRole('dialog', { name: '看板设置', exact: true });
  const guidance = settings.getByText('启用后，符合条件的现有卡片会自动排队。', { exact: true });
  await guidance.waitFor();
  const automation = settings.getByRole('switch', { name: '自动执行', exact: true });
  await automation.and(page.locator('[aria-checked="false"]')).waitFor();
  const noteBox = await guidance.boundingBox();
  const buttonBox = await automation.boundingBox();
  assert.ok(noteBox && buttonBox && noteBox.x >= 0 && noteBox.x + noteBox.width <= 390);
  assert.ok(noteBox.y + noteBox.height <= 620 && noteBox.x + noteBox.width <= buttonBox.x &&
    noteBox.y < buttonBox.y + buttonBox.height && buttonBox.y < noteBox.y + noteBox.height,
    'The guidance sits beside its switch at a compact width');
  assert.ok(buttonBox.width >= 44 && buttonBox.height >= 44, 'The switch has a touch-sized target');
  await automation.click();
  await automation.and(page.locator('[aria-checked="true"]')).waitFor();
  await settings.getByText(/正在运行的对话会继续/).waitFor();
  const deadline = Date.now() + 15000;
  while (!requests.length && Date.now() < deadline) await delay(10);
  assert.ok(JSON.stringify(requests[0]?.input)?.includes(title), 'The existing priority card must reach the model');
  const started = await read(active);
  assert.notEqual(started.task_id, null);
  assert.equal((await read(waiting)).activity, 'queued');
  assert.equal((await read(planning)).task_id, null);
  assert.equal((await read(unassigned)).task_id, null);

  await page.keyboard.press('Escape');
  await settings.waitFor({ state: 'hidden' });
  const queued = page.getByRole('article', { name: 'Wait for the assigned model', exact: true });
  await queued.getByText('排队中', { exact: true }).waitFor();
  await queued.getByRole('button', { name: '关联对话', exact: true }).waitFor();
  assert.equal(await queued.getByRole('button', { name: '打开对话', exact: true }).count(), 0);
  await page.getByRole('button', { name: '看板设置', exact: true }).click();
  await automation.press('Space');
  await automation.and(page.locator('[aria-checked="false"]')).waitFor();
  await guidance.waitFor();
  assert.equal(requests[0].closed, false);
  finish(0, { text: 'The existing card finished normally.' });
  await taskIdle(running.service, started.task_id);
  const after = await read(waiting);
  assert.equal(after.task_id, null);
  assert.equal(after.activity, 'not_started');
  assert.equal(requests.length, 1);
});

test('an archived card can be restored and its active actions are immediately available', async t => {
  const { page, command } = await browserFixture(t);
  await command({ op: 'board_settings', automatic: false, draft_profile: '' });
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  const trigger = page.getByRole('button', { name: '归档卡片', exact: true });
  const archive = page.getByRole('dialog', { name: '归档卡片', exact: true });
  const empty = archive.getByText('没有归档的卡片。', { exact: true });
  await trigger.click();
  await empty.waitFor();
  await page.keyboard.press('Escape');
  await archive.waitFor({ state: 'hidden' });
  await page.waitForFunction(id => document.activeElement?.id === id, await trigger.getAttribute('id'));

  const title = 'Archived model-assigned card';
  const { card_id } = await command({ op: 'create_card', title, status: 'todo', assignee: 'profile/interactive' });
  const read = () => command({ op: 'read_card', card_id });
  const { revision } = await read();
  await command({ op: 'archive_card', card_id, revision });
  await trigger.click();
  const card = archive.getByRole('article', { name: title, exact: true });
  await card.waitFor();

  await page.setViewportSize({ width: 390, height: 520 });
  await card.waitFor();
  await card.getByRole('button', { name: '卡片操作', exact: true }).click();
  const actions = page.getByRole('menu', { name: '卡片操作', exact: true });
  const restore = actions.getByRole('button', { name: '恢复卡片', exact: true });
  await restore.waitFor();
  assert.deepEqual(await actions.getByRole('button').evaluateAll(buttons =>
    buttons.map(button => button.getAttribute('aria-label'))), ['恢复卡片', '删除卡片']);
  await restore.click();
  await empty.waitFor();
  assert.equal((await read()).archived, false);

  await page.keyboard.press('Escape');
  await archive.waitFor({ state: 'hidden' });
  await page.getByRole('article', { name: title, exact: true })
    .getByRole('button', { name: '卡片操作', exact: true }).click();
  const move = actions.getByRole('button', { name: '移动卡片', exact: true });
  await move.waitFor();
  assert.deepEqual(await actions.getByRole('button').evaluateAll(buttons =>
    buttons.map(button => button.getAttribute('aria-label'))),
  ['移动卡片', '编辑卡片', '启动对话', '归档卡片', '置顶卡片', '删除卡片']);
  for (const action of await actions.getByRole('button').all()) assert.equal(await action.isEnabled(), true);
  await move.click();
  await page.getByRole('dialog', { name: '移动卡片', exact: true }).waitFor();
});

test('a card with a running conversation explains why deletion has to wait', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile } = fixture;
  await command({ op: 'board_settings', automatic: false, draft_profile: '' });
  const { task_id } = await command({ op: 'create', profile, message: 'Conversation still running' });
  const title = 'Card with ongoing work';
  await command({ op: 'create_card', title, task_id });
  for (let attempt = 0; !fixture.requests.length && attempt < 200; attempt++) await delay(25);
  assert.ok(fixture.requests.length, 'The linked conversation has work in flight');
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  const card = page.getByRole('article', { name: title, exact: true });
  await card.getByRole('button', { name: '卡片操作', exact: true }).click();
  const menu = page.getByRole('menu', { name: '卡片操作', exact: true });
  const remove = menu.getByRole('button', { name: '删除卡片', exact: true });
  await remove.waitFor();
  assert.ok(await remove.isDisabled());
  assert.equal(await remove.getAttribute('data-help'), '正在执行的对话或工作流结束后，才能删除这张卡片。');
  await page.keyboard.press('Escape');
  await menu.waitFor({ state: 'hidden' });

  fixture.finish(fixture.requests[0].index, { output: [] });
  await taskIdle(fixture.running.service, task_id);
  await card.getByRole('button', { name: '卡片操作', exact: true }).click();
  await remove.click();
  const confirmation = page.locator('dialog[data-semantic-key="confirmation"]');
  await confirmation.getByRole('button', { name: '删除', exact: true }).click();
  await card.waitFor({ state: 'hidden' });
});

test('new card text checks guide the relevant field in Chinese', async t => {
  const { page, command } = await browserFixture(t);
  await page.setViewportSize({ width: 1280, height: 720 });
  await command({ op: 'board_settings', automatic: false, draft_profile: 'interactive' });
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.getByRole('button', { name: '新建卡片', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: '新建卡片', exact: true });
  const title = dialog.getByRole('textbox', { name: '标题', exact: true });
  const description = dialog.getByRole('textbox', { name: '描述', exact: true });
  const create = dialog.getByRole('button', { name: '创建卡片', exact: true });
  async function reason(message) {
    const alert = dialog.getByRole('alert').filter({ hasText: message });
    await alert.waitFor();
    await dialog.locator('[data-semantic-key="editor-commit-reason"]').waitFor({ state: 'hidden' });
    assert.equal(await alert.count(), 1);
    assert.equal(await create.isEnabled(), false);
    const [field, help, body] = await Promise.all([
      title.boundingBox(), alert.boundingBox(), dialog.locator('[data-surface-role="dialog-body"]').boundingBox(),
    ]);
    assert.ok(field && help && body && help.y >= field.y + field.height - 1 &&
      help.y - field.y - field.height < 24 && help.y + help.height <= body.y + body.height,
    'The validation appears beside the title, inside the editor body');
  }
  const ready = async () => page.waitForFunction(id => {
    const button = document.getElementById(id);
    return button && !button.disabled && button.getAttribute('aria-disabled') !== 'true';
  }, await create.getAttribute('id'));
  async function missingTitle(prompt) {
    await dialog.getByRole('alert').waitFor({ state: 'hidden' });
    await dialog.locator('[data-semantic-key="editor-commit-reason"]').waitFor({ state: 'hidden' });
    await page.waitForFunction(({ id, prompt }) => {
      const submit = document.getElementById(id);
      return submit?.getAttribute('aria-disabled') === 'true' && submit.getAttribute('data-help') === prompt;
    }, { id: await create.getAttribute('id'), prompt });
    assert.equal(await create.getAttribute('title'), null);
  }
  await missingTitle(null);
  assert.equal(await title.getAttribute('placeholder'), '请输入标题');
  assert.equal(await description.getAttribute('placeholder'), null);
  await title.fill('\u3000 ');
  await missingTitle('请输入标题。');

  await description.fill('Use this description as the source');
  await dialog.getByText('更多卡片选项', { exact: true }).click();
  await missingTitle('请输入标题。');
  await page.waitForFunction(() => {
    const dialog = document.querySelector('dialog[open]');
    const body = dialog?.querySelector('[data-surface-role="dialog-body"]');
    const bounds = dialog?.getBoundingClientRect();
    return body && bounds && bounds.height < innerHeight - 48 && body.scrollHeight <= body.clientHeight + 1;
  });
  const assisted = dialog.getByRole('checkbox', { name: '用模型整理标题和描述', exact: true });
  await assisted.check();
  await ready();
  await description.clear();
  await missingTitle('请输入标题或描述。');

  await assisted.uncheck();
  await title.fill('长'.repeat(667));
  await reason('标题太长，请缩短。');
  await title.clear();
  await missingTitle(null);
  await title.fill('Ready to save');
  await ready();
  await create.click();
  await dialog.waitFor({ state: 'hidden' });
  await page.getByRole('article', { name: 'Ready to save', exact: true }).waitFor();
});

test('assisted card creation keeps model selection truthful when the catalog changes', async t => {
  const fixture = await browserFixture(t, { images: true });
  const { page, command, upstream, running } = fixture;
  const delegate = upstream.options.respond;
  const requests = [];
  let models = [];
  const complete = (response, text) => {
    const output = [{ type: 'message', role: 'assistant', content: [{ type: 'output_text', text }] }];
    response.writeHead(200, { 'content-type': 'text/event-stream' });
    response.end(`data: ${JSON.stringify({ type: 'response.completed', response: { status: 'completed', output } })}\n\n`);
  };
  upstream.options.respond = async (entry, response) => {
    if (new URL(entry.url, upstream.address).pathname === '/v1/models') {
      response.writeHead(200, { 'content-type': 'application/json' });
      response.end(JSON.stringify({ models }));
      return;
    }
    const schema = entry.body.text?.format?.schema;
    if (schema?.properties?.title && schema?.properties?.description) {
      requests.push(entry.body.model);
      complete(response, JSON.stringify({ title: 'Organized card', description: 'A completed model draft' }));
      return;
    }
    return delegate(entry, response);
  };
  async function refresh(slugs) {
    models = slugs.map(slug => ({ slug, display_name: slug, visibility: 'list', context_window: 128000,
      effective_context_window_percent: 100, default_reasoning_level: 'medium',
      supported_reasoning_levels: [{ effort: 'medium' }] }));
    const response = await fetch(`${running.address}/api/accounts/refresh`, {
      method: 'POST', headers: { authorization: `Bearer ${running.token}`, 'content-type': 'application/json' }, body: '{}',
    });
    assert.equal(response.status, 200, await response.clone().text());
    const reply = await response.json();
    assert.ok(reply.ok, JSON.stringify(reply));
    return reply.result.profiles;
  }
  const configured = await refresh(['image-fixture', 'replacement-fixture']);
  const replacement = configured.find(model => model.name === 'replacement-fixture');
  assert.ok(replacement?.key);
  await command({ op: 'board_settings', automatic: false, draft_profile: fixture.profile });
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();

  const dialog = page.getByRole('dialog', { name: '新建卡片', exact: true });
  const create = dialog.getByRole('button', { name: '创建卡片', exact: true });
  const assisted = dialog.getByRole('checkbox', { name: '用模型整理标题和描述', exact: true });
  const profile = dialog.getByRole('combobox', { name: '整理用的模型', exact: true });
  async function openAssistedCard(title) {
    await page.getByRole('button', { name: '新建卡片', exact: true }).click();
    await dialog.getByRole('textbox', { name: '标题', exact: true }).fill(title);
    await profile.waitFor({ state: 'hidden' });
    await assisted.check();
  }
  const selected = label => profile.locator('option:checked').filter({ hasText: label }).waitFor({ state: 'attached' });
  async function blocked(message) {
    await selected('请选择模型');
    await dialog.getByRole('alert').filter({ hasText: message }).waitFor();
    assert.equal(await create.isEnabled(), false);
  }

  await openAssistedCard('A valid Board default');
  await selected('看板默认模型');
  await create.click();
  await dialog.waitFor({ state: 'hidden' });
  await page.getByRole('article', { name: 'Organized card', exact: true }).waitFor();
  assert.deepEqual(requests, ['image-fixture']);

  await openAssistedCard('Preserve this card draft');
  await selected('看板默认模型');
  await refresh(['replacement-fixture']);
  await blocked('看板默认整理模型不可用，请选择其他模型。');
  assert.ok(!(await profile.locator('option').allTextContents()).includes('看板默认模型'));
  await profile.selectOption(replacement.key);
  for (const state of ['hidden', 'visible']) {
    await assisted.press('Space');
    await profile.waitFor({ state });
    assert.equal(await assisted.evaluate(node => document.activeElement === node), true);
  }
  assert.equal(await profile.inputValue(), replacement.key);
  await page.waitForFunction(() => {
    const submit = document.querySelector('dialog[open] button[data-semantic-key="submit"]');
    return submit && !submit.disabled && submit.getAttribute('aria-disabled') !== 'true';
  });
  await refresh(['image-fixture']);
  await blocked('所选整理模型不可用，请重新选择。');
  assert.ok((await profile.locator('option').allTextContents()).includes('看板默认模型'));
  await assisted.uncheck();
  await profile.waitFor({ state: 'hidden' });
  await create.click();
  await dialog.waitFor({ state: 'hidden' });
  assert.ok((await command({ op: 'list_cards' })).cards.some(card => card.title === 'Preserve this card draft'));
  assert.deepEqual(requests, ['image-fixture']);

  await refresh(['replacement-fixture']);
  await page.getByRole('button', { name: '看板设置', exact: true }).click();
  const settingsProfile = page.getByRole('combobox', { name: '默认整理模型', exact: true });
  await settingsProfile.locator('option:checked').filter({ hasText: '请选择模型' }).waitFor({ state: 'attached' });
});

test('assisted card creation can fall back to manual save when no drafting model exists', async t => {
  const fixture = await browserFixture(t);
  const { page, command, requests } = fixture;
  const { demo } = fixture.running.service.config.profiles;
  await fixture.restart({ profiles: { demo } });
  await page.goto(fixture.running.url);
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.getByRole('button', { name: '新建卡片', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: '新建卡片', exact: true });
  const title = 'Preserve this card draft';
  await dialog.getByRole('textbox', { name: '标题', exact: true }).fill(title);
  const assisted = dialog.getByRole('checkbox', { name: '用模型整理标题和描述', exact: true });
  await assisted.check();
  await dialog.getByRole('alert').filter({ hasText: '没有可用的整理模型。请配置模型，或关闭模型整理。' }).waitFor();
  const profile = dialog.getByRole('combobox', { name: '整理用的模型', exact: true });
  assert.deepEqual(await profile.locator('option').allTextContents(), ['请选择模型']);
  const create = dialog.getByRole('button', { name: '创建卡片', exact: true });
  assert.equal(await create.isEnabled(), false);
  await assisted.uncheck();
  await create.click();
  await dialog.waitFor({ state: 'hidden' });
  const [saved] = (await command({ op: 'list_cards' })).cards;
  assert.equal(saved.title, title);
  assert.equal(requests.length, 0);
});

test('card save shows whether a model will start, wait, or remain manual', async t => {
  const { page, command, running, requests, finish } = await browserFixture(t);
  let assessments = 0;
  page.on('request', request => {
    if (request.url().endsWith('/api/assess')) assessments++;
  });
  const settings = automatic => command({ op: 'board_settings', automatic, draft_profile: 'interactive' });
  await settings(true);
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  const newCard = async title => {
    await page.getByRole('button', { name: '新建卡片', exact: true }).click();
    const dialog = page.getByRole('dialog', { name: '新建卡片', exact: true });
    await dialog.getByRole('textbox', { name: '标题', exact: true }).fill(title);
    await dialog.getByText('更多卡片选项', { exact: true }).click();
    await dialog.getByRole('combobox', { name: '负责人', exact: true }).selectOption('profile/interactive');
    return dialog;
  };
  const stage = dialog => dialog.getByRole('combobox', { name: '状态', exact: true });
  const consequence = (dialog, text) => dialog.locator('[data-surface-role="dialog-actions"]')
    .getByText(text, { exact: true }).waitFor();

  const title = 'Review the rollout';
  await page.setViewportSize({ width: 390, height: 844 });
  const first = await newCard(title);
  assert.equal(await stage(first).inputValue(), 'backlog');
  await consequence(first, '只保存卡片。移到「待办」可自动排队。');
  const prediction = await first.getByText('只保存卡片。移到「待办」可自动排队。', { exact: true }).boundingBox();
  const submit = await first.getByRole('button', { name: '创建卡片', exact: true }).boundingBox();
  for (const box of [prediction, submit]) {
    assert.ok(box && box.x >= 0 && box.y >= 0 && box.x + box.width <= 390 && box.y + box.height <= 844);
  }
  assert.ok(prediction.y + prediction.height <= submit.y);
  await page.setViewportSize({ width: 1280, height: 900 });
  const assessed = assessments;
  const { task_id } = await command({ op: 'create_idle', profile: 'demo' });
  await page.getByText(`Task #${task_id}`, { exact: true }).waitFor({ state: 'attached' });
  await consequence(first, '只保存卡片。移到「待办」可自动排队。');
  assert.equal(assessments, assessed, 'Unrelated commits retain the board preview without a request');
  const optionFields = ['状态', '所属项目']
    .map(name => first.getByRole('combobox', { name, exact: true }));
  await page.waitForFunction(ids => {
    const boxes = ids.map(id => document.getElementById(id)?.getBoundingClientRect());
    const beside = (first, second) => first && second && Math.abs(first.y - second.y) <= 1 && first.right <= second.left;
    return beside(boxes[0], boxes[1]);
  }, await Promise.all(optionFields.map(field => field.getAttribute('id'))));
  const upload = first.locator('input[type="file"]').and(first.getByLabel('添加附件', { exact: true }));
  const labels = first.getByRole('textbox', { name: '标签', exact: true });
  const labelLines = await labels.evaluate(input => {
    const style = getComputedStyle(input);
    return (input.clientHeight - parseFloat(style.paddingBlockStart) - parseFloat(style.paddingBlockEnd)) /
      parseFloat(style.lineHeight);
  });
  assert.ok(labelLines <= 1.2, 'Empty labels use one compact line');
  await labels.fill('发布\n体验走查');
  assert.equal(await labels.inputValue(), '发布\n体验走查');
  assert.ok(await upload.evaluate(input => {
    const control = input.closest('label');
    const icon = control.querySelector('svg').getBoundingClientRect();
    const text = Array.from(control.childNodes).find(node => node.nodeType === Node.TEXT_NODE && node.textContent.trim());
    const range = document.createRange();
    range.selectNodeContents(text);
    const label = range.getBoundingClientRect();
    return label.left >= icon.right && label.left - icon.right < 12
      && icon.top < label.bottom && label.top < icon.bottom;
  }), 'The attachment label and paperclip are in one adjacent control');
  assert.ok(await upload.evaluate(input => {
    const dialog = input.closest('dialog');
    const attachment = input.closest('label').getBoundingClientRect();
    const description = dialog.querySelector('textarea[data-semantic-key="description"]').getBoundingClientRect();
    const options = dialog.querySelector('[data-semantic-key="card-options"] > summary').getBoundingClientRect();
    return attachment.top >= description.bottom && attachment.top - description.bottom <= 12 &&
      attachment.bottom <= options.top;
  }), 'Attachments follow the description, above the options');
  const drafting = first.getByRole('checkbox', { name: '用模型整理标题和描述', exact: true });
  const continuous = first.getByRole('checkbox', { name: '创建后继续添加', exact: true });
  const [captureBox, draftingBox] = await Promise.all([continuous, drafting].map(checkbox => checkbox.evaluate(input => {
    const control = input.closest('[data-control-target="checkbox"]').getBoundingClientRect();
    const text = input.closest('label').querySelector(':scope > span:not([data-control-target])').getBoundingClientRect();
    return { beforeLabel: control.right <= text.left && control.top < text.bottom && text.top < control.bottom,
      footer: input.closest('footer') !== null };
  })));
  assert.ok(captureBox.beforeLabel && draftingBox.beforeLabel && captureBox.footer && !draftingBox.footer,
    'Continue capture belongs with the commit, and assistance stays with the card fields');
  await drafting.check();
  await consequence(first, '保存后先生成卡片内容，暂不启动对话。');
  await stage(first).selectOption('todo');
  await consequence(first, '保存后先生成卡片内容，成功后自动排队。');
  assert.deepEqual((await command({ op: 'list_cards' })).cards, []);
  await drafting.uncheck();
  await stage(first).selectOption('backlog');
  await consequence(first, '只保存卡片。移到「待办」可自动排队。');
  await first.getByRole('button', { name: '创建卡片', exact: true }).click();
  await first.waitFor({ state: 'hidden' });
  const [saved] = (await command({ op: 'list_cards' })).cards;
  assert.equal(saved.status, 'backlog');
  assert.equal(saved.task_id, null);
  assert.deepEqual(saved.labels, ['发布', '体验走查']);

  const card = page.getByRole('article', { name: title, exact: true });
  await card.getByRole('button', { name: '卡片操作', exact: true }).click();
  await page.getByRole('button', { name: '编辑卡片', exact: true }).click();
  const edit = page.getByRole('dialog', { name: '编辑卡片', exact: true });
  await edit.getByText('更多卡片选项', { exact: true }).click();
  const editLabels = edit.getByRole('textbox', { name: '标签', exact: true });
  assert.equal(await editLabels.inputValue(), '发布\n体验走查');
  await editLabels.fill('体验走查\n已复核');
  await stage(edit).selectOption('todo');
  await consequence(edit, '保存后会尝试启动对话。');
  await settings(false);
  await consequence(edit, '只保存卡片。对话需要手动启动。');
  await settings(true);
  await consequence(edit, '保存后会尝试启动对话。');
  await edit.getByRole('button', { name: '保存', exact: true }).click();
  await edit.waitFor({ state: 'hidden' });
  const active = await command({ op: 'read_card', card_id: saved.card_id });
  assert.equal(active.status, 'in_progress');
  assert.notEqual(active.task_id, null);
  assert.deepEqual(active.labels, ['体验走查', '已复核']);
  const movedTrigger = page.locator('[data-board-stage="in_progress"]')
    .getByRole('article', { name: title, exact: true }).getByRole('button', { name: '卡片操作', exact: true });
  await movedTrigger.waitFor();
  await page.waitForFunction(key => document.activeElement?.id === key, await movedTrigger.getAttribute('id'));

  const waitingTitle = 'Review the follow-up';
  const second = await newCard(waitingTitle);
  await stage(second).selectOption('todo');
  await consequence(second, '保存后进入队列，等模型空闲再尝试启动对话。');
  await second.getByRole('button', { name: '创建卡片', exact: true }).click();
  await second.waitFor({ state: 'hidden' });
  const waiting = (await command({ op: 'list_cards' })).cards.find(card => card.title === waitingTitle);
  assert.equal(waiting.activity, 'queued');
  assert.equal(waiting.task_id, null);

  const deadline = Date.now() + 5000;
  while (!requests.length && Date.now() < deadline) await delay(10);
  assert.ok(requests[0], 'The first card must reach the fixture model');
  finish(0, { text: 'The rollout is ready.' });
  await taskIdle(running.service, active.task_id);
  await page.locator('[data-board-stage="in_progress"]')
    .getByRole('article', { name: waitingTitle, exact: true }).waitFor();
  const started = await command({ op: 'read_card', card_id: waiting.card_id });
  assert.notEqual(started.task_id, null);
});

test('the mobile card editor keeps real repairs visible and missing model choice neutral', async t => {
  const { page, command, requests, finish } = await browserFixture(t);
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.setViewportSize({ width: 390, height: 500 });
  await page.getByRole('button', { name: '新建卡片', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: '新建卡片', exact: true });
  const title = dialog.getByRole('textbox', { name: '标题', exact: true });
  const description = dialog.getByRole('textbox', { name: '描述', exact: true });
  const body = dialog.locator('[data-surface-role="dialog-body"]');
  const footer = dialog.locator('[data-surface-role="dialog-actions"]');
  const submit = footer.getByRole('button', { name: '创建卡片', exact: true });
  const reasonText = '请选择整理用的模型。';
  const reason = footer.locator('[data-semantic-key="editor-commit-reason"]');
  const titleError = '标题太长，请缩短。';
  const titleReason = body.getByRole('alert').filter({ hasText: titleError });
  await title.fill('长'.repeat(667));
  await titleReason.waitFor();
  await reason.waitFor({ state: 'hidden' });
  const options = dialog.getByText('更多卡片选项', { exact: true });
  await options.click();
  await body.evaluate(node => { node.scrollTop = node.scrollHeight; });
  await reason.filter({ hasText: titleError }).waitFor();
  await titleReason.waitFor({ state: 'hidden' });
  await description.focus();
  for (const label of ['所属项目', '状态']) {
    await page.keyboard.press('Shift+Tab');
    assert.equal(await dialog.getByRole('combobox', { name: label, exact: true })
      .evaluate(element => element === document.activeElement), true);
  }
  await page.keyboard.press('Shift+Tab');
  assert.equal(await title.evaluate(element => element === document.activeElement), true);
  await body.evaluate(node => { node.scrollTop = 0; });
  await titleReason.waitFor();
  await reason.waitFor({ state: 'hidden' });
  await title.fill('A card with a long description');
  await titleReason.waitFor({ state: 'hidden' });

  await options.click();
  const stage = dialog.getByRole('combobox', { name: '状态', exact: true });
  await stage.waitFor({ state: 'visible' });
  await description.fill('Review this step and keep the details in the card.\n'.repeat(18));
  const assisted = dialog.getByRole('checkbox', { name: '用模型整理标题和描述', exact: true });
  const model = dialog.getByRole('combobox', { name: '整理用的模型', exact: true });
  await model.waitFor({ state: 'hidden' });
  await assisted.check();
  const submitId = await submit.getAttribute('id');
  async function needsModel() {
    await page.waitForFunction(({ submitId, reasonText }) => {
      const button = document.getElementById(submitId);
      return button?.getAttribute('aria-disabled') === 'true' &&
        (button.getAttribute('aria-describedby') ?? '').split(/\s+/)
          .some(id => document.getElementById(id)?.textContent === reasonText);
    }, { submitId, reasonText });
    assert.equal(await dialog.getByRole('alert').count(), 0);
    await reason.waitFor({ state: 'hidden' });
  }
  await model.scrollIntoViewIfNeeded();
  assert.equal(await model.locator('option:checked').textContent(), '请选择模型');
  const [textBox, toggleBox, modelBox, optionsBox] = await Promise.all(
    [description, assisted, model, options].map(control => control.boundingBox()));
  assert.ok(textBox && toggleBox && modelBox && optionsBox &&
    textBox.y + textBox.height <= toggleBox.y &&
    toggleBox.y + toggleBox.height <= modelBox.y && modelBox.y + modelBox.height <= optionsBox.y);
  await needsModel();
  await title.press('Enter');
  await needsModel();
  assert.deepEqual((await command({ op: 'list_cards' })).cards, []);

  await title.focus();
  const focused = locator => locator.evaluate(element => element === document.activeElement);
  for (const label of ['状态', '所属项目']) {
    await page.keyboard.press('Tab');
    assert.equal(await focused(dialog.getByRole('combobox', { name: label, exact: true })), true);
  }
  await page.keyboard.press('Tab');
  assert.equal(await focused(description), true);
  for (let index = 0; index < 5 && !(await focused(model)); index++) await page.keyboard.press('Tab');
  assert.equal(await focused(model), true, 'Tab reaches the required model selector');
  await page.keyboard.press('i');
  assert.equal(await model.inputValue(), 'interactive');
  await reason.waitFor({ state: 'hidden' });
  await footer.getByText('保存后先生成卡片内容，暂不启动对话。', { exact: true }).waitFor();
  assert.equal(await submit.isEnabled(), true);
  const disclosure = dialog.locator('summary').filter({ hasText: '更多卡片选项' });
  await page.keyboard.press('Tab');
  assert.equal(await focused(disclosure), true, 'Tab reaches the collapsed disclosure heading');
  await page.keyboard.press('Tab');
  assert.equal(await focused(footer.getByRole('checkbox', { name: '创建后继续添加', exact: true })), true,
    'Tab skips fields in the closed disclosure and reaches continue capture in the footer');
  await page.keyboard.press('Tab');
  assert.equal(await focused(footer.getByRole('button', { name: '取消', exact: true })), true,
    'Cancel follows continue capture in the footer');
  await page.keyboard.press('Tab');
  assert.equal(await focused(submit), true);
  await page.keyboard.press('Enter');
  await dialog.waitFor({ state: 'hidden' });

  const generatedTitle = 'Drafted with keyboard';
  const deadline = Date.now() + 5000;
  while (!requests.length && Date.now() < deadline) await delay(10);
  assert.ok(requests[0], 'The keyboard submission reaches the drafting model');
  finish(0, { text: JSON.stringify({ title: generatedTitle, description: 'Review the saved request.' }) });
  await page.getByRole('article', { name: generatedTitle, exact: true }).waitFor();
  assert.equal((await command({ op: 'list_cards' })).cards[0].title, generatedTitle);
});

test('the board keeps empty stages visible and counts only matching cards linked to executing conversations', async t => {
  const { page, browser, command } = await browserFixture(t);
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  const board = page.getByRole('region', { name: '看板状态列', exact: true });
  const previous = page.getByRole('button', { name: '向左查看更多状态列', exact: true });
  const next = page.getByRole('button', { name: '向右查看更多状态列', exact: true });
  await page.setViewportSize({ width: 1800, height: 900 });
  await board.getByRole('region', { name: '已阻塞，0 张卡片', exact: true }).waitFor();
  await page.waitForFunction(() => {
    const track = document.querySelector('[aria-label="看板状态列"]');
    return track.scrollWidth <= track.clientWidth;
  });
  await next.waitFor({ state: 'hidden' });
  await page.setViewportSize({ width: 390, height: 620 });
  await next.waitFor();
  await board.locator('[data-board-stage]').first().waitFor();
  assert.equal(await board.locator('[data-board-stage]').count(), 6);
  await page.setViewportSize({ width: 1280, height: 900 });

  const message = 'Link an executing conversation';
  const { task_id } = await command({ op: 'create', profile: 'interactive', message });
  const { task } = await command({ op: 'read', task_id });
  const nav = page.getByRole('navigation', { name: 'Task tree', exact: true });
  await nav.locator(`[data-task-id="${task_id}"]`).getByRole('button', { name: /^运行中 · /u }).waitFor();
  await page.getByRole('radio', { name: '关联任务执行中 · 0', exact: true }).waitFor();

  const title = 'Plan the release';
  const { card_id } = await command({ op: 'create_card', title });
  const card = board.getByRole('article', { name: title, exact: true });
  await card.waitFor();
  const tracks = await board.locator('[data-board-stage]').evaluateAll(stages =>
    stages.map(stage => ({ top: stage.getBoundingClientRect().top, bottom: stage.getBoundingClientRect().bottom })));
  assert.ok(tracks.length === 6 && tracks[0].bottom - tracks[0].top > 100
    && tracks.every(track => Math.abs(track.top - tracks[0].top) < 1 && Math.abs(track.bottom - tracks[0].bottom) < 1),
    'Empty stages have the same track extent as a populated neighbor');
  const review = board.getByRole('region', { name: '待审核，0 张卡片', exact: true });
  assert.equal(await review.evaluate(lane => getComputedStyle(lane).backgroundColor), 'rgba(0, 0, 0, 0)');
  await review.evaluate(lane => {
    window.laneDragFeedback = [];
    for (const event of ['dragover', 'drop']) lane.addEventListener(event, () => {
      const style = getComputedStyle(lane);
      window.laneDragFeedback.push({ event, highlight: style.boxShadow !== 'none' && style.backgroundColor !== 'rgba(0, 0, 0, 0)' });
    });
  });
  await card.locator('[data-card-grip]').dragTo(review, { targetPosition: { x: 30, y: 100 } });
  const moved = board.getByRole('region', { name: '待审核，1 张卡片', exact: true });
  await moved.getByRole('article', { name: title, exact: true }).waitFor();
  assert.ok(await page.evaluate(() => window.laneDragFeedback.some(item => item.highlight)),
    'A card dragged over an empty stage makes its drop destination visible');
  assert.equal(await moved.evaluate(lane => getComputedStyle(lane).boxShadow), 'none');
  await card.getByRole('button', { name: '卡片操作', exact: true }).click();
  await page.getByRole('dialog', { name: '卡片操作', exact: true })
    .getByRole('button', { name: '移动卡片', exact: true }).click();
  const move = page.getByRole('dialog', { name: '移动卡片', exact: true });
  await move.getByRole('button', { name: '移至待规划', exact: true }).click();
  await move.waitFor({ state: 'hidden' });
  await board.locator('[data-board-stage="backlog"]').getByRole('article', { name: title, exact: true }).waitFor();
  await card.getByRole('button', { name: '关联对话', exact: true }).click();
  const link = page.getByRole('dialog', { name: '关联对话', exact: true });
  const choice = link.getByRole('button', { name: `${task.title} · 预计进入 进行中`, exact: true });
  let competing = true;
  await page.route('**/api/browser/command', async route => {
    if (competing && route.request().postDataJSON()?.command?.op === 'link_card') {
      competing = false;
      const { revision } = await command({ op: 'read_card', card_id });
      await command({ op: 'update_card', card_id, revision,
        observed_at: String(Math.floor(Date.now() / 1000)), description: 'An update while the picker is open' });
    }
    await route.continue();
  });
  const rejected = page.waitForResponse(response => response.url().endsWith('/api/browser/command')
    && response.request().postDataJSON()?.command?.op === 'link_card');
  await choice.click();
  const { reply } = await (await rejected).json();
  assert.equal(reply.ok, false, JSON.stringify(reply));
  assert.equal(reply.error.code, 'card_conflict');
  const failure = link.getByRole('alert');
  await failure.waitFor();
  assert.equal(await failure.innerText(), '卡片已更新。请查看当前卡片后再操作。');
  await choice.click();
  await link.waitFor({ state: 'hidden' });

  await assertConversationActivity(card, '工作中');
  await card.getByRole('button', { name: '卡片操作', exact: true }).click();
  await page.getByRole('menu', { name: '卡片操作', exact: true })
    .getByRole('button', { name: '编辑卡片', exact: true }).click();
  const editor = page.getByRole('dialog', { name: '编辑卡片', exact: true });
  await editor.getByText('关联对话', { exact: true }).waitFor();
  await editor.getByText(task.title, { exact: true }).waitFor();
  await editor.getByRole('button', { name: '取消', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  const working = page.getByRole('radio', { name: '关联任务执行中 · 1', exact: true });
  await working.click();
  await board.locator('[data-board-stage="in_progress"]').getByRole('article', { name: title, exact: true }).waitFor();
  const search = page.getByRole('searchbox', { name: '搜索卡片', exact: true });
  await search.fill('different card title');
  await page.getByRole('radio', { name: '关联任务执行中', exact: true, checked: true }).waitFor();
  const noWorkingCards = page.getByRole('status').filter({ hasText: /^没有匹配的卡片。$/ });
  await noWorkingCards.waitFor();
  assert.equal(await board.locator('[data-board-stage]').count(), 0);
  await card.waitFor({ state: 'hidden' });
  await search.clear();
  await noWorkingCards.waitFor({ state: 'hidden' });
  await card.getByRole('button', { name: '打开对话', exact: true }).click();
  await page.getByRole('main').getByRole('article', { name: 'Message', exact: true })
    .getByText(message, { exact: true }).waitFor();

  // The card can still reference a conversation omitted by the current
  // observation. Keep the disabled link without a stale running label.
  const limitedObservation = await browser.newPage({ viewport: page.viewportSize() });
  limitedObservation.setDefaultTimeout(10000);
  await limitedObservation.route('**/api/browser/state', async route => {
    const response = await route.fetch();
    const snapshot = await response.json();
    snapshot.program.tasks = snapshot.program.tasks.filter(task => String(task.id) !== String(task_id));
    await route.fulfill({ response, json: snapshot });
  });
  await limitedObservation.goto(page.url());
  await limitedObservation.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  await limitedObservation.getByRole('radio', { name: '全部卡片', exact: true }).click();
  const observedCard = limitedObservation.getByRole('article', { name: title, exact: true });
  const unavailable = observedCard.getByRole('button', { name: '打开对话', exact: true });
  await unavailable.and(limitedObservation.locator('[aria-disabled="true"]')).waitFor();
  assert.equal(await unavailable.getAttribute('data-help'), '关联的对话不可用');
  assert.equal(await unavailable.getAttribute('title'), null);
  assert.equal(await observedCard.getByText('工作中', { exact: true }).count(), 0);
});

test('creating and editing a card distinguishes same-name projects by their identifiers', async t => {
  const { page, command } = await browserFixture(t);
  const project = 'Release planning project';
  const { project_id: otherProject } = await command({ op: 'create_project', name: project, workspace: { roots: [] } });
  const { project_id } = await command({ op: 'create_project', name: project, workspace: { roots: [] } });
  const selectedLabel = '#' + project_id + ' · ' + project;
  const otherLabel = '#' + otherProject + ' · ' + project;
  const title = 'Card linked to a project from the board';
  await page.getByRole('button', { name: '卡片看板', exact: true }).click();
  await page.getByRole('button', { name: '新建卡片', exact: true }).click();
  const capture = page.getByRole('dialog', { name: '新建卡片', exact: true });
  await capture.getByRole('textbox', { name: '标题', exact: true }).fill(title);
  await capture.getByText('更多卡片选项', { exact: true }).click();
  const projectChoice = dialog => dialog.getByRole('combobox', { name: '所属项目', exact: true });
  await projectChoice(capture).getByRole('option', { name: otherLabel, exact: true }).waitFor({ state: 'attached' });
  await projectChoice(capture).selectOption({ label: selectedLabel });
  const created = page.waitForResponse(response => response.url().endsWith('/api/browser/command')
    && response.request().postDataJSON()?.command?.op === 'create_card');
  await capture.getByRole('button', { name: '创建卡片', exact: true }).click();
  const { reply } = await (await created).json();
  assert.equal(reply.ok, true, JSON.stringify(reply));
  const { card_id } = reply.result;
  const card = await command({ op: 'read_card', card_id });
  assert.equal(card.project, String(project_id));
  await page.getByRole('button', { name: `打开 ${title}`, exact: true }).click();
  const details = page.getByRole('dialog', { name: '卡片详情', exact: true });
  await details.getByText(project, { exact: true }).waitFor();
  await details.getByRole('button', { name: '编辑卡片', exact: true }).click();
  const editor = page.getByRole('dialog', { name: '编辑卡片', exact: true });
  await editor.getByText('更多卡片选项', { exact: true }).click();
  const projectField = projectChoice(editor);
  await projectField.waitFor();
  assert.equal(await projectField.inputValue(), String(project_id));
  await projectField.getByRole('option', { name: selectedLabel, exact: true, selected: true }).waitFor({ state: 'attached' });
  await projectField.getByRole('option', { name: otherLabel, exact: true }).waitFor({ state: 'attached' });
  await projectField.selectOption({ label: '不关联项目' });
  await editor.getByRole('button', { name: '保存', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  assert.equal((await command({ op: 'read_card', card_id })).project, '');
});

test('adding an existing conversation to the board restores its defaults on cancel and never starts another conversation', async t => {
  const { page, command, running, requests, finish } = await browserFixture(t);
  const { project_id } = await command({ op: 'create_project', name: 'Release planning', workspace: { roots: [] } });
  const { task_id } = await command({ op: 'create', profile: 'interactive', message: 'Verify the release checklist',
    settings: { project_id } });
  const { task } = await command({ op: 'read', task_id });
  await page.getByRole('navigation', { name: 'Task tree', exact: true })
    .getByRole('button', { name: task.title, exact: true }).click();
  const main = page.getByRole('main');
  const actions = main.getByRole('button', { name: '对话操作', exact: true });
  const dialog = page.getByRole('dialog', { name: '添加到看板', exact: true });
  const titleField = dialog.getByRole('textbox', { name: '标题', exact: true });
  async function openCardEditor() {
    await actions.click();
    await page.getByRole('button', { name: '添加到看板', exact: true }).click();
  }
  await openCardEditor();
  await titleField.fill('Discard this draft title');
  await dialog.getByRole('button', { name: '取消', exact: true }).click();
  await dialog.waitFor({ state: 'hidden' });
  assert.deepEqual((await command({ op: 'list_cards' })).cards, []);
  await openCardEditor();
  assert.equal(await titleField.inputValue(), task.title);
  await dialog.getByText('关联对话', { exact: true }).waitFor();
  const destination = dialog.getByText('预计进入', { exact: true }).locator('..');
  await destination.getByText('进行中', { exact: true }).waitFor();
  await dialog.getByText('更多卡片选项', { exact: true }).click();
  assert.equal(await dialog.getByRole('combobox', { name: '所属项目', exact: true }).inputValue(), String(project_id));
  await destination.getByText('进行中', { exact: true }).waitFor();
  const deadline = Date.now() + 5000;
  while (!requests.length && Date.now() < deadline) await delay(10);
  assert.ok(requests[0], 'The source conversation must reach the fixture model');
  finish(0, { text: 'The release checklist is ready for review.' });
  await taskIdle(running.service, task_id);
  await destination.getByText('待审核', { exact: true }).waitFor();
  await dialog.getByText('对话当前未运行。', { exact: true }).waitFor();
  const title = 'Release checklist review';
  await titleField.fill(title);
  await dialog.getByRole('button', { name: '添加卡片', exact: true }).click();
  await dialog.waitFor({ state: 'hidden' });

  const { cards } = await command({ op: 'list_cards' });
  assert.equal(cards.length, 1);
  assert.equal(cards[0].task_id, task_id);
  assert.equal(cards[0].title, title);
  assert.equal(cards[0].project, String(project_id));
  assert.equal(cards[0].status, 'in_review');
  assert.deepEqual((await command({ op: 'list' })).tasks.map(value => value.id), [task_id]);

  const duplicate = await fetch(`${running.address}/api/commands`, {
    method: 'POST', headers: { authorization: `Bearer ${running.token}`, 'content-type': 'application/json' },
    body: JSON.stringify({ op: 'create_card', title: 'Duplicate card', task_id }),
  });
  const refused = await duplicate.json();
  assert.equal(refused.ok, false, JSON.stringify(refused));
  assert.equal(refused.error.code, 'conversation_already_linked');
  assert.deepEqual((await command({ op: 'list_cards' })).cards, cards);

  await page.keyboard.press('Escape');
  await actions.click();
  const linkedCard = page.getByRole('menu', { name: '对话操作', exact: true })
    .getByRole('button', { name: '打开关联卡片', exact: true });
  await linkedCard.waitFor();
  assert.equal(await linkedCard.locator('svg').count(), 1);
  await linkedCard.click();
  const details = page.getByRole('dialog', { name: '卡片详情', exact: true });
  await details.getByText(title, { exact: true }).waitFor();
  assert.equal(await page.getByRole('button', { name: '添加到看板', exact: true }).count(), 0);

  await page.keyboard.press('Escape');
  await page.keyboard.press('Escape');
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '卡片看板', exact: true }).click();
  const review = main.locator('[data-board-stage="in_review"]');
  const reviewCard = review.getByRole('article', { name: title, exact: true });
  const completed = reviewCard.getByText('对话已完成', { exact: true });
  await assertConversationActivity(reviewCard, '对话已完成');
  assert.ok(await completed.evaluate(status => {
    const action = status.closest('button');
    return action && parseFloat(getComputedStyle(status).fontSize) <= parseFloat(getComputedStyle(action).fontSize) &&
      getComputedStyle(status).color !== getComputedStyle(action).color;
  }), 'Linked conversation status has less visual emphasis than its open action');
  const heading = reviewCard.getByText(title, { exact: true });
  const reference = reviewCard.getByText(cards[0].identifier, { exact: true });
  const updated = reviewCard.getByText(/^(刚刚|\d+分钟前)$/u);
  const [headingBounds, referenceBounds, activityBounds, updateBounds] = await Promise.all(
    [heading, reference, completed, updated].map(element => element.boundingBox()));
  assert.ok(headingBounds && referenceBounds && activityBounds && updateBounds);
  assert.ok(headingBounds.y < referenceBounds.y && headingBounds.y < activityBounds.y,
    'The card title is above the secondary ID and the separate conversation status');
  assert.ok(Math.abs(referenceBounds.y - updateBounds.y) <= 1 && updateBounds.x > referenceBounds.x,
    'The card reference and update time share one metadata line');
  for (const absent of ['无', '未分配']) {
    assert.equal(await reviewCard.getByText(absent, { exact: true }).count(), 0);
  }
  await reviewCard.locator('[data-card-grip]').waitFor();
  await reviewCard.getByRole('button', { name: '卡片操作', exact: true }).waitFor();
  await reviewCard.getByRole('button', { name: '卡片操作', exact: true }).click();
  const cardActions = page.getByRole('menu', { name: '卡片操作', exact: true });
  await cardActions.getByRole('button', { name: '编辑卡片', exact: true }).waitFor();
  assert.equal(await cardActions.getByRole('button', { name: '启动对话', exact: true }).count(), 0);
  await page.keyboard.press('Escape');
  await cardActions.waitFor({ state: 'hidden' });
  const titleAction = reviewCard.getByRole('button', { name: `打开 ${title}`, exact: true });
  await titleAction.press('Enter');
  await details.getByText(title, { exact: true }).waitFor();
  await page.keyboard.press('Escape');
  await details.waitFor({ state: 'hidden' });
  assert.equal(await titleAction.evaluate(button => button === document.activeElement), true);
  await main.getByRole('button', { name: '新建卡片', exact: true }).click();
  const ordinary = page.getByRole('dialog', { name: '新建卡片', exact: true });
  const ordinaryTitle = ordinary.getByRole('textbox', { name: '标题', exact: true });
  assert.equal(await ordinaryTitle.inputValue(), '');
  await ordinaryTitle.fill('Independent plan');
  await ordinary.getByRole('button', { name: '创建卡片', exact: true }).click();
  await ordinary.waitFor({ state: 'hidden' });
  const listed = (await command({ op: 'list_cards' })).cards;
  assert.equal(listed.length, 2);
  assert.equal(listed.find(value => value.title === 'Independent plan').task_id, null);

  const { task_id: idle } = await command({ op: 'create_idle', profile: 'demo' });
  const idleTitle = 'Prepared conversation';
  await command({ op: 'create_card', title: idleTitle, task_id: idle, assignee: 'self', priority: 'high' });
  const idleCard = review.getByRole('article', { name: idleTitle, exact: true });
  await assertConversationActivity(idleCard, '对话已就绪');
  await idleCard.getByText('我', { exact: true }).waitFor();
  await idleCard.getByText('高', { exact: true }).waitFor();
  assert.equal(await idleCard.getByText('对话已完成', { exact: true }).count(), 0);
  await page.setViewportSize({ width: 390, height: 620 });
  await assertConversationActivity(reviewCard, '对话已完成');
});

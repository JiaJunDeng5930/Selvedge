import test from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';
import { taskIdle } from './support.mjs';

async function modelRequest(fixture, index) {
  const deadline = Date.now() + 10000;
  while (!fixture.requests[index] && Date.now() < deadline) await delay(20);
  assert.ok(fixture.requests[index], 'The conversation reaches the model');
  return fixture.requests[index];
}

async function conversationEntry(fixture, taskId) {
  const { task } = await fixture.command({ op: 'read', task_id: taskId });
  return fixture.page.getByRole('navigation', { name: 'Task tree', exact: true })
    .getByRole('button', { name: task.title, exact: true });
}

async function headingTextFits(heading) {
  return heading.evaluate(node => {
    const box = node.getBoundingClientRect();
    const range = document.createRange();
    range.selectNodeContents(node);
    return [...range.getClientRects()].every(line => line.right <= box.right + 1 && line.bottom <= box.bottom + 1);
  });
}

test('a large-type reply leaves space for the source message and keeps its controls reachable', { timeout: 15000 }, async t => {
  const title = '整理发布前检查清单及兼容性提醒';
  const fixture = await browserFixture(t, { taskTitle: () => title });
  const { page, command, profile, running } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: '发布前清单要核对哪些事项？' });
  await modelRequest(fixture, 0);
  fixture.finish(0, { text: [
    '# 发布前核对', '', '| 阶段 | 状态 |', '| --- | --- |',
    '| 产品走查 | 待执行 |', '| 复查 | 完成后再归档 |', '',
    '1. 检查交付安排并通知工作时间。', '', '2. 记录需要同事决定的问题。',
    ...Array.from({ length: 10 }, (_, index) => `\n检查项 ${index + 1} 的界面与兼容性。`),
  ].join('\n') });
  await taskIdle(running.service, task_id);
  await (await conversationEntry(fixture, task_id)).click();
  await page.getByText('发布前核对', { exact: true }).waitFor();
  await page.setViewportSize({ width: 420, height: 720 });
  const replyCells = page.getByRole('cell', { name: '产品走查', exact: true });
  const originalCell = await replyCells.elementHandle();
  const initialCellFont = await originalCell.evaluate(node => parseFloat(getComputedStyle(node).fontSize));
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await page.waitForFunction(({ cell, fontSize }) =>
    cell.isConnected && parseFloat(getComputedStyle(cell).fontSize) === fontSize,
  { cell: originalCell, fontSize: initialCellFont * 2 });
  assert.equal(await originalCell.evaluate(node => {
    const range = document.createRange();
    range.selectNodeContents(node);
    return range.getClientRects().length;
  }), 1, 'The compact table fits a short stage label on one line');
  const composer = page.getByRole('combobox', { name: 'Message', exact: true });
  const reply = '我会先确认发布前清单中的消息权限，再写下一句后续处理和需要同事确认的事项。';
  await composer.fill(reply);
  assert.equal(await composer.inputValue(), reply);
  const compactHeight = await composer.evaluate(input => {
    const dock = input.closest('[data-composer-dock]').getBoundingClientRect();
    const reader = input.closest('main').querySelector('[data-reading-root]').getBoundingClientRect();
    const style = getComputedStyle(input);
    const lines = (input.clientHeight - parseFloat(style.paddingBlockStart)
      - parseFloat(style.paddingBlockEnd)) / parseFloat(style.lineHeight);
    const heading = input.closest('main').querySelector('[data-workspace-heading]');
    const view = input.closest('[data-view]');
    return { height: input.clientHeight, reader: reader.height, dock: dock.height, lines,
      heading: heading.getBoundingClientRect().height, gap: getComputedStyle(view).rowGap };
  });
  assert.ok(compactHeight.reader > compactHeight.dock, JSON.stringify(compactHeight));
  assert.ok(Math.abs(compactHeight.lines - 2) < 0.06, 'The compact draft displays two complete lines');
  const composerId = await composer.getAttribute('id');
  await page.waitForFunction(id => {
    const input = document.getElementById(id);
    const lineHeight = parseFloat(getComputedStyle(input).lineHeight);
    return input.scrollTop > 0 && Math.abs(input.scrollTop / lineHeight - Math.round(input.scrollTop / lineHeight)) < 0.04;
  }, composerId);
  for (let line = 0; line < 5; line++) await composer.press('ArrowUp');
  await page.waitForFunction(id => document.getElementById(id).scrollTop <= 1, composerId);
  const tools = page.locator('[data-semantic-key="composer/tools"]');
  for (const identity of ['permissions', 'model', 'delivery']) {
    const button = tools.locator(`button[data-semantic-key="composer/${identity}"]`);
    const value = button.locator('[data-summary-role="principal"]');
    await value.waitFor();
    assert.ok(await value.evaluate(label => label.scrollWidth <= label.clientWidth + 1));
    assert.notEqual(await button.evaluate(node => getComputedStyle(node).boxShadow), 'none');
    await button.click();
    const menu = page.locator('dialog[data-composer-menu]');
    await menu.getByRole('menu').waitFor();
    await page.mouse.click(3, 3);
    await menu.waitFor({ state: 'hidden' });
  }
  await tools.getByText('正常发送', { exact: true }).waitFor();
  await page.getByText('展开草稿', { exact: true }).click();
  const expand = page.getByRole('switch', { name: '展开草稿', exact: true });
  assert.equal(await expand.isChecked(), true);
  assert.ok(await composer.evaluate(input => input.clientHeight > 170 && input.scrollHeight <= input.clientHeight + 1));
  assert.equal(await composer.inputValue(), reply);
  await page.getByText('收起草稿', { exact: true }).click();
  assert.equal(await expand.isChecked(), false);
  assert.equal(await composer.evaluate(input => input.clientHeight), compactHeight.height);
  const send = page.getByRole('button', { name: '发送', exact: true });
  assert.ok(await send.evaluate(button => {
    const rect = button.getBoundingClientRect();
    return button.contains(document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2));
  }));
  const reading = page.locator('[data-reading-root]');
  await reading.getByText('检查项 10 的界面与兼容性。', { exact: true }).waitFor();
  const atTail = await reading.evaluate(node => {
    node.scrollTop = node.scrollHeight;
    return node.scrollTop;
  });
  const readerAtEnd = await reading.boundingBox();
  await reading.hover({ position: { x: 20, y: 30 } });
  await page.mouse.wheel(0, -Math.min(180, atTail));
  await page.waitForFunction(previous => document.querySelector('[data-reading-root]').scrollTop < previous - 40, atTail);
  const latest = page.getByRole('button', { name: '返回最新消息', exact: true });
  await latest.waitFor();
  const latestBounds = await latest.boundingBox();
  assert.ok(latestBounds && readerAtEnd.x + readerAtEnd.width <= latestBounds.x,
    'The button leaves the entire reading column uncovered');
  assert.deepEqual(await reading.boundingBox(), readerAtEnd, 'Showing the button keeps the reading area fixed');
  await latest.click();
  await latest.waitFor({ state: 'hidden' });
  assert.equal(await composer.inputValue(), reply);

  const heading = page.getByRole('main').getByRole('heading', { name: title, exact: true });
  assert.equal(await headingTextFits(heading), true);
  const trigger = page.getByRole('button', { name: '任务详情', exact: true });
  await trigger.press('Enter');
  const details = page.getByRole('dialog', { name: '任务详情', exact: true });
  await details.getByText(title, { exact: true }).waitFor();
  await details.getByRole('button', { name: '关闭任务详情', exact: true }).focus();
  await page.keyboard.press('Escape');
  await details.waitFor({ state: 'hidden' });
  await trigger.and(page.locator(':focus')).waitFor();
  await trigger.click();
  await details.waitFor();
  await page.keyboard.press('Escape');
  await details.waitFor({ state: 'hidden' });
  await trigger.and(page.locator(':focus')).waitFor();
  const actions = page.getByRole('button', { name: '对话操作', exact: true });
  await page.keyboard.press('Tab');
  await actions.and(page.locator(':focus')).waitFor();
  const tooltipDisplay = control => control.evaluate(button => getComputedStyle(button, '::after').display);
  assert.ok(await trigger.evaluate(button => button.matches(':hover')));
  assert.equal(await tooltipDisplay(trigger), 'none');
  assert.equal(await tooltipDisplay(actions), 'block');
  await page.mouse.move(5, 500);
  await trigger.hover();
  assert.equal(await tooltipDisplay(trigger), 'block');
  assert.equal(await tooltipDisplay(actions), 'none');
  await page.mouse.move(5, 500);
  assert.equal(await tooltipDisplay(actions), 'block');
  await trigger.click();
  await details.waitFor();
  await page.keyboard.press('Escape');
  await details.waitFor({ state: 'hidden' });
  await trigger.and(page.locator(':focus')).waitFor();
  await trigger.hover();
  assert.ok(await trigger.evaluate(button => button.matches(':hover')));
  await composer.press('End');
  await composer.press('!');
  assert.equal(await tooltipDisplay(trigger), 'none');
  await composer.press('Backspace');
  assert.equal(await composer.inputValue(), reply);
});

test('opening conversation details preserves the desktop reading position and composer', async t => {
  const title = '准备展台事项 VPSUXBE8LIVEFLIGHT';
  const fixture = await browserFixture(t, { taskTitle: () => title });
  const { page, command, profile, running } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: 'Inspect reading space.' });
  await modelRequest(fixture, 0);
  const columns = Array.from({ length: 36 }, (_, index) => 'Check ' + (index + 1));
  const matrix = [columns, columns.map(() => '---'), columns.map(() => 'Pass')]
    .map(row => '| ' + row.join(' | ') + ' |');
  fixture.finish(0, { text: [
    '| Item | Description |', '| --- | --- |',
    '| First | ' + 'a wide table value '.repeat(10) + ' |', '',
    '```text', 'A code value '.repeat(12), '```', '',
    ...Array.from({ length: 24 }, (_, index) => 'Reading paragraph ' + index + '.\n'),
    ...matrix,
  ].join('\n') });
  await taskIdle(running.service, task_id);
  await (await conversationEntry(fixture, task_id)).click();

  const reading = page.locator('[data-reading-root]');
  const wideTable = reading.locator('.table-scroll')
    .filter({ has: page.getByRole('columnheader', { name: 'Check 36', exact: true }) });
  await wideTable.waitFor();
  assert.ok(await wideTable.evaluate(table => {
    table.scrollLeft = table.scrollWidth;
    return table.scrollLeft > 0 && table.closest('[data-reading-root]').scrollLeft === 0;
  }), 'A wide table scrolls horizontally inside the reading region');
  const measure = () => reading.evaluate(root => {
    const bounds = root.getBoundingClientRect();
    const view = root.closest('[data-view]');
    const blocks = [...root.querySelectorAll('.table-scroll, .code-block')];
    return { bounds: bounds.toJSON(),
      gutter: Math.min(...blocks.map(block => bounds.right - block.getBoundingClientRect().right)),
      scrolls: root.scrollHeight > root.clientHeight,
      viewOverflow: view.scrollWidth > view.clientWidth,
      viewportWidth: innerWidth };
  });
  const assertDesktopGutter = geometry => {
    assert.ok(geometry.scrolls && geometry.gutter >= 40 &&
      !geometry.viewOverflow && geometry.bounds.right <= geometry.viewportWidth,
      'The native scrollbar is outside the reading measure and inside the conversation viewport');
  };
  const composer = page.getByRole('combobox', { name: 'Message', exact: true });
  const readingPosition = () => reading.evaluate(root => {
    const { x, width } = root.getBoundingClientRect();
    return { x, width, scrollTop: root.scrollTop };
  });
  await page.waitForFunction(() => document.querySelector('[data-reading-root]')?.scrollTop > 200);
  const tail = await readingPosition();
  const dockAtTail = await composer.boundingBox();
  const readingAtTail = await reading.boundingBox();
  await reading.hover({ position: { x: 4, y: 100 } });
  await page.mouse.wheel(0, -160);
  const latest = page.getByRole('button', { name: '返回最新消息', exact: true });
  await latest.waitFor();
  const [latestBounds, readingBounds, dockBounds] = await Promise.all([
    latest.boundingBox(), reading.boundingBox(), composer.boundingBox(),
  ]);
  assert.ok(latestBounds.x >= readingBounds.x + readingBounds.width &&
    latestBounds.y >= readingBounds.y && latestBounds.y + latestBounds.height <= readingBounds.y + readingBounds.height,
  'The return button has its own space outside the reading column');
  assert.deepEqual(readingBounds, readingAtTail, 'Showing the return button preserves reading height');
  assert.deepEqual(dockBounds, dockAtTail, 'Showing the return button preserves the composer position');
  await page.waitForFunction(last => {
    const top = document.querySelector('[data-reading-root]')?.scrollTop;
    return top > 0 && top < last - 100;
  }, tail.scrollTop);
  const before = await readingPosition();
  assert.ok(before.scrollTop > 0, 'Open details while reading in the middle of a conversation');
  const composerBefore = await composer.boundingBox();
  assertDesktopGutter(await measure());

  const toggle = page.getByRole('button', { name: '任务详情', exact: true });
  await toggle.press('Enter');
  const details = page.getByRole('complementary', { name: '任务详情', exact: true });
  await details.getByRole('heading', { name: '运行信息', exact: true }).waitFor();
  await page.waitForFunction(() => document.activeElement?.textContent === '任务详情' &&
    document.activeElement?.matches('[data-semantic-key="task-details"] [data-semantic-key="heading"]'));
  const bounds = await details.boundingBox();
  assert.ok(bounds.width > 210 && bounds.width <= 270, 'Short metadata uses a compact desktop panel');
  assert.ok(bounds.x >= 0 && bounds.x + bounds.width <= 1280 &&
    bounds.y >= 0 && bounds.y + bounds.height <= 900, 'The details panel fits within the viewport');
  assert.deepEqual(await readingPosition(), before);
  const composerWithDetails = await composer.boundingBox();
  assert.equal(composerWithDetails.x, composerBefore.x);
  assert.equal(composerWithDetails.width, composerBefore.width);
  assertDesktopGutter(await measure());

  await page.keyboard.press('Tab');
  await page.waitForFunction(() => document.activeElement?.getAttribute('aria-label') === '关闭任务详情');
  await page.keyboard.press('Enter');
  await details.waitFor({ state: 'hidden' });
  await page.waitForFunction(() => document.activeElement?.matches('[data-semantic-key="details"]'));
  assert.deepEqual(await readingPosition(), before);
  await reading.press('PageUp');
  await page.waitForFunction(previous => {
    const root = document.querySelector('[data-reading-root]');
    return document.activeElement === root && root.scrollTop < previous;
  }, before.scrollTop);
  await toggle.press('Enter');
  await page.setViewportSize({ width: 1280, height: 360 });
  const short = await details.boundingBox();
  assert.ok(short.y >= 0 && short.y + short.height <= 360, 'Details fit a short desktop window');

  await page.setViewportSize({ width: 390, height: 730 });
  const compactDetails = page.getByRole('dialog', { name: '任务详情', exact: true });
  await compactDetails.getByRole('heading', { name: '运行信息', exact: true }).waitFor();
  const compactBounds = await compactDetails.boundingBox();
  assert.ok(compactBounds.x >= 0 && compactBounds.x + compactBounds.width <= 390);
  await compactDetails.getByRole('button', { name: '关闭任务详情', exact: true }).press('Enter');
  await compactDetails.waitFor({ state: 'hidden' });
  const compact = await measure();
  assert.ok(compact.scrolls && compact.bounds.right <= 390 && compact.gutter >= 6 && compact.gutter < 20 &&
    !compact.viewOverflow,
    'A compact conversation preserves a reading edge and uses the available width');

  await page.setViewportSize({ width: 900, height: 730 });
  assertDesktopGutter(await measure());
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  const heading = page.getByRole('main').getByRole('heading', { name: title, exact: true });
  await page.waitForFunction(id => {
    const node = document.getElementById(id);
    return node?.closest('[data-workspace-heading]').getBoundingClientRect().width >= 350;
  }, await heading.getAttribute('id'));
  assert.ok(await heading.evaluate(node => {
    const text = node.querySelector('[data-single-line-content]').firstChild;
    const range = document.createRange();
    range.setStart(text, text.textContent.indexOf('VPSUXBE8LIVEFLIGHT'));
    range.setEnd(text, text.length);
    const fragments = [...range.getClientRects()].filter(rect => rect.width > 0);
    return fragments.length === 1 && fragments[0].right <= node.getBoundingClientRect().right + 1;
  }), 'A completed conversation keeps the whole identifier on one line in its heading');
});

test('reading follows new output after the reader scrolls back to the bottom', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile, running } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: 'Give me a long first reply.' });
  await modelRequest(fixture, 0);
  fixture.finish(0, { text: Array.from({ length: 30 }, (_, index) => `Paragraph ${index + 1} of the first reply.`).join('\n\n') });
  await taskIdle(running.service, task_id);
  await (await conversationEntry(fixture, task_id)).click();

  const reading = page.getByRole('region', { name: 'Conversation', exact: true });
  const atBottom = () => page.waitForFunction(() => {
    const node = document.querySelector('[data-reading-root]');
    return node.scrollHeight - node.clientHeight - node.scrollTop <= 2;
  }, undefined, { timeout: 3000 });
  await reading.getByText('Paragraph 30 of the first reply.', { exact: true }).waitFor();
  await atBottom();
  await reading.press('Home');
  await page.getByRole('button', { name: '返回最新消息', exact: true }).waitFor();
  await page.waitForFunction(() => document.querySelector('[data-reading-root]').scrollTop <= 2);
  await reading.hover();
  await page.mouse.wheel(0, await reading.evaluate(node => node.scrollHeight));
  await atBottom();
  await reading.press('End');

  await command({ op: 'send', task_id, message: 'Keep reading the latest output.' });
  await modelRequest(fixture, 1);
  await page.getByRole('main').getByRole('status').filter({ hasText: /^执行中$/u }).waitFor();
  const lines = Array.from({ length: 18 }, (_, index) => `Fresh output ${index + 1}.`);
  fixture.emit(1, `${lines.join('\n\n')}\n\n`);
  await reading.getByText(lines.at(-1), { exact: true }).waitFor();
  await atBottom();
  fixture.finish(1, { text: `${lines.join('\n\n')}\n\nAll the new output is visible.` });
  await reading.getByText('All the new output is visible.', { exact: true }).waitFor();
  await page.getByRole('main').getByRole('status').filter({ hasText: /^执行中$/u })
    .waitFor({ state: 'hidden' });
  await atBottom();
});

test('a burst of streamed fragments displays every paragraph before the reply completes', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile, running } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: 'Stream the review notes.' });
  await modelRequest(fixture, 0);
  await (await conversationEntry(fixture, task_id)).click();

  const reading = page.getByRole('region', { name: 'Conversation', exact: true });
  fixture.emit(0, 'Review begins.\n\n');
  await reading.getByText('Review begins.', { exact: true }).waitFor();
  const paragraphs = Array.from({ length: 64 }, (_, index) => `Review ${index + 1} includes 六和🌱.`);
  const response = fixture.requests[0].response;
  response.cork();
  try {
    for (const paragraph of paragraphs) {
      const [start, ending] = paragraph.split(' includes ');
      fixture.emit(0, `${start} **includes`);
      fixture.emit(0, `** ${ending}\n\n`);
    }
    fixture.emit(0, 'Review ends.\n\n');
  } finally { response.uncork(); }

  const text = async () => (await reading.locator('p').allTextContents()).filter(value => /^Review \d/.test(value));
  await reading.getByText('Review ends.', { exact: true }).waitFor();
  assert.deepEqual(await text(), paragraphs);
  fixture.finish(0);
  await taskIdle(running.service, task_id);
  await reading.getByText('Review ends.', { exact: true }).waitFor();
  assert.deepEqual(await text(), paragraphs);
});

test('a small wheel movement from the latest reply keeps the reader near the latest processing card', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile, running } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: 'Run the first check.', settings: {
    approval: { mode: 'full-access' },
  } });
  const reply = turn => Array.from({ length: 18 }, (_, index) =>
    `Check ${turn}, paragraph ${index + 1}.`).join('\n\n');
  for (const turn of [1, 2]) {
    if (turn === 2) await command({ op: 'send', task_id, message: 'Run the second check.' });
    const index = 2 * (turn - 1);
    await modelRequest(fixture, index);
    fixture.finish(index, { output: [{
      type: 'function_call', call_id: `check-${turn}`, name: 'bash',
      arguments: JSON.stringify({ command: `printf 'check ${turn}'` }),
    }] });
    await modelRequest(fixture, index + 1);
    fixture.finish(index + 1, { text: reply(turn) });
    await taskIdle(running.service, task_id);
  }
  await (await conversationEntry(fixture, task_id)).click();
  const reading = page.getByRole('region', { name: 'Conversation', exact: true });
  await reading.getByText('Check 2, paragraph 18.', { exact: true }).waitFor();
  const secondProcess = reading.getByRole('button', { name: '处理完成', exact: true }).nth(1);
  const viewport = page.viewportSize();
  const wheelDistance = 40;
  // Put the top edge of the viewport inside the second card after one wheel step.
  const heightChange = await secondProcess.evaluate((button, distance) => {
    const root = button.closest('[data-reading-root]');
    return root.scrollHeight - root.clientHeight - root.scrollTop
      + root.getBoundingClientRect().top - button.getBoundingClientRect().top - distance - 16;
  }, wheelDistance);
  await page.setViewportSize({ ...viewport, height: viewport.height + Math.round(heightChange) });
  await page.waitForFunction(() => {
    const root = document.querySelector('[data-reading-root]');
    return root.scrollHeight - root.clientHeight - root.scrollTop <= 2;
  });
  await reading.hover({ position: { x: 5, y: 120 } });
  const before = await reading.evaluate(root => root.scrollTop);
  await page.mouse.wheel(0, -wheelDistance);
  await page.getByRole('button', { name: '返回最新消息', exact: true }).waitFor();
  const after = await reading.evaluate(async root => {
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    return root.scrollTop;
  });
  assert.ok(Math.abs(before - after - wheelDistance) <= 2, `Reader moved from ${before} to ${after}`);
});

test('expanding recent tool output keeps the reader at the end and scrolls independently', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile, running } = fixture;
  await page.emulateMedia({ reducedMotion: 'no-preference' });
  const { task_id } = await command({ op: 'create', profile, message: 'Produce scrollable command output.', settings: {
    approval: { mode: 'full-access' },
  } });
  await modelRequest(fixture, 0);
  fixture.finish(0, { text: Array.from({ length: 30 }, (_, index) => `Earlier paragraph ${index + 1}.`).join('\n\n') });
  await taskIdle(running.service, task_id);
  await command({ op: 'send', task_id, message: 'Now run the command.' });
  await modelRequest(fixture, 1);
  fixture.finish(1, { output: [{
    type: 'function_call', call_id: 'scrollable-command', name: 'bash',
    arguments: JSON.stringify({ command: "for i in $(seq 1 32); do printf '%s\\n' \"line $i\"; done" }),
  }] });
  await modelRequest(fixture, 2);
  fixture.finish(2, { text: 'The command has finished.' });
  await taskIdle(running.service, task_id);
  await (await conversationEntry(fixture, task_id)).click();

  const reading = page.locator('[data-reading-root]');
  const atBottom = () => reading.evaluate(node => node.scrollHeight - node.clientHeight - node.scrollTop <= 2);
  await reading.getByText('The command has finished.', { exact: true }).waitFor();
  assert.equal(await atBottom(), true);
  await reading.getByRole('button', { name: '处理完成', exact: true }).click();
  await reading.locator('[data-tool-call-toggle]').click();
  const stdout = reading.locator('[data-tool-output]');
  await stdout.waitFor();
  await stdout.evaluate(async node => {
    await new Promise(resolve => requestAnimationFrame(resolve));
    const process = node.closest('[data-task-process]');
    const transitions = process.getAnimations({ subtree: true })
      .filter(animation => animation.effect.getComputedTiming().endTime !== Infinity);
    await Promise.allSettled(transitions.map(animation => animation.finished));
  });
  assert.equal(await atBottom(), true);

  await stdout.hover();
  await page.mouse.wheel(0, 80);
  await page.waitForFunction(() => document.querySelector('[data-tool-output]').scrollTop > 0);
  await stdout.press('PageUp');
  const latest = page.getByRole('button', { name: '返回最新消息', exact: true });
  assert.equal(await latest.count(), 0);
  assert.equal(await atBottom(), true);
});

test('opening a tool stack keeps its arrow at the same right inset', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile, running } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: 'Review the task twice.' });
  await modelRequest(fixture, 0);
  fixture.finish(0, { output: ['first-review', 'second-review'].map(call_id => ({
    type: 'function_call', call_id, name: 'read_task', arguments: JSON.stringify({ task_id }),
  })) });
  await modelRequest(fixture, 1);
  fixture.finish(1, { text: 'Review complete.' });
  const { messages } = await taskIdle(running.service, task_id);
  const firstCall = messages.findIndex(item => item.role === 'function_call' && item.content.id === 'first-review');
  const secondCall = messages.findIndex(item => item.role === 'function_call' && item.content.id === 'second-review');
  assert.ok(firstCall >= 0 && secondCall > firstCall);
  for (const position of [firstCall, secondCall]) {
    const query = new URLSearchParams({ history: task_id, after: position, limit: 1,
      window_start: position, window_limit: 1 });
    const response = await fetch(`${running.address}/api/browser/state?${query}`,
      { headers: { authorization: `Bearer ${running.token}` } });
    assert.equal(response.status, 200);
    const { history_evidence: evidence } = await response.json();
    const [group] = evidence.primary_groups.groups;
    assert.equal(evidence.rows[0].group, firstCall, 'Each range uses the same group disclosure identity');
    assert.equal(group.tool_count, 2, 'The group count includes calls outside the selected range');
    assert.equal(group.group_head, secondCall, 'The collapsed group previews the latest invocation');
  }
  await (await conversationEntry(fixture, task_id)).click();

  const reading = page.locator('[data-reading-root]');
  await reading.locator('[data-task-process-toggle]').click();
  const stack = reading.locator('[data-tool-group-toggle]');
  const currentFace = stack.locator('[data-task-history-face]:not([data-task-history-departure])');
  const arrowInset = () => currentFace.locator('[data-task-history-chevron]').evaluate(arrow => {
    const bounds = arrow.getBoundingClientRect();
    return arrow.closest('button').getBoundingClientRect().right - bounds.left - bounds.width / 2;
  });
  const before = await arrowInset();
  await stack.click();
  await stack.getByText('2 次工具调用', { exact: true }).waitFor();
  const after = await arrowInset();
  assert.ok(Math.abs(after - before) < 1, `The arrow's right inset changed from ${before} to ${after}px`);
  await stack.click();
  await stack.and(reading.locator('[aria-expanded="false"]')).waitFor();
  assert.ok(Math.abs(await arrowInset() - before) < 1);
});

test('conversation rows keep one resting dot and identify execution that needs attention', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile, running } = fixture;
  const { task_id: idle } = await command({ op: 'create_idle', profile: 'demo' });
  const idleEntry = await conversationEntry(fixture, idle);
  await idleEntry.waitFor();
  const title = await idleEntry.getAttribute('aria-label');
  assert.equal(await idleEntry.evaluate(button => {
    const marker = button.querySelector('[data-task-marker]');
    return !!marker && getComputedStyle(marker, '::after').content === '""';
  }), true, 'The resting row includes its tree marker in the open target');
  assert.equal(await idleEntry.locator('[data-navigation-slot="status"]').count(), 0,
    'The ordinary conversation needs no second dot');
  await idleEntry.locator('[data-task-marker]').click();
  await page.getByRole('combobox', { name: 'Message', exact: true }).waitFor();
  await page.setViewportSize({ width: 390, height: 740 });
  await page.getByRole('button', { name: '打开对话列表', exact: true }).click();
  const drawer = page.getByRole('dialog', { name: '对话', exact: true });
  await drawer.getByRole('button', { name: title, exact: true }).locator('[data-task-marker]').click();
  await drawer.waitFor({ state: 'hidden' });
  await page.setViewportSize({ width: 1280, height: 900 });

  async function assertNotice(entry, caption) {
    const row = entry.locator('xpath=..');
    const notice = row.getByRole('button', { name: new RegExp('^' + caption + ' · ') });
    await notice.waitFor();
    assert.equal(await notice.locator('svg').count(), 1);
    assert.equal(await notice.getAttribute('data-help'), caption + ' · 查看操作');
    return notice;
  }

  const { task_id: runningTask } = await command({ op: 'create', profile, message: 'Hold this response open.' });
  const pending = await modelRequest(fixture, 0);
  const activeEntry = await conversationEntry(fixture, runningTask);
  await assertNotice(activeEntry, '运行中');
  pending.response.end('data: {"type":"response.failed","response":{"status":"failed"}}\n\n');
  await taskIdle(running.service, runningTask);
  await assertNotice(activeEntry, '执行出错');
  await activeEntry.click();
  const activity = page.getByRole('main').locator('section[data-expanded]').filter({
    has: page.getByRole('button', { name: '执行错误', exact: true }),
  });
  const disclosure = activity.getByRole('button', { name: '执行错误', exact: true });
  await disclosure.waitFor();
  if (await activity.getAttribute('data-expanded') === 'false') await disclosure.click();
  await activity.getByText('模型未能完成回复。请重试。如果只有带图的消息失败，请另存并重新上传图片。', { exact: true }).waitFor();
  assert.equal(await activity.getByText('执行错误', { exact: true }).count(), 1);

  const { task_id: approvalTask } = await command({ op: 'create', profile, message: 'Wait for approval.',
    settings: { approval: { mode: 'ask-for-approval' } } });
  const review = await modelRequest(fixture, 1);
  fixture.finish(review.index, { output: [{ type: 'function_call', call_id: 'request-review',
    name: 'bash', arguments: JSON.stringify({ command: 'printf "review"', sandbox_permissions: 'require_escalated',
      justification: 'Verify that a pending approval is visible.' }) }] });
  await assertNotice(await conversationEntry(fixture, approvalTask), '等待审批');
});

test('the status menu resumes a paused conversation and its archive restores the original conversation', async t => {
  const title = '准备 VPSUX10BLIVEFLIGHT 排练事项';
  const fixture = await browserFixture(t, { taskTitle: () => title });
  const { page, command, profile } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: 'Keep this discussion available.' });
  const pending = await modelRequest(fixture, 0);
  const entry = await conversationEntry(fixture, task_id);
  await entry.click();
  const main = page.getByRole('main');
  const running = main.getByRole('status').filter({ hasText: /^执行中$/u });
  await running.waitFor();
  await main.getByRole('button', { name: '停止当前执行', exact: true }).waitFor();
  const paused = main.getByRole('status').filter({ hasText: /^已暂停$/u });
  await command({ op: 'freeze', task_id });
  await paused.waitFor();
  await running.waitFor({ state: 'hidden' });
  const status = entry.locator('xpath=..').getByRole('button', { name: '已暂停 · 查看操作', exact: true });
  await status.hover();
  assert.equal(await status.getAttribute('data-help'), '已暂停 · 查看操作');
  await status.click();
  const actions = page.getByRole('menu', { name: '对话操作', exact: true });
  assert.deepEqual(await actions.getByRole('button').evaluateAll(buttons => buttons.map(button => button.getAttribute('aria-label'))),
    ['恢复对话', '归档对话']);
  await actions.getByRole('button', { name: /恢复/u }).click();
  await status.waitFor({ state: 'hidden' });
  await paused.waitFor({ state: 'hidden' });
  fixture.finish(pending.index, { text: 'This reply is preserved in the archive.' });
  await taskIdle(fixture.running.service, task_id);
  await command({ op: 'archive', task_id });
  await entry.waitFor({ state: 'hidden' });
  await page.getByRole('button', { name: '设置', exact: true }).click();
  const settings = page.getByRole('dialog', { name: '设置', exact: true });
  await settings.getByRole('radio', { name: '已归档会话', exact: true }).click();
  const search = settings.getByRole('searchbox', { name: '按标题搜索已归档会话', exact: true });
  await search.fill('没有匹配的词');
  await settings.getByText('没有匹配该标题的已归档会话。', { exact: true }).waitFor();
  await search.fill(title);
  await settings.getByRole('button', { name: title, exact: true }).click();
  await settings.waitFor({ state: 'hidden' });
  await main.getByText('This reply is preserved in the archive.', { exact: true }).waitFor();
  assert.equal(await main.getByRole('combobox', { name: 'Message', exact: true }).count(), 0);
  await main.getByRole('button', { name: '返回已归档会话', exact: true }).click();
  assert.equal(await search.inputValue(), title);
  await settings.getByRole('button', { name: title, exact: true }).click();
  await settings.waitFor({ state: 'hidden' });
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await main.getByRole('button', { name: '恢复到工作区', exact: true }).click();
  await main.locator(`[data-view="main-task/${task_id}"]`).waitFor();
  await main.getByText('This reply is preserved in the archive.', { exact: true }).waitFor();
  const composer = main.getByRole('combobox', { name: 'Message', exact: true });
  await composer.waitFor();
  assert.equal(fixture.requests.length, 1, 'Restoring a conversation alone starts no inference');
  const submitted = Promise.withResolvers();
  const release = Promise.withResolvers();
  t.after(() => release.resolve());
  await page.route('**/api/browser/command', async route => {
    if (route.request().postDataJSON()?.command?.op === 'send') {
      submitted.resolve();
      await release.promise;
    }
    return route.continue();
  });
  const headingStatus = main.locator('[data-page-region="task-actions"] [data-semantic-key="run-status"]');
  await headingStatus.filter({ hasText: /^已停止$/u }).waitFor();
  const restoredTitle = main.getByRole('heading', { name: title, exact: true });
  assert.equal(await headingTextFits(restoredTitle), true);
  const titleAtLargeType = () => restoredTitle.evaluate(node => {
    const style = getComputedStyle(node);
    return [style.fontSize, style.lineHeight];
  });
  assert.deepEqual(await titleAtLargeType(), ['28px', '40px']);
  const [titleBox, statusBox] = await Promise.all([restoredTitle.boundingBox(), headingStatus.boundingBox()]);
  assert.ok(titleBox.width > 320 && statusBox.y >= titleBox.y + titleBox.height,
    'The restored title has the full compact row above its status and actions');
  const fork = main.getByRole('button', { name: '创建对话分支', exact: true });
  const forkEditor = page.getByRole('dialog', { name: '创建对话分支', exact: true });
  const createFork = forkEditor.getByRole('button', { name: '创建分支', exact: true });
  await fork.click();
  await forkEditor.getByText('原对话已停止。关闭此窗口，在原对话中发送一条消息以继续。等回复完成后，即可创建分支。',
    { exact: true }).waitFor();
  assert.equal(await createFork.isDisabled(), true);
  await forkEditor.getByRole('button', { name: '取消', exact: true }).click();
  await composer.fill('Continue from the same conversation.');
  const send = main.getByRole('button', { name: '发送', exact: true });
  await send.click();
  await submitted.promise;
  await headingStatus.filter({ hasText: /^正在提交消息…$/u }).waitFor();
  assert.deepEqual(await titleAtLargeType(), ['28px', '40px']);
  release.resolve();
  const followup = await modelRequest(fixture, 1);
  assert.match(JSON.stringify(followup.input), /This reply is preserved in the archive/u);
  fixture.finish(followup.index, { text: 'Continued in the original conversation.' });
  await main.getByText('Continued in the original conversation.', { exact: true }).waitFor();
  await taskIdle(fixture.running.service, task_id);
  assert.deepEqual(await titleAtLargeType(), ['28px', '40px']);
  await fork.click();
  await createFork.and(page.locator(':enabled')).waitFor();
  await forkEditor.getByRole('button', { name: '取消', exact: true }).click();
  await send.and(page.locator('[aria-disabled="true"]')).waitFor();
  assert.equal(await send.evaluate(node => getComputedStyle(node, '::after').display), 'none');
  await page.mouse.move(2, 2);
  await send.hover();
  assert.equal(await send.getAttribute('data-help'), '请输入文字或添加图片。');
  assert.equal(await send.evaluate(node => getComputedStyle(node, '::after').display), 'block');
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
  await entry.waitFor();
});

test('a user-initiated stop is visible as an interruption in the conversation history', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: 'Request to stop from the conversation.' });
  await modelRequest(fixture, 0);
  await (await conversationEntry(fixture, task_id)).click();
  const main = page.getByRole('main');
  await main.getByRole('button', { name: '停止当前执行', exact: true }).click();
  await main.getByText('已停止', { exact: true }).waitFor();
  const process = main.getByRole('button', { name: '处理已停止', exact: true });
  await process.waitFor();
  if (await process.getAttribute('aria-expanded') === 'false') await process.click();
  await main.getByText('执行已停止', { exact: true }).first().waitFor();
  assert.equal(await main.getByText('处理失败', { exact: true }).count(), 0);
  assert.equal(await main.getByText('执行错误', { exact: true }).count(), 0);
});

import test from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';
import { taskIdle } from './support.mjs';

const forkActionLabel = '创建对话分支';

async function waitForAnswer(fixture, index) {
  const deadline = Date.now() + 10_000;
  while (!fixture.requests[index] && Date.now() < deadline) await delay(10);
  assert.ok(fixture.requests[index], 'The conversation started its model request');
}

async function openTask(page, title) {
  await page.getByRole('navigation', { name: 'Task tree', exact: true })
    .getByRole('button', { name: title, exact: true }).click();
}

async function expectFocus(page, locator) {
  await page.waitForFunction(id => document.activeElement?.id === id, await locator.getAttribute('id'));
}

async function expectForkTooltip(page, fork) {
  await page.waitForFunction(({ id, label }) => {
    const button = document.getElementById(id);
    if (!button) return false;
    const tooltip = getComputedStyle(button, '::after');
    return tooltip.content === JSON.stringify(label) && tooltip.display !== 'none' && tooltip.visibility === 'visible';
  }, { id: await fork.getAttribute('id'), label: forkActionLabel });
}

test('a conversation offers its fork at the end and Cancel restores the reading position', { timeout: 60000 }, async t => {
  const fixture = await browserFixture(t);
  const { page, command, running, profile } = fixture;
  const { task_id } = await command({ op: 'create', profile, message: 'Fork this conversation at its end.' });
  const earlier = 'Earlier answer belongs to the same conversation.';
  const latest = 'Latest answer belongs to the fork too.';
  const background = Array.from({ length: 24 }, (_, index) =>
    `Part ${index + 1}. ${'Background details for the conversation. '.repeat(4)}`).join('\n\n');
  await waitForAnswer(fixture, 0);
  fixture.finish(0, { text: `${earlier}\n\n${background}` });
  const { task } = await taskIdle(running.service, task_id);
  await openTask(page, task.title);
  const main = page.getByRole('main');
  const timeline = main.getByRole('region', { name: 'Conversation', exact: true });
  const finalAnswer = timeline.getByText(latest, { exact: true });
  const fork = timeline.getByRole('button', { name: forkActionLabel, exact: true });
  await fork.waitFor();
  await command({ op: 'send', task_id, message: 'Finish the source conversation.' });
  await waitForAnswer(fixture, 1);
  fixture.emit(1, `${latest}\n\n`);
  await finalAnswer.waitFor();
  assert.equal(await fork.count(), 0, 'The end action is absent while a reply is streaming');
  fixture.finish(1);
  await taskIdle(running.service, task_id);
  await fork.waitFor();
  assert.equal(await fork.locator('svg').count(), 1);
  assert.equal(await fork.locator('span:not(.visually-hidden)').count(), 0);

  const dialog = page.getByRole('dialog', { name: forkActionLabel, exact: true });
  const source = dialog.getByText(task.title, { exact: true });
  const history = dialog.getByText('分支会继承这条对话当前的历史。', { exact: true });
  const cancel = dialog.getByRole('button', { name: '取消', exact: true });
  const moreActions = main.getByRole('button', { name: '对话操作', exact: true });
  const menu = page.getByRole('menu', { name: '对话操作', exact: true });
  await moreActions.press('Enter');
  await menu.waitFor();
  const firstActions = await menu.getByRole('button').evaluateAll(buttons => buttons.slice(0, 2)
    .map(button => ({ label: button.textContent.trim(), available: button.getAttribute('aria-disabled') !== 'true' && !button.disabled })));
  assert.deepEqual(firstActions, [
    { label: '添加到看板', available: true },
    { label: '压缩上下文', available: true },
  ]);
  for (const name of ['暂停对话', '归档对话'])
    await menu.getByRole('button', { name, exact: true, disabled: false }).waitFor();
  for (const name of ['暂停对话', '归档对话', '新建侧边对话', '压缩上下文']) {
    const action = menu.getByRole('button', { name, exact: true });
    await action.waitFor();
    assert.equal(await action.locator('svg').count(), 1);
  }
  assert.equal(await menu.getByRole('button', { name: forkActionLabel, exact: true }).count(), 0);
  await page.keyboard.press('Escape');
  await menu.waitFor({ state: 'hidden' });
  await expectFocus(page, moreActions);

  await page.setViewportSize({ width: 390, height: 700 });
  await page.getByRole('button', { name: 'Open Task list', exact: true }).waitFor();
  const message = main.getByRole('combobox', { name: 'Message', exact: true });
  const returnLatest = main.getByRole('button', { name: 'Return to latest', exact: true });
  await finalAnswer.waitFor();
  assert.equal(await fork.count(), 1);
  const timelineId = await timeline.getAttribute('id');
  await timeline.press('Home');
  await returnLatest.waitFor();
  await page.waitForFunction(id => document.getElementById(id)?.scrollTop <= 2, timelineId);
  assert.ok(await fork.evaluate(button => button.getBoundingClientRect().top >= button.parentElement.getBoundingClientRect().bottom),
    'Earlier history does not carry a fork control');
  await timeline.hover();
  await page.mouse.wheel(0, await timeline.evaluate(node => node.scrollHeight));
  await page.waitForFunction(id => {
    const node = document.getElementById(id);
    return node && node.scrollHeight - node.clientHeight - node.scrollTop <= 2;
  }, timelineId);
  const [answerBounds, forkBounds, messageBounds] = await Promise.all([
    finalAnswer.boundingBox(), fork.boundingBox(), message.boundingBox(),
  ]);
  assert.ok(answerBounds && forkBounds && messageBounds && answerBounds.y + answerBounds.height <= forkBounds.y
    && forkBounds.y >= 0 && forkBounds.y + forkBounds.height <= messageBounds.y
    && forkBounds.x >= 0 && forkBounds.x + forkBounds.width <= 390,
  'The action is visible after the current answer and above the composer');

  const offset = await timeline.evaluate(node => node.scrollTop);
  await fork.hover();
  await expectForkTooltip(page, fork);
  await page.mouse.move(0, 0);
  await page.keyboard.press('Tab');
  await expectFocus(page, fork);
  await expectForkTooltip(page, fork);
  await fork.press('Enter');
  await source.waitFor();
  await history.waitFor();
  await cancel.click();
  await dialog.waitFor({ state: 'hidden' });
  await expectFocus(page, fork);
  assert.ok(Math.abs(await timeline.evaluate(node => node.scrollTop) - offset) <= 1);
  assert.equal(await returnLatest.isVisible(), false);
  assert.deepEqual(await message.boundingBox(), messageBounds);

  await fork.press('Enter');
  const response = page.waitForResponse(value => value.url().endsWith('/api/browser/command')
    && value.request().postDataJSON()?.command?.op === 'fork');
  await dialog.getByRole('button', { name: '创建分支', exact: true }).click();
  const receipt = await response;
  assert.equal(receipt.request().postDataJSON().command.task_id, task_id);
  const { reply } = await receipt.json();
  assert.equal(reply.ok, true, JSON.stringify(reply));
  assert.equal(reply.result.children.length, 1);
  const child = await command({ op: 'read', task_id: reply.result.children[0] });
  assert.equal(child.task.parent, task_id);
  assert.ok(JSON.stringify(child.messages).includes(earlier));
  assert.ok(JSON.stringify(child.messages).includes(latest));
  await dialog.waitFor({ state: 'hidden' });
  await main.locator(`[data-view="main-task/${child.task.id}"]`).waitFor();

  await page.setViewportSize({ width: 1280, height: 900 });
  const { task_id: parentId } = await command({ op: 'create_idle', profile: 'demo' });
  const { task_id: sideId } = await command({ op: 'open_side_conversation', task_id: parentId, message: 'Separate side question.' });
  const { task: sideTask } = await taskIdle(running.service, sideId);
  const { task: parentTask } = await command({ op: 'read', task_id: parentId });
  await openTask(page, parentTask.title);
  await page.setViewportSize({ width: 390, height: 700 });
  await page.getByRole('button', { name: 'Open Task list', exact: true }).waitFor();
  await page.getByRole('main').getByRole('button', { name: '打开侧对话', exact: true }).click();
  const side = page.getByRole('dialog', { name: sideTask.title, exact: true });
  const sideFork = side.getByRole('region', { name: 'Conversation', exact: true }).getByRole('button', { name: forkActionLabel, exact: true });
  await sideFork.press('Enter');
  await dialog.getByText(sideTask.title, { exact: true }).waitFor();
  assert.equal(await dialog.getByText(parentTask.title, { exact: true }).count(), 0);
  await page.keyboard.press('Escape');
  await dialog.waitFor({ state: 'hidden' });
  await expectFocus(page, sideFork);
  assert.equal(await side.isVisible(), true);
});

test('the fork editor waits for a side conversation to return to its parent', { timeout: 60000 }, async t => {
  const fixture = await browserFixture(t);
  const { page, command, running, profile } = fixture;
  const source = await command({ op: 'create', profile, message: 'Parent conversation for a side return.' });
  await waitForAnswer(fixture, 0);
  fixture.finish(0, { text: 'Here is the original answer.' });
  const { task: parent } = await taskIdle(running.service, source.task_id);
  const sideMessage = 'Bring this side answer back before creating the fork.';
  const { task_id: sideId } = await command({ op: 'open_side_conversation', task_id: source.task_id, message: sideMessage });
  await waitForAnswer(fixture, 1);
  fixture.finish(1, { text: 'Here is the side answer to include in the fork.' });
  const { task: sideTask } = await taskIdle(running.service, sideId);
  await page.getByRole('navigation', { name: 'Task tree', exact: true })
    .getByRole('button', { name: parent.title, exact: true }).first().click();
  await page.setViewportSize({ width: 390, height: 700 });
  const main = page.getByRole('main');
  await page.getByRole('button', { name: 'Open Task list', exact: true }).waitFor();
  await main.getByRole('button', { name: '打开侧对话', exact: true }).click();
  const side = page.getByRole('dialog', { name: sideTask.title, exact: true });
  const inherited = side.locator('details').filter({ hasText: '展开来源对话' });
  const parentAnswer = side.getByText('Here is the original answer.', { exact: true });
  await side.getByText('Here is the side answer to include in the fork.', { exact: true }).waitFor();
  await parentAnswer.waitFor({ state: 'hidden' });
  await inherited.locator('summary').click();
  await parentAnswer.waitFor();
  await inherited.locator('summary').click();
  await parentAnswer.waitFor({ state: 'hidden' });
  const requested = Promise.withResolvers();
  const release = Promise.withResolvers();
  t.after(() => release.resolve());
  await page.route('**/api/browser/command', async route => {
    if (route.request().postDataJSON()?.command?.op === 'return_side_conversation') {
      requested.resolve();
      await release.promise;
    }
    return route.continue();
  });
  await side.getByRole('button', { name: /^追加回/ }).click();
  await requested.promise;
  await side.getByRole('button', { name: '关闭', exact: true }).click();
  const fork = main.getByRole('button', { name: forkActionLabel, exact: true });
  await fork.click();
  const editor = page.getByRole('dialog', { name: forkActionLabel, exact: true });
  const submit = editor.getByRole('button', { name: '创建分支', exact: true });
  await editor.getByText('正在把侧对话追加到原对话。追加完成后即可创建分支。', { exact: true }).waitFor();
  assert.equal(await submit.isDisabled(), true);
  release.resolve();
  await waitForAnswer(fixture, 2);
  fixture.finish(2, { text: 'The parent has processed the side answer.' });
  await taskIdle(running.service, source.task_id);
  await submit.and(page.locator(':enabled')).waitFor();
  const response = page.waitForResponse(value => value.url().endsWith('/api/browser/command')
    && value.request().postDataJSON()?.command?.op === 'fork');
  await submit.click();
  const { reply } = await (await response).json();
  assert.equal(reply.ok, true, JSON.stringify(reply));
  const child = await command({ op: 'read', task_id: reply.result.children[0] });
  assert.ok(JSON.stringify(child.messages).includes(sideMessage));
  await main.locator(`[data-view="main-task/${child.task.id}"]`).waitFor();
  const returned = main.locator('[data-semantic-key^="side-return/"]');
  await returned.getByText('Here is the side answer to include in the fork.', { exact: true }).waitFor();
  assert.match(await returned.innerText(), /从侧边对话 #\d+ 追加/u);
  assert.equal(await main.getByText(/The user explicitly returned the following/u).count(), 0);

  const original = new URL(running.url);
  original.hash = 'conversation=' + source.task_id;
  await page.goto(original.toString());
  await page.reload();
  await main.locator(`[data-view="main-task/${source.task_id}"]`).waitFor();
  await main.getByRole('button', { name: '打开侧对话', exact: true }).click();
  const consumed = side.getByRole('button', { name: '已追加 · 暂无新内容', exact: true });
  await consumed.waitFor();
  assert.equal(await consumed.isDisabled(), true);
  const nextMessage = 'New material can be returned separately.';
  await side.getByRole('combobox', { name: 'Message', exact: true }).fill(nextMessage);
  await side.getByRole('button', { name: '发送', exact: true }).click();
  await side.getByText(nextMessage, { exact: true }).waitFor();
  await side.getByRole('button', { name: /^追加回/ }).and(page.locator(':enabled')).waitFor();
});

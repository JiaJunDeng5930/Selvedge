import test from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';

test('an approval presents the whole command before the decision and accepts only one request', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile } = fixture;
  const title = 'Decide whether to run a command';
  const shellCommand = 'printf "%s\\n" earliest-argument second-argument third-argument fourth-argument final-review-marker';
  await command({ op: 'create', profile, message: title, settings: { approval: { mode: 'ask-for-approval' } } });
  for (let attempt = 0; !fixture.requests.length && attempt < 200; attempt++) await delay(25);
  assert.ok(fixture.requests.length, 'The task reached the test provider');
  fixture.finish(fixture.requests[0].index, {
    output: [{
      type: 'function_call', call_id: 'approval-pending-receipt', name: 'bash',
      arguments: JSON.stringify({
        command: shellCommand, sandbox_permissions: 'require_escalated',
        justification: 'Exercise a pending approval in the browser.',
      }),
    }],
  });
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await page.getByRole('button', { name: 'Global navigation', exact: true }).click();
  await page.getByRole('button', { name: '搜索对话', exact: true }).click();
  const query = page.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  await query.fill(title);
  await query.press('Enter');
  await page.getByRole('main').getByRole('button', { name: title, exact: true }).first().click();

  const queue = page.getByRole('region', { name: '待审批请求', exact: true });
  const approve = page.getByRole('button', { name: '批准一次', exact: true });
  const deny = page.getByRole('button', { name: '拒绝', exact: true });
  await approve.waitFor();
  assert.ok(await approve.isEnabled());
  assert.ok(await deny.isEnabled());
  const commandText = queue.getByText(shellCommand, { exact: true });
  await commandText.waitFor();
  const presentation = await commandText.evaluate(element => {
    const queue = element.closest('[data-semantic-key="approval-queue"]');
    const card = element.closest('[data-surface-role="approval"]');
    const approve = card.querySelector('button[data-semantic-key="approve"]');
    const command = element.getBoundingClientRect();
    const actions = card.querySelector('[data-semantic-key="approval-actions"]').getBoundingClientRect();
    const { bottom } = queue.getBoundingClientRect();
    return { commandBottom: command.bottom, actionsTop: actions.top, visibleBottom: bottom,
      approveTop: approve?.getBoundingClientRect().top ?? actions.top };
  });
  assert.ok(presentation.commandBottom > presentation.visibleBottom);
  assert.ok(presentation.actionsTop >= presentation.commandBottom);
  assert.ok(presentation.approveTop >= presentation.visibleBottom, 'The initial viewport cannot reach past a clipped command');
  await queue.focus();
  await queue.press('PageDown');
  await queue.press('PageDown');
  await approve.click({ trial: true });

  const submitted = Promise.withResolvers();
  const releaseReceipt = Promise.withResolvers();
  t.after(() => releaseReceipt.resolve());
  let decisions = 0;
  await page.route('**/api/browser/command', async route => {
    if (route.request().postDataJSON()?.command?.op !== 'review_approval') return route.continue();
    decisions++;
    submitted.resolve();
    await releaseReceipt.promise;
    return route.continue();
  });
  await deny.click();
  await submitted.promise;
  const waiting = page.getByText('正在提交审批决定…', { exact: true });
  await waiting.waitFor();
  assert.ok(await approve.isDisabled(), 'The opposite decision stays unavailable before the service receives the first');
  assert.ok(await deny.isDisabled());
  assert.equal(decisions, 1);
  releaseReceipt.resolve();
  await waiting.waitFor({ state: 'hidden' });
  await approve.waitFor({ state: 'hidden' });
  const result = page.getByRole('status').filter({ hasText: '审批已拒绝。' });
  await result.waitFor();
  await page.waitForFunction(id => {
    const outcome = document.getElementById(id);
    if (!outcome) return false;
    const box = outcome.getBoundingClientRect();
    return box.top >= 0 && box.bottom <= innerHeight;
  }, await result.getAttribute('id'));
  await page.getByRole('button', { name: '查看处理记录', exact: true }).click();
  await page.getByRole('button', { name: '已拒绝', exact: true }).waitFor();
  assert.equal(decisions, 1);
});

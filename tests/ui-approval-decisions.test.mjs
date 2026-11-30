import test from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';

test('an approval permits a single decision while its receipt is pending', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile } = fixture;
  const title = 'Decide whether to run a command';
  await command({ op: 'create', profile, message: title, settings: { approval: { mode: 'ask-for-approval' } } });
  for (let attempt = 0; !fixture.requests.length && attempt < 200; attempt++) await delay(25);
  assert.ok(fixture.requests.length, 'The task reached the test provider');
  fixture.finish(fixture.requests[0].index, {
    output: [{
      type: 'function_call', call_id: 'approval-pending-receipt', name: 'bash',
      arguments: JSON.stringify({
        command: 'printf approval-test', sandbox_permissions: 'require_escalated',
        justification: 'Exercise a pending approval in the browser.',
      }),
    }],
  });
  await page.getByRole('button', { name: title, exact: true }).click();

  const approve = page.getByRole('button', { name: '批准一次', exact: true });
  const deny = page.getByRole('button', { name: '拒绝', exact: true });
  await approve.waitFor();
  assert.ok(await approve.isEnabled());
  assert.ok(await deny.isEnabled());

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
  assert.equal(decisions, 1);
});

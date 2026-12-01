import test from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';

test('a long command can be reviewed while its decision stays visible and accepts only one request', async t => {
  const fixture = await browserFixture(t);
  const { page, command, profile } = fixture;
  const title = 'Decide whether to run a command';
  const commandEnd = 'final-review-marker';
  const reviewWord = 'stage_01_layout_readability';
  const longArgument = 'quarterly_release_review_readiness';
  const shellCommand = [
    ['printf "%s\\n"', 'VPSUX508_REVIEW_HEAD', reviewWord,
      ...Array.from({ length: 9 }, (_, i) => 'review-argument-' + i), longArgument, '\\'].join(' '),
    '  printf "%s\\n" ' + commandEnd,
  ].join('\n');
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
  await page.getByRole('button', { name: '全局导航', exact: true }).click();
  await page.getByRole('button', { name: '搜索对话', exact: true }).click();
  const query = page.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  await query.fill(title);
  await query.press('Enter');
  await page.getByRole('main').getByRole('button', { name: title, exact: true }).first().click();

  const queue = page.getByRole('region', { name: '待审批请求', exact: true });
  const details = queue.getByRole('region', { name: '待执行内容', exact: true });
  const approve = page.getByRole('button', { name: '批准一次', exact: true });
  const deny = page.getByRole('button', { name: '拒绝', exact: true });
  await approve.waitFor();
  assert.ok(await approve.isEnabled());
  assert.ok(await deny.isEnabled());
  await queue.getByRole('heading', { name: 'bash', exact: true }).waitFor();
  assert.equal(await page.locator('[data-reading-root] [data-task-history-call="approval-pending-receipt"]').count(), 0,
    'The pending command appears once, in the approval card');
  assert.equal(await page.getByRole('main').getByRole('combobox', { name: 'Message', exact: true }).isVisible(), false,
    'The empty reply field leaves the narrow approval panel a clean lower edge');
  const status = queue.getByText('需要审批', { exact: true });
  const heading = page.getByRole('main').getByRole('heading', { name: title, exact: true });
  const pixels = locator => locator.evaluate(node => parseFloat(getComputedStyle(node).fontSize));
  const labels = [heading, status, approve, deny];
  const large = await Promise.all(labels.map(pixels));
  const labelIds = await Promise.all(labels.map(label => label.getAttribute('id')));
  await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
  await page.waitForFunction(({ ids, sizes }) => ids.every((id, index) => {
    const node = document.getElementById(id);
    return node && parseFloat(getComputedStyle(node).fontSize) * 2 === sizes[index];
  }), { ids: labelIds, sizes: large });
  const regular = await Promise.all(labels.map(pixels));
  for (const [index, size] of regular.entries()) assert.equal(large[index], size * 2);
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await page.waitForFunction(({ ids, sizes }) => ids.every((id, index) => {
    const node = document.getElementById(id);
    return node && parseFloat(getComputedStyle(node).fontSize) === sizes[index];
  }), { ids: labelIds, sizes: large });
  const commandText = details.locator('[data-semantic-key="approval-command-source"]');
  await commandText.waitFor();
  assert.equal(await commandText.textContent(), shellCommand);
  const placement = await commandText.evaluate((code, { word, longWord }) => {
    const groups = Array.from(code.querySelectorAll('[data-approval-command-word]'));
    const sourceLines = [...code.querySelectorAll('[data-approval-command-line]')];
    const continuationRows = element => {
      const text = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
      const rows = new Map();
      const range = document.createRange();
      for (let node = text.nextNode(); node; node = text.nextNode()) {
        for (let i = 0; i < node.length; i++) {
          range.setStart(node, i);
          range.setEnd(node, i + 1);
          const top = Math.round(range.getBoundingClientRect().top);
          rows.set(top, (rows.get(top) ?? '') + node.data[i]);
        }
      }
      return [...rows.values()];
    };
    const marker = groups.find(node => node.textContent === word);
    const pieces = continuationRows(groups.find(node => node.textContent.startsWith(longWord)));
    return {
      sourceLinesMarked: sourceLines.length === 2 && sourceLines.every(node =>
        parseFloat(getComputedStyle(node, '::before').blockSize) > 0) &&
        parseFloat(getComputedStyle(sourceLines[1]).borderTopWidth) > 0,
      wordStaysTogether: continuationRows(marker).length === 1,
      wordIndents: marker.getBoundingClientRect().left > groups[0].getBoundingClientRect().left + 8,
      separatesLongArgument: pieces.length > 1 && pieces.slice(0, -1).every(piece => /[_-]$/u.test(piece)),
      attachedBackslash: /\w \\$/u.test(pieces.at(-1)),
    };
  }, { word: reviewWord, longWord: longArgument });
  assert.deepEqual(placement, {
    sourceLinesMarked: true, wordStaysTogether: true, wordIndents: true,
    separatesLongArgument: true, attachedBackslash: true,
  });
  const presentation = await details.evaluate(element => {
    const port = element.getBoundingClientRect();
    const firstField = element.firstElementChild.getBoundingClientRect();
    const command = element.querySelector('[data-semantic-key="approval-command-source"]');
    const lineHeight = parseFloat(getComputedStyle(command).lineHeight);
    return { top: port.top, bottom: port.bottom, firstField: firstField.top,
      visibleCommandLines: Math.floor((port.bottom - command.getBoundingClientRect().top) / lineHeight),
      scrollable: element.scrollHeight > element.clientHeight };
  });
  assert.ok(presentation.scrollable);
  assert.ok(presentation.firstField >= presentation.top && presentation.firstField < presentation.bottom);
  assert.ok(presentation.visibleCommandLines >= 5, 'The enlarged approval shows several full lines before scrolling');
  assert.match(await details.locator(':scope > *').first().innerText(), /命令/u);
  const decideBefore = await approve.boundingBox();
  assert.ok(decideBefore.y >= presentation.bottom && decideBefore.y + decideBefore.height <= 720);
  const decisionsInView = await queue.locator('[data-semantic-key="approval-actions"]').getByRole('button').evaluateAll(buttons => {
    const boxes = buttons.map(button => button.getBoundingClientRect());
    const spaced = boxes.every((box, index) => index === 0 || box.left - boxes[index - 1].right >= 7.5);
    return spaced && new Set(boxes.map(box => Math.round(box.top))).size === 1 && buttons.every((button, index) => {
      const box = boxes[index];
      return button.contains(document.elementFromPoint(box.left + box.width / 2, box.bottom - 2));
    });
  });
  assert.ok(decisionsInView, 'The decision buttons share a row and are entirely inside the reading viewport');
  await details.focus();
  await details.press('PageDown');
  await page.waitForFunction(id => document.getElementById(id)?.scrollTop > 0, await details.getAttribute('id'));
  assert.deepEqual(await approve.boundingBox(), decideBefore);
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
  const stop = page.getByRole('main').getByRole('button', { name: '停止当前执行', exact: true });
  const pendingLayout = await Promise.all([stop.boundingBox(), details.boundingBox(), approve.boundingBox()]);
  await deny.click();
  await submitted.promise;
  const waiting = page.getByText('正在提交审批决定…', { exact: true });
  await waiting.waitFor();
  const submittingLayout = await Promise.all([stop.boundingBox(), details.boundingBox(), approve.boundingBox()]);
  for (const [index, box] of submittingLayout.entries()) {
    for (const axis of ['x', 'y', 'width', 'height']) {
      assert.ok(Math.abs(box[axis] - pendingLayout[index][axis]) <= 1, `Submitting a decision preserves ${index} ${axis}`);
    }
  }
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
  const blockedCall = page.locator('[data-tool-call-toggle]').filter({ hasText: '审批已拒绝 · 未执行' });
  await blockedCall.waitFor();
  assert.equal(await blockedCall.getByRole('img', { name: '调用失败', exact: true }).count(), 0);
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
  assert.ok(await blockedCall.locator('[data-tool-approval-denied]').evaluate(node => {
    const range = document.createRange();
    range.selectNodeContents(node);
    const lines = [...range.getClientRects()].filter(rect => rect.width > 0);
    const row = node.closest('[data-tool-call-toggle]').getBoundingClientRect();
    return lines.length === 1 && lines[0].right <= row.right && lines[0].bottom <= row.bottom;
  }), 'The desktop tool row shows the complete approval outcome on one line');
  assert.equal(decisions, 1);
});

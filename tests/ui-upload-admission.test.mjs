import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { browserFixture } from './fixtures/browser.mjs';

test('a normal Task composer rejects a stored text file without making it a submittable attachment', async t => {
  const fixture = await browserFixture(t);
  const { page, command } = fixture;
  const workspace = path.join(fixture.root, 'Upload admission workspace');
  await mkdir(workspace);
  await command({ op: 'create_project', name: 'Upload admission project',
    workspace: { roots: [workspace], primary_root: workspace } });

  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '项目', exact: true }).click();
  await page.getByRole('main').getByRole('button', { name: 'Upload admission project', exact: true }).click();
  await page.getByRole('main').getByRole('button', { name: '在项目中开始对话', exact: true }).click();

  const task = page.getByRole('combobox', { name: 'Task', exact: true });
  const start = page.getByRole('button', { name: 'Start task', exact: true });
  await task.waitFor();
  assert.equal(await start.isDisabled(), true, 'An empty Task starts as a passive draft');

  const filename = 'ordinary-notes.txt';
  const contents = 'This ordinary text file is not a supported image attachment.';
  const file = page.locator('input[type="file"]').first();
  assert.match(await file.getAttribute('accept'), /image\/png/);
  const uploadRoute = '**/api/board/attachments?*';
  let posted = 0;
  await page.route(uploadRoute, route => { posted++; return route.continue(); });
  const fixtureFile = mimeType => ({ name: filename, mimeType, buffer: Buffer.from(contents) });
  await file.setInputFiles(fixtureFile('text/plain'));
  const error = page.getByText('请选择 PNG、JPEG、GIF 或 WebP 图片。', { exact: true });
  await error.waitFor();
  assert.equal(posted, 0, 'A known unsupported file does not start a transfer');
  assert.equal(await page.getByRole('button', { name: '重试上传', exact: true }).count(), 0);
  await page.getByRole('button', { name: '移除附件', exact: true }).click();
  await error.waitFor({ state: 'hidden' });

  const uploadReceipt = page.waitForResponse(response => new URL(response.url()).pathname === '/api/board/attachments'
    && response.request().method() === 'POST');
  await file.setInputFiles(fixtureFile('application/octet-stream'));
  assert.equal((await uploadReceipt).status(), 201, 'The shared upload endpoint stores bytes with an unknown browser MIME');
  await error.waitFor();
  assert.equal(await task.inputValue(), '', 'Rejecting the upload leaves the Task message unchanged');
  assert.equal(await page.getByRole('main').getByRole('img', { name: filename, exact: true }).count(), 0);
  assert.equal(await start.isDisabled(), true, 'The rejected file cannot make an empty Task submittable');
  await task.fill('Continue without the rejected file.');
  await page.getByRole('button', { name: '移除附件', exact: true }).click();
  await start.and(page.locator(':enabled')).waitFor();
  assert.equal(await task.inputValue(), 'Continue without the rejected file.');
});

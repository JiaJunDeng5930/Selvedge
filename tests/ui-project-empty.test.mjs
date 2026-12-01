import test from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';
import { taskIdle } from './support.mjs';

test('Project empty state groups its only create action and restores focus after cancel', { timeout: 60000 }, async t => {
  const { page, command } = await browserFixture(t);
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '项目', exact: true }).click();
  const main = page.getByRole('main');
  const entries = main.locator('[data-page-region="project-entries"]');
  const empty = entries.locator('[data-semantic-key="project/empty"]');
  const create = empty.getByRole('button', { name: '新建项目', exact: true });
  await empty.getByText('还没有项目。', { exact: true }).waitFor();
  await create.waitFor();
  assert.equal(await main.getByRole('button', { name: '新建项目', exact: true }).count(), 1,
    'The empty page has one create entry');
  assert.equal(await main.locator('[data-page-region="collection-actions"] button').count(), 0,
    'The empty page does not keep a second create action in the header');

  for (const width of [1280, 390, 320]) {
    await page.setViewportSize({ width, height: 780 });
    const geometry = await empty.evaluate(node => {
      const description = node.querySelector('[data-semantic-key="project/empty-description"]')?.getBoundingClientRect();
      const button = node.querySelector('button')?.getBoundingClientRect();
      const group = node.getBoundingClientRect();
      return { grouped: !!description && !!button && description.top >= group.top && button.top >= description.bottom,
        fits: group.left >= 0 && group.right <= innerWidth };
    });
    assert.deepEqual(geometry, { grouped: true, fits: true }, `Project empty state at ${width}px`);
  }

  await page.setViewportSize({ width: 1280, height: 900 });
  const launcherId = await create.getAttribute('id');
  await create.click();
  const editor = page.getByRole('dialog', { name: '新建项目', exact: true });
  await editor.waitFor();
  await editor.getByRole('button', { name: '取消', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  await page.waitForFunction(id => document.activeElement?.id === id, launcherId);
  assert.equal(await create.evaluate(node => node === document.activeElement), true,
    'Cancel restores focus to the empty-state create action');

  await create.click();
  await editor.getByRole('textbox', { name: '项目名称', exact: true }).fill('One project');
  await editor.getByRole('button', { name: '创建项目', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  await main.getByRole('region', { name: 'One project', exact: true }).waitFor();
  assert.equal(await main.getByRole('button', { name: '新建项目', exact: true }).count(), 1,
    'A populated list retains one clear create entry');
  assert.equal(await entries.locator('[data-semantic-key="project/empty"]').count(), 0,
    'The empty state disappears after creating a project');
  assert.equal(await main.locator('[data-page-region="collection-actions"]')
    .getByRole('button', { name: '新建项目', exact: true }).count(), 1,
    'The populated page places its single create entry in the heading');
  assert.equal((await command({ op: 'list_projects' })).length, 1);
});

test('a used project can be archived and restored while its archived conversations remain readable', { timeout: 60000 }, async t => {
  const { page, command, running, finish, requests, restart } = await browserFixture(t);
  const name = 'Release wrap-up';
  const { project_id } = await command({ op: 'create_project', name, workspace: { roots: [] } });
  const { task_id } = await command({
    op: 'create', profile: 'interactive', message: 'Summarize the release.',
    settings: { project_id },
  });
  const deadline = Date.now() + 10000;
  while (requests.length === 0 && Date.now() < deadline) await delay(25);
  assert.equal(requests.length, 1);
  finish(0, { text: 'The release shipped successfully.' });
  const { task } = await taskIdle(running.service, task_id);
  await command({ op: 'archive', task_id });

  const nav = page.getByRole('navigation', { name: 'Global navigation', exact: true });
  const sidebar = page.getByRole('navigation', { name: 'Task tree', exact: true });
  const main = page.getByRole('main');
  await nav.getByRole('button', { name: '项目', exact: true }).click();
  await main.getByRole('button', { name, exact: true }).click();
  await main.getByRole('button', { name: '项目操作', exact: true }).click();
  await page.locator('[data-semantic-key="project/delete-reason"]')
      .filter({ hasText: /仍有关联对话.*无法删除/ }).waitFor();
  const deletion = page.getByRole('button', { name: '删除项目', exact: true });
  assert.equal(await deletion.isDisabled(), true);
  await deletion.hover();
  assert.equal(await deletion.evaluate(button => getComputedStyle(button, '::after').display), 'none');
  await page.getByRole('button', { name: '归档项目', exact: true }).click();
  await main.getByText('此项目已归档。', { exact: true }).waitFor();
  assert.equal(await main.getByRole('button', { name: '在项目中开始对话', exact: true }).count(), 0);
  await sidebar.getByRole('button', { name, exact: true }).waitFor({ state: 'hidden' });
  await restart();
  await page.reload();
  assert.equal((await command({ op: 'read_project', project_id })).archived, true);

  await nav.getByRole('button', { name: '项目', exact: true }).click();
  await main.getByText('已归档项目', { exact: true }).waitFor();
  assert.equal(await main.getByRole('button', { name, exact: true }).count(), 0);
  await main.getByText('已归档项目', { exact: true }).click();
  await main.getByRole('button', { name, exact: true }).click();
  await main.getByText('已归档对话', { exact: true }).click();
  await main.getByRole('button', { name: task.title, exact: true }).click();
  await page.getByText('The release shipped successfully.', { exact: true }).waitFor();

  await nav.getByRole('button', { name: '项目', exact: true }).click();
  const disclosure = main.locator('details').filter({ hasText: '已归档项目' });
  if ((await disclosure.getAttribute('open')) === null) await disclosure.locator('summary').click();
  await main.getByRole('button', { name, exact: true }).click();
  await main.getByRole('button', { name: '项目操作', exact: true }).click();
  await page.getByRole('button', { name: '恢复项目', exact: true }).click();
  await main.getByRole('button', { name: '在项目中开始对话', exact: true }).waitFor();
  await sidebar.getByRole('button', { name, exact: true }).waitFor();
  assert.equal((await command({ op: 'read_project', project_id })).archived, false);
});

test('the large-type project list shows the distinct ends of similarly named projects', async t => {
  const { page, command } = await browserFixture(t);
  const names = ['VPSUX586 · 交接会议甲', 'VPSUX586 · 交接会议乙'];
  for (const name of names) await command({ op: 'create_project', name, workspace: { roots: [] } });
  const nav = page.getByRole('navigation', { name: 'Global navigation', exact: true });
  const main = page.getByRole('main');
  await nav.getByRole('button', { name: '项目', exact: true }).click();
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  for (const name of names) {
    const open = main.getByRole('button', { name, exact: true });
    await open.waitFor();
    assert.ok(await open.evaluate(button => {
      const visible = button.getBoundingClientRect();
      const range = document.createRange();
      range.selectNodeContents(button.querySelector('[data-single-line-content]'));
      return getComputedStyle(button.querySelector('[data-overflow-label]')).maskImage === 'none' &&
        Array.from(range.getClientRects()).filter(rect => rect.width > 0).every(rect =>
          rect.left >= visible.left - 1 && rect.right <= visible.right + 1 &&
          rect.top >= visible.top - 1 && rect.bottom <= visible.bottom + 1);
    }), name);
  }
  await main.getByRole('button', { name: names[1], exact: true }).click();
  await main.getByRole('heading', { name: names[1], exact: true }).waitFor();
});

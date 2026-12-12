import test from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { promisify } from 'node:util';
import { browserFixture, enableCreationWorktree, openCreationEnvironment } from './fixtures/browser.mjs';

test('the project directory chooser shows the complete names of folders at large text', async t => {
  const { page, command, root } = await browserFixture(t);
  const directoryName = 'a_very_long_unbroken_folder_name_for_project_directory_selection';
  const children = ['alpha', 'omega'].map(suffix => `${directoryName}_${suffix}`);
  const directory = path.join(root, directoryName);
  await Promise.all(children.map(name => mkdir(path.join(directory, name), { recursive: true })));
  const projectName = 'Directory review';
  await command({ op: 'create_project', name: projectName, workspace: { roots: [directory] } });
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '项目', exact: true }).click();
  const row = page.getByRole('region', { name: projectName, exact: true });
  await row.getByRole('button', { name: '项目操作', exact: true }).click();
  await page.getByRole('button', { name: '编辑项目', exact: true }).click();
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  const editor = page.getByRole('dialog', { name: '编辑项目', exact: true });
  await editor.getByRole('button', { name: '浏览…', exact: true }).click();
  const picker = page.getByRole('dialog', { name: '选择 Selvedge 主机上的目录', exact: true });
  const folder = name => picker.getByRole('button', { name, exact: true });
  const opened = name => picker.getByRole('heading', { name, exact: true });
  async function assertReadable(control, name) {
    await control.scrollIntoViewIfNeeded();
    assert.equal(await control.evaluate(node => {
      const row = node.getBoundingClientRect();
      const port = node.closest('[data-semantic-key="folders"]').getBoundingClientRect();
      const label = node.querySelector('[data-overflow-label]');
      const range = document.createRange();
      range.selectNodeContents(node.querySelector('[data-single-line-content]') ?? node);
      const lines = [...range.getClientRects()].filter(rect => rect.width > 0);
      return (!label || getComputedStyle(label).maskImage === 'none') && lines.length > 1 && lines.every(rect =>
        rect.left >= Math.max(row.left, port.left) - 1 && rect.right <= Math.min(row.right, port.right) + 1 &&
        rect.top >= Math.max(row.top, port.top) - 1 && rect.bottom <= Math.min(row.bottom, port.bottom) + 1);
    }), true, `${name} wraps inside the folder list so its full name can be read`);
  }
  await assertReadable(opened(directoryName), directoryName);
  for (const name of children) await assertReadable(folder(name), name);
  await folder(children[1]).click();
  await assertReadable(opened(children[1]), children[1]);
  await picker.getByRole('button', { name: '使用此目录', exact: true }).click();
  await picker.waitFor({ state: 'hidden' });
  await editor.getByText(path.join(directory, children[1]), { exact: true }).waitFor();
});

test('the workspace directory browser identifies host directories and supports keyboard navigation', async t => {
  const { page, root } = await browserFixture(t);
  const folder = 'Selected workspace';
  const directory = path.join(root, folder);
  await mkdir(path.join(directory, 'Nested folder'), { recursive: true });

  const environment = await openCreationEnvironment(page);
  await environment.locator('button[data-logical-key="composer/workspace"]').click();
  const workspace = page.getByRole('dialog', { name: '工作目录', exact: true });
  const browse = workspace.getByRole('button', { name: '浏览…', exact: true });
  await browse.press('Enter');

  const picker = page.getByRole('dialog', { name: '选择 Selvedge 主机上的目录', exact: true });
  const location = picker.getByRole('textbox', { name: '目录路径', exact: true });
  const unvisited = picker.getByRole('status').filter({ hasText: '按 Enter 或点「前往」打开输入的目录。' });
  const folderButton = picker.getByRole('button', { name: folder, exact: true });
  await folderButton.waitFor();
  assert.equal(await location.inputValue(), root);
  assert.equal(await picker.getByRole('status').filter({ hasText: /Git/ }).count(), 0, 'Ordinary browsing has no Git requirement');
  const nested = picker.getByRole('button', { name: 'Nested folder', exact: true });
  await folderButton.press('Enter');
  await nested.waitFor();
  assert.equal(await location.inputValue(), directory);
  await nested.press('Enter');
  const empty = picker.getByRole('status').filter({ hasText: '此目录没有子目录。' });
  await empty.waitFor();
  assert.equal(await location.inputValue(), path.join(directory, 'Nested folder'));
  assert.equal(await picker.getByRole('button', { name: '使用此目录', exact: true }).isEnabled(), true);

  await location.fill(directory);
  await unvisited.waitFor();
  assert.equal(await empty.count(), 0, 'The empty listing does not describe an unvisited address');
  await location.press('Enter');
  await nested.waitFor();
  assert.equal(await empty.count(), 0);
  await picker.getByRole('button', { name: '上一级', exact: true }).press('Enter');
  await folderButton.waitFor();
  assert.equal(await location.inputValue(), root);
  const choose = picker.getByRole('button', { name: '使用此目录', exact: true });
  await location.fill(directory);
  await unvisited.waitFor();
  assert.equal(await choose.isDisabled(), true);
  await location.fill(root);
  await unvisited.waitFor({ state: 'hidden' });
  assert.equal(await choose.isEnabled(), true);
  await location.fill(directory);
  await unvisited.waitFor();
  await location.press('Enter');
  await nested.waitFor();
  await unvisited.waitFor({ state: 'hidden' });
  await choose.press('Enter');
  await picker.waitFor({ state: 'hidden' });
  await workspace.getByText(directory, { exact: true }).waitFor();
  assert.equal(await browse.evaluate(button => document.activeElement === button), true);
  await workspace.getByRole('button', { name: '返回工作环境', exact: true }).press('Enter');
  await workspace.waitFor({ state: 'hidden' });
  await environment.waitFor();
});

test('a local worktree picker checks the visited directory before selecting a primary', { timeout: 60000 }, async t => {
  const { page, root, command } = await browserFixture(t);
  const ordinary = path.join(root, 'Plain directory');
  const repository = path.join(root, 'Git directory');
  await mkdir(ordinary);
  await mkdir(repository);
  const execute = promisify(execFile);
  const git = (...args) => execute('git', ['-c', 'core.hooksPath=/dev/null', '-c', 'commit.gpgsign=false',
    '-c', 'user.name=Directory fixture', '-c', 'user.email=directory@example.test', '-C', repository, ...args]);
  await git('init', '--initial-branch=main');
  await git('commit', '--allow-empty', '-m', 'Initial commit');
  await command({ op: 'create_project', name: 'Git picker project', workspace: { roots: [repository] } });
  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '项目', exact: true }).click();
  await page.getByRole('main').getByRole('button', { name: 'Git picker project', exact: true }).click();
  await page.getByRole('main').getByRole('button', { name: '在项目中开始对话', exact: true }).click();

  await page.getByRole('combobox', { name: 'Task', exact: true }).fill('Open this conversation in a Git worktree.');
  const environment = await enableCreationWorktree(page);
  await environment.locator('button[data-logical-key="composer/workspace"]').click();
  const workspace = page.getByRole('dialog', { name: '工作目录', exact: true });
  await workspace.getByRole('button', { name: '移除目录', exact: true }).click();
  const browse = workspace.getByRole('button', { name: '浏览…', exact: true });
  await browse.click();

  const picker = page.getByRole('dialog', { name: '选择 Selvedge 主机上的目录', exact: true });
  const location = picker.getByRole('textbox', { name: '目录路径', exact: true });
  const choose = picker.getByRole('button', { name: '使用此目录', exact: true });
  const status = message => picker.getByRole('status').filter({ hasText: message });
  const rejected = status('主目录须位于包含提交的 Git 仓库中。');
  const eligible = status('可作为 Git 工作树的主目录。');
  await rejected.waitFor();
  assert.equal(await choose.isDisabled(), true);

  let gitChecks = 0;
  const requested = Promise.withResolvers(), release = Promise.withResolvers(), delivered = Promise.withResolvers();
  t.after(() => release.resolve());
  await page.route('**/api/browser/observation', async route => {
    const request = route.request().postDataJSON();
    if (request?.kind !== 'workspace-git' || request.primary !== repository) return route.continue();
    gitChecks++;
    if (gitChecks === 3) return route.abort('failed');
    if (gitChecks > 1) return route.continue();
    const response = await route.fetch();
    requested.resolve(await response.json());
    await release.promise;
    await route.fulfill({ response });
    delivered.resolve();
  });

  await location.fill(repository);
  await status('按 Enter 或点「前往」打开输入的目录。').waitFor();
  assert.equal(await rejected.count(), 0);
  assert.equal(await choose.isDisabled(), true);
  await location.press('Enter');
  assert.equal((await requested.promise).available, true);
  await status('正在检查此目录是否支持 Git 工作树…').waitFor();
  assert.equal(await choose.isDisabled(), true);

  await location.fill(ordinary);
  await location.press('Enter');
  await rejected.waitFor();
  release.resolve();
  await delivered.promise;
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  assert.equal(await choose.isDisabled(), true, 'An old positive result cannot enable this non-Git directory');

  await location.fill(repository);
  await location.press('Enter');
  await eligible.waitFor();
  assert.equal(gitChecks, 2);
  await location.press('Enter');
  await status('无法检查此目录是否支持 Git 工作树。').waitFor();
  assert.equal(await choose.isDisabled(), true);
  await picker.getByRole('button', { name: '重试 Git 检查', exact: true }).click();
  await eligible.waitFor();
  await choose.click();
  await picker.waitFor({ state: 'hidden' });
  await workspace.getByText(repository, { exact: true }).waitFor();
  assert.equal(await browse.evaluate(button => document.activeElement === button), true);
  await page.keyboard.press('Escape');
  await workspace.waitFor({ state: 'hidden' });
  await environment.waitFor();
  await page.keyboard.press('Escape');
  await environment.waitFor({ state: 'hidden' });
  await page.getByRole('button', { name: '发送新对话', exact: true, disabled: false }).waitFor();
  assert.equal(gitChecks, 4, 'The selected primary reuses its verified Git result');
});

test('a failed directory visit keeps the address editable and can return to the last listed directory', { timeout: 60000 }, async t => {
  const { page, root, command } = await browserFixture(t);
  const directory = path.join(root, 'Previous directory');
  const corrected = path.join(root, 'Corrected directory');
  const missing = path.join(directory, 'Missing directory');
  const file = path.join(directory, 'Ordinary file.txt');
  await mkdir(path.join(directory, 'Visible child'), { recursive: true });
  await mkdir(corrected);
  await writeFile(file, 'A file cannot be selected as a directory.');

  await page.getByRole('navigation', { name: 'Global navigation', exact: true })
    .getByRole('button', { name: '项目', exact: true }).click();
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await page.getByRole('main').getByRole('button', { name: '新建项目', exact: true }).click();
  const project = page.getByRole('dialog', { name: '新建项目', exact: true });
  const name = project.getByRole('textbox', { name: '项目名称', exact: true });
  const browse = project.getByRole('button', { name: '浏览…', exact: true });
  await browse.waitFor();
  assert.ok(await browse.evaluate(button => {
    const body = button.closest('[data-surface-role="dialog-body"]');
    const port = body.getBoundingClientRect();
    const bounds = button.getBoundingClientRect();
    return body.scrollTop === 0 && bounds.top >= port.top && bounds.bottom <= port.bottom + 1;
  }), 'Browse is fully visible when the large-type project editor first opens');
  await name.fill('目录恢复测试');
  const pathEntry = project.getByRole('textbox', { name: '目录路径', exact: true });
  const typedPath = '/workspace/release-notes';
  await pathEntry.fill(typedPath);
  const addDirectory = project.getByRole('button', { name: '添加目录', exact: true });
  const clearPath = project.getByRole('button', { name: '清空', exact: true });
  await addDirectory.waitFor();
  for (const action of [addDirectory, clearPath]) {
    await page.waitForFunction(id => {
      const node = document.getElementById(id);
      if (!node) return false;
      const box = node.getBoundingClientRect();
      return node.contains(document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2));
    }, await action.getAttribute('id'));
  }
  await pathEntry.press('Tab');
  await browse.and(page.locator(':focus')).waitFor();
  assert.equal(await pathEntry.inputValue(), typedPath);
  assert.ok(await pathEntry.evaluate(input => {
    const style = getComputedStyle(input);
    const context = document.createElement('canvas').getContext('2d');
    context.font = style.font;
    return context.measureText(input.value).width <= input.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
  }), 'The typed path is readable at once after moving focus');
  for (const action of [addDirectory, clearPath]) {
    assert.ok(await action.evaluate(button => {
      const port = button.closest('[data-surface-role="dialog-body"]').getBoundingClientRect();
      const box = button.getBoundingClientRect();
      return box.top >= port.top && box.bottom <= port.bottom + 1;
    }), 'Both actions for the pending path remain visible');
  }
  await addDirectory.click();
  await project.getByText('找不到这个目录，请检查路径。', { exact: true }).waitFor();
  await pathEntry.and(page.locator(':focus')).waitFor();
  assert.equal(await pathEntry.inputValue(), typedPath);
  assert.ok(await name.evaluate(input => {
    const body = input.closest('[data-surface-role="dialog-body"]').getBoundingClientRect();
    const bounds = input.getBoundingClientRect();
    return bounds.top >= body.top - 1 && bounds.bottom <= body.bottom + 1;
  }), 'A directory error does not leave the project name half visible');
  assert.equal(await project.getByText('主目录', { exact: true }).count(), 0);
  await clearPath.click();
  assert.equal(await pathEntry.inputValue(), '');
  await pathEntry.fill(directory);
  await addDirectory.click();
  const addedDirectory = project.locator('[data-semantic-key="workspace-member-heading"]')
    .getByText('Previous directory', { exact: true });
  await addedDirectory.waitFor();
  assert.equal(await project.getByRole('textbox', { name: '添加另一个目录', exact: true }).inputValue(), '');
  await project.getByRole('button', { name: '移除目录', exact: true }).click();
  await addedDirectory.waitFor({ state: 'hidden' });
  await browse.click();
  await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));

  const picker = page.getByRole('dialog', { name: '选择 Selvedge 主机上的目录', exact: true });
  const location = picker.getByRole('textbox', { name: '目录路径', exact: true });
  const up = picker.getByRole('button', { name: '上一级', exact: true });
  const go = picker.getByRole('button', { name: '前往', exact: true });
  const choose = picker.getByRole('button', { name: '使用此目录', exact: true });
  const previous = picker.getByRole('button', { name: '返回上一个可用目录', exact: true });
  const child = picker.getByRole('button', { name: 'Visible child', exact: true });
  const loading = picker.getByRole('status').filter({ hasText: '正在读取目录…' });
  const missingMessage = '找不到这个目录，请检查路径。';
  const failure = message => picker.getByRole('alert').filter({ hasText: message });
  const empty = picker.getByRole('status').filter({ hasText: '此目录没有子目录。' });
  const addressFocused = () => location.evaluate(input => document.activeElement === input);
  await up.waitFor();
  const pickerId = await picker.getAttribute('id');
  for (const width of [320, 1280]) {
    await page.setViewportSize({ width, height: 720 });
    await page.waitForFunction(({ id, narrow }) =>
      (document.getElementById(id).getBoundingClientRect().width <= 320) === narrow,
    { id: pickerId, narrow: width === 320 });
    const [parent, address, forward] = await Promise.all([up.boundingBox(), location.boundingBox(), go.boundingBox()]);
    assert.ok(parent && address && forward && parent.x + parent.width <= address.x &&
      address.x + address.width <= forward.x && forward.x + forward.width <= width);
    const center = box => box.y + box.height / 2;
    assert.ok(Math.abs(center(parent) - center(address)) < 8 && Math.abs(center(address) - center(forward)) < 8,
      'Parent, current path and Go share one navigation row');
  }
  const listingResponse = address => page.waitForResponse(response => response.url().endsWith('/api/browser/observation')
    && response.request().postDataJSON()?.kind === 'browse-directories'
    && response.request().postDataJSON().path === address);
  await choose.waitFor();
  const geometry = () => picker.evaluate(async dialog => {
    await new Promise(resolve => requestAnimationFrame(resolve));
    const box = element => {
      const { x, y } = element.getBoundingClientRect();
      return { x: Math.round(x), y: Math.round(y) };
    };
    return {
      heading: box(dialog.querySelector('h2')),
      address: box(dialog.querySelector('input')),
      confirmation: box(Array.from(dialog.querySelectorAll('button'))
        .find(button => button.getAttribute('aria-label') === '使用此目录')),
    };
  });
  const baseline = await geometry();
  async function assertStableFrame() {
    const current = await geometry();
    assert.deepEqual(current, baseline, 'The dialog heading, path field and confirmation keep their positions');
  }

  const entered = `${directory}/.`;
  const observed = Promise.withResolvers(), release = Promise.withResolvers();
  let interrupted = false;
  t.after(() => release.resolve());
  await page.route('**/api/browser/observation', async route => {
    const request = route.request().postDataJSON();
    if (request?.kind !== 'browse-directories') return route.continue();
    if (!interrupted && request.path === corrected) {
      interrupted = true;
      return route.abort('failed');
    }
    if (request.path !== entered) return route.continue();
    const response = await route.fetch();
    observed.resolve(await response.json());
    await release.promise;
    await route.fulfill({ response });
  });
  await location.fill(entered);
  await location.press('Enter');
  assert.equal((await observed.promise).path, directory);
  await loading.waitFor();
  assert.equal(await choose.isDisabled(), true);
  await assertStableFrame();
  assert.equal(await empty.count(), 0, 'An unresolved listing does not appear empty');
  await location.fill(missing);
  release.resolve();
  await child.waitFor();
  assert.equal(await location.inputValue(), missing, 'A listing receipt cannot overwrite a newer address edit');
  assert.equal(await choose.isDisabled(), true, 'An edited address cannot confirm the earlier listing');

  const missingResponse = listingResponse(missing);
  await go.click();
  const missingOutcome = await (await missingResponse).json();
  assert.equal(missingOutcome.ok, false);
  assert.equal(typeof missingOutcome.error, 'string');
  assert.equal(missingOutcome.errno, 'ENOENT');
  assert.equal(await failure(missingMessage).innerText(), missingMessage);
  assert.equal(await choose.isDisabled(), true);
  await assertStableFrame();
  assert.equal(await empty.count(), 0, 'A failed listing does not appear empty');
  assert.equal(await location.inputValue(), missing);
  assert.equal(await location.isEditable(), true);
  assert.equal(await addressFocused(), true);
  assert.equal(await go.isEnabled(), true);
  assert.equal(await picker.getByRole('button', { name: '重试', exact: true }).count(), 0);

  const anotherMissing = path.join(directory, 'Another missing directory');
  const anotherResponse = listingResponse(anotherMissing);
  await location.fill(anotherMissing);
  await location.press('Enter');
  await anotherResponse;
  await failure(missingMessage).waitFor();
  const returnRequest = page.waitForRequest(request => {
    if (!request.url().endsWith('/api/browser/observation')) return false;
    const body = request.postDataJSON();
    return body?.kind === 'browse-directories' && body.path === directory;
  });
  await previous.press('Enter');
  await returnRequest;
  await child.waitFor();
  await assertStableFrame();
  assert.equal(await choose.isEnabled(), true);
  assert.equal(await location.inputValue(), directory);
  assert.equal(await addressFocused(), true);

  const fileMessage = '这个路径不是目录。';
  const fileResponse = listingResponse(file);
  await location.fill(file);
  await location.press('Enter');
  assert.equal((await (await fileResponse).json()).errno, 'ENOTDIR');
  assert.equal(await failure(fileMessage).innerText(), fileMessage);
  assert.equal(await location.inputValue(), file);

  const transportMessage = '无法读取目录，请检查路径或稍后再试。';
  await location.fill(corrected);
  await location.press('Enter');
  assert.equal(await failure(transportMessage).innerText(), transportMessage);
  assert.equal(await location.inputValue(), corrected);
  await location.press('Enter');
  await empty.waitFor();
  await choose.click();
  await picker.waitFor({ state: 'hidden' });
  await project.getByRole('region', { name: corrected, exact: true }).waitFor();
  assert.equal(await browse.evaluate(button => document.activeElement === button), true);
  await project.getByRole('button', { name: '创建项目', exact: true }).click();
  await project.waitFor({ state: 'hidden' });
  const [saved] = await command({ op: 'list_projects' });
  assert.equal(saved.name, '目录恢复测试');
  assert.deepEqual(saved.workspace, { roots: [corrected], primary_root: corrected });
});

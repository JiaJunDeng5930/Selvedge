import { startChatgptPeer } from '../../tests/fixtures/chatgpt-peer.mjs';
import { interactiveMarkdownFixture } from '../../tests/fixtures/interactive-markdown.mjs';
import { capture, launchBrowser, setViewport, viewports } from './capture.mjs';

const effortModel = 'screenshot-effort-model';

const permissionSections = [
  ['审批方式', 'permissions-policy'],
  ['文件系统权限', 'permissions-filesystem'],
  ['联网权限', 'permissions-network'],
];

const key = name => `[data-semantic-key="${name}"]`;

async function captureViewport(browser, url, viewport) {
  const page = await browser.newPage({ viewport: { width: viewport.width, height: viewport.height } });
  const errors = [];
  page.on('pageerror', error => errors.push(error));
  page.setDefaultTimeout(10000);
  try {
    await page.goto(url);
    const main = page.getByRole('main');
    await main.waitFor();
    await setViewport(page, viewport);
    const modal = page.locator('dialog:modal').last();
    const button = name => modal.getByRole('button', { name, exact: true });
    const open = name => main.locator(key(`composer/${name}`)).click();
    const modelSummary = modal.getByRole('button', { name: /^选择模型 ·/ });
    const modelChoice = name => modal.getByRole('menuitemradio', { name, exact: true });

    async function closeLayers(name) {
      for (let depth = 0; depth < 5 && await modal.isVisible(); depth++) await page.keyboard.press('Escape');
      if (await modal.isVisible()) throw new Error(`${name} did not close`);
    }

    async function snap(state, region = modal) {
      await region.waitFor();
      await page.mouse.move(1, 1);
      await capture(page, state, viewport);
      if (region === main && state !== 'creation') return;
      const scroll = await region.evaluateHandle(root =>
        [root, ...root.querySelectorAll('[data-surface-role="dialog-body"]')].find(box =>
          box.scrollHeight > box.clientHeight + 8 && /^(auto|scroll)$/.test(getComputedStyle(box).overflowY),
        ) ?? null);
      try {
        const original = await scroll.evaluate(box => {
          if (!box) return null;
          const top = box.scrollTop;
          box.scrollTop = box.scrollHeight;
          return box.scrollTop === top ? null : top;
        });
        if (original !== null) {
          await capture(page, state, viewport, 'bottom');
          await scroll.evaluate((box, top) => { box.scrollTop = top; }, original);
        }
      } finally {
        await scroll.dispose();
      }
    }

    await open('model');
    await modelSummary.or(modelChoice('echo')).waitFor();
    if (await modelSummary.isVisible()) await modelSummary.click();
    await modelChoice('echo').click();
    await closeLayers('model');
    await main.getByRole('combobox', { name: 'Task', exact: true }).focus();
    await snap('creation', main);

    await open('permissions');
    await snap('permissions');
    await button('自定义权限…').click();
    await snap('permissions-custom');
    for (const [label, state] of permissionSections) {
      await button(label).click();
      await snap(state);
      await button('返回').click();
    }
    await button('配置来源…').click();
    await snap('permissions-source');
    await closeLayers('permissions');

    await open('model');
    await modelChoice(effortModel).waitFor();
    await snap('model');
    await modelChoice(effortModel).click();
    await modal.getByRole('slider', { name: '推理强度', exact: true }).waitFor();
    await snap('model-effort');
    await modelSummary.click();
    await button('模型设置').click();
    await snap('model-settings');
    await button('配置来源…').click();
    await snap('model-source');
    await closeLayers('model');

    await open('workspace');
    await snap('task-environment-options');
    await modal.locator('button[data-logical-key="composer/workspace"]').click();
    await snap('workspace');
    await button('浏览…').click();
    await modal.getByRole('textbox', { name: '目录路径', exact: true }).waitFor();
    await snap('directory');
    await closeLayers('workspace');

    await open('project');
    await snap('project');
    const search = modal.getByRole('searchbox', { name: '搜索项目', exact: true });
    await search.fill('Documentation');
    await snap('project-search');
    await search.fill('');
    await button('新建项目').click();
    await snap('project-editor');
    await closeLayers('project');
    if (errors.length) throw new AggregateError(errors, `Page errors at ${viewport.id}`);
  } finally {
    await page.close();
  }
}

const account = await startChatgptPeer();
try {
  account.options.respond = (entry, response) => {
    if (new URL(entry.url, account.address).pathname !== '/v1/models') {
      throw new Error(`Unexpected model request during screenshot capture: ${entry.url}`);
    }
    response.writeHead(200, { 'content-type': 'application/json' });
    response.end(JSON.stringify({ models: [{ slug: effortModel, display_name: 'Screenshot model',
      visibility: 'list', context_window: 128000, effective_context_window_percent: 100,
      default_reasoning_level: 'medium', supported_reasoning_levels: ['low', 'medium', 'high'].map(effort => ({ effort })),
    }] }));
  };
  const fixture = await interactiveMarkdownFixture({ account });
  try {
    const { reply } = await fixture.command({
      op: 'create_project', name: 'Documentation and onboarding',
      workspace: { roots: [fixture.root], primary_root: fixture.root },
    });
    if (!reply.ok) throw new Error(`Could not seed the project chooser: ${JSON.stringify(reply)}`);
    const browser = await launchBrowser();
    try {
      const failures = [];
      for (const viewport of viewports) {
        try {
          await captureViewport(browser, fixture.running.url, viewport);
        } catch (error) {
          // DEFENSE: A changed browser control can stop one viewport's flow.
          // Keep that failure visible and continue the independent viewports.
          console.error(`${viewport.id}:`, error);
          failures.push(error);
        }
      }
      if (failures.length) throw new AggregateError(failures, 'Property screenshots incomplete');
    } finally {
      await browser.close();
    }
  } finally {
    await fixture.close();
  }
} finally {
  await account.close();
}

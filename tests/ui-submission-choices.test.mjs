import test from 'node:test';
import assert from 'node:assert/strict';
import { browserFixture } from './fixtures/browser.mjs';

test('the Task model picker switches between its model list and effort control at every viewport', async t => {
  const fixture = await browserFixture(t, { images: true });
  const { page, upstream } = fixture;
  const respond = upstream.options.respond;
  const models = [
    { slug: 'image-fixture', display_name: 'Image fixture', visibility: 'list',
      context_window: 128000, effective_context_window_percent: 100,
      default_reasoning_level: 'medium',
      supported_reasoning_levels: ['minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'].map(effort => ({ effort })) },
    ...Array.from({ length: 12 }, (_, index) => ({
      slug: `model-fixture-${index + 1}`, display_name: `Model ${index + 1}`, visibility: 'list',
      context_window: 128000, effective_context_window_percent: 100,
      default_reasoning_level: 'medium',
      supported_reasoning_levels: ['minimal', 'low', 'medium', 'high', 'xhigh'].map(effort => ({ effort })),
    })),
    { slug: 'codex-auto-review', display_name: 'Codex auto review', visibility: 'list',
      context_window: 128000, effective_context_window_percent: 100,
      default_reasoning_level: 'medium', supported_reasoning_levels: [{ effort: 'medium' }] },
  ];
  upstream.options.respond = async (entry, response) => {
    if (new URL(entry.url, upstream.address).pathname === '/v1/models') {
      response.writeHead(200, { 'content-type': 'application/json' });
      response.end(JSON.stringify({ models }));
      return;
    }
    return respond(entry, response);
  };

  const refresh = await fetch(`${fixture.running.address}/api/accounts/refresh`, {
    method: 'POST',
    headers: { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' },
    body: '{}',
  });
  assert.equal(refresh.status, 200, await refresh.clone().text());
  const catalog = await refresh.json();
  assert.equal(catalog.ok, true, JSON.stringify(catalog));
  assert.ok(catalog.result.profiles.some(profile =>
    profile.provider === 'chatgpt' && profile.name === 'codex-auto-review'),
  'The ChatGPT connection must advertise the hidden review model before checking the Task picker');

  await page.reload();
  await page.getByRole('navigation', { name: 'Global navigation', exact: true }).waitFor();
  const trigger = page.getByRole('button', { name: /^模型:/ });
  const picker = page.getByRole('dialog', { name: '模型', exact: true });
  const draft = page.getByRole('combobox', { name: 'Task', exact: true });
  await draft.fill('Keep this draft while choosing a model.');
  const search = picker.getByRole('searchbox', { name: '搜索模型' });
  const model = name => picker.getByRole('menuitemradio', { name, exact: true });
  const catalogBox = picker.locator('[data-semantic-key="model-picker-models"]');
  const summary = picker.getByRole('button', { name: /^选择模型 ·/ });
  const effort = picker.getByRole('slider', { name: '推理强度' });
  const waitForClearTitle = () => page.waitForFunction(() => {
    const heading = document.querySelector('[data-semantic-key="creation/title"]');
    const menu = document.querySelector('dialog[aria-label="模型"][open]')?.getBoundingClientRect();
    if (!heading || !menu) return false;
    const title = document.createRange();
    title.selectNodeContents(heading);
    const text = title.getBoundingClientRect();
    return text.width > 0 && text.height > 0 && (text.right <= menu.left || text.left >= menu.right ||
      text.bottom <= menu.top || text.top >= menu.bottom);
  });

  await trigger.hover();
  assert.match(await trigger.evaluate(button => getComputedStyle(button, '::after').content), /^(none|normal)$/);
  assert.equal(await trigger.locator('[title]').count(), 0);
  assert.equal(await trigger.getAttribute('title'), null);
  await trigger.click();
  await Promise.any([summary.waitFor(), catalogBox.waitFor()]);
  if (await summary.isVisible()) await summary.click();
  await catalogBox.waitFor();
  await waitForClearTitle();
  await effort.waitFor({ state: 'hidden' });
  const profileNames = await catalogBox.getByRole('menuitemradio').evaluateAll(options =>
    options.map(option => option.getAttribute('aria-label')));
  assert.ok(profileNames.includes('image-fixture'),
    'The ordinary Task picker should still offer a visible ChatGPT model');
  assert.ok(!profileNames.includes('codex-auto-review'),
    'The hidden ChatGPT auto-review model must not be offered as a Task model');
  await search.fill('a-model-that-does-not-exist');
  await picker.getByText('没有匹配项。请修改或清除关键词。', { exact: true }).waitFor();
  await search.fill('');
  await model('image-fixture').click();
  await summary.waitFor();
  await effort.waitFor();
  assert.equal(await effort.getAttribute('aria-valuetext'), '默认');
  assert.equal(await effort.getAttribute('max'), '7');

  for (const [width, height] of [[1280, 900], [760, 390], [320, 760], [390, 760]]) {
    await page.setViewportSize({ width, height });
    await summary.waitFor();
    await catalogBox.waitFor({ state: 'hidden' });
    const portrait = height > width;
    await page.waitForFunction(portrait => {
      const box = document.querySelector('dialog[aria-label="模型"][open]')?.getBoundingClientRect();
      return box && box.left >= 0 && box.right <= innerWidth + 1 && box.top >= 0 &&
        box.height < 190 && (portrait
          ? box.width > innerWidth - 36 && innerHeight - box.bottom < 24
          : box.width < 340 && box.bottom <= innerHeight);
    }, portrait);
    if (!portrait) await waitForClearTitle();
    const track = await effort.boundingBox();
    assert.ok(track && track.width > 200 && track.height >= (portrait ? 44 : 30));
  }

  await page.keyboard.press('Escape');
  await page.setViewportSize({ width: 900, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await trigger.click();
  await page.waitForFunction(() => {
    const track = document.querySelector('dialog[open] input[data-model-effort-range]');
    if (!track) return false;
    const labels = track.closest('dialog').querySelector('[data-model-effort-labels]');
    const dialog = track.closest('dialog').getBoundingClientRect();
    const rect = track.getBoundingClientRect();
    const hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
    return hit === track && rect.top >= dialog.top && labels.getBoundingClientRect().bottom <= dialog.bottom;
  });
  const largeTrack = await effort.boundingBox();
  await page.mouse.click(largeTrack.x + largeTrack.width - 10, largeTrack.y + largeTrack.height / 2);
  await effort.and(page.locator('[aria-valuetext="最高"]')).waitFor();

  await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
  await page.setViewportSize({ width: 1440, height: 900 });
  await effort.focus();
  await page.keyboard.press('End');
  await page.waitForFunction(() =>
    document.querySelector('input[data-model-effort-range]')?.getAttribute('aria-valuetext') === '最高');
  assert.match(await summary.innerText(), /image-fixture\s*最高/u);
  await page.keyboard.press('ArrowLeft');
  await page.waitForFunction(() =>
    document.querySelector('input[data-model-effort-range]')?.getAttribute('aria-valuetext') === '极高');
  assert.match(await summary.innerText(), /image-fixture\s*极高/u);
  const readout = summary.locator('[data-semantic-key="current-effort"]');
  const currentSize = await readout.evaluate(node => getComputedStyle(node).fontSize);
  const bounds = await effort.boundingBox();
  const y = bounds.y + bounds.height / 2;
  await page.mouse.move(bounds.x + bounds.width - 15, y);
  await page.mouse.down();
  await page.mouse.move(bounds.x + 15, y, { steps: 5 });
  await page.waitForFunction(() =>
    document.querySelector('input[data-model-effort-range]')?.getAttribute('aria-valuetext') === '默认');
  assert.equal(await readout.evaluate(node => getComputedStyle(node, '::after').fontSize), currentSize);
  await page.mouse.up();
  await summary.getByText('默认', { exact: true }).waitFor();
  const settled = await effort.boundingBox();
  assert.ok(Math.abs(settled.x - bounds.x) <= 1 && Math.abs(settled.y - bounds.y) <= 1,
    'Changing reasoning effort keeps the slider under the pointer');

  // Returning to the current value can end a drag without a native change event.
  const current = settled.x + 15;
  await page.mouse.move(current, y);
  await page.mouse.down();
  await page.mouse.move(settled.x + settled.width - 15, y, { steps: 5 });
  await page.mouse.move(current, y, { steps: 5 });
  await page.mouse.up();
  await readout.and(page.locator(':not([data-effort-preview])')).waitFor();
  assert.equal(await effort.getAttribute('aria-valuetext'), '默认');

  await summary.click();
  await catalogBox.waitFor();
  await search.waitFor();
  await effort.waitFor({ state: 'hidden' });
  const searchBeforeScroll = await search.boundingBox();
  assert.ok((await catalogBox.getByRole('menuitemradio').count()) > 10);
  await catalogBox.evaluate(node => { node.scrollTop = node.scrollHeight; });
  assert.ok(await catalogBox.evaluate(node => node.scrollTop > 0), 'The long catalog has its own scroll area');
  assert.deepEqual(await search.boundingBox(), searchBeforeScroll, 'The search stays above the scrolling list');
  await picker.getByRole('button', { name: '返回推理强度' }).click();
  await summary.waitFor();
  assert.equal(await effort.getAttribute('aria-valuetext'), '默认');
  await summary.click();
  await search.fill('model-fixture-12');
  await model('model-fixture-1').waitFor({ state: 'hidden' });
  assert.equal(await search.inputValue(), 'model-fixture-12');
  await model('model-fixture-12').click();
  await summary.getByText('model-fixture-12', { exact: true }).waitFor();
  await page.keyboard.press('Escape');
  await picker.waitFor({ state: 'hidden' });
  assert.match(await trigger.getAttribute('aria-label'), /model-fixture-12/);
  assert.equal(await draft.inputValue(), 'Keep this draft while choosing a model.');
});

import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { browserFixture } from './fixtures/browser.mjs';
import { taskIdle } from './support.mjs';

const taskEntry = (page, id) => page.getByRole('navigation', { name: 'Task tree', exact: true })
  .locator(`[data-task-id="${id}"] > [data-task-tree-row] > button[data-semantic-key="open"]`);

test('editing, sending and scoped search stay responsive in a thousand-conversation workspace', { timeout: 120000 }, async t => {
  const { page, command, running, root } = await browserFixture(t);
  const prompt = 'The selected conversation in a retained workspace.';
  const { task_id: selected } = await command({ op: 'create', profile: 'demo', message: prompt });
  await taskIdle(running.service, selected);
  const projectRoot = path.join(root, 'Research notes');
  await mkdir(projectRoot);
  const { project_id } = await command({
    op: 'create_project', name: 'Research notes', workspace: { roots: [projectRoot] },
  });
  const { task_id: scoped } = await command({
    op: 'create', profile: 'demo', settings: { project_id }, message: 'Keep this scoped research note.',
  });
  await taskIdle(running.service, scoped);
  const input = 'Keep this exact draft.';
  async function sampleAtSize(earlier, size) {
    await page.goto('about:blank');
    for (let count = earlier; count < size; count++) await command({ op: 'create_idle', profile: 'demo' });

    await page.goto(running.url);
    await taskEntry(page, selected).click();
    const composer = page.getByRole('main').getByRole('combobox', { name: 'Message', exact: true });
    await composer.fill('');
    await composer.focus();
    await composer.evaluate(element => {
      globalThis.scaleInputTimes = [];
      document.addEventListener('input', event => {
        if (event.target !== element) return;
        const started = performance.now();
        requestAnimationFrame(() => globalThis.scaleInputTimes.push(performance.now() - started));
      }, true);
    });
    for (const [index, character] of Array.from(input).entries()) {
      await page.keyboard.insertText(character);
      await page.waitForFunction(index => globalThis.scaleInputTimes.length > index, index);
    }
    assert.equal(await composer.inputValue(), input);
    const samples = await page.evaluate(() => globalThis.scaleInputTimes.slice(4).sort((a, b) => a - b));
    const searches = [];
    for (let sample = 0; sample < 29; sample++) {
      const started = performance.now();
      const result = await command({ op: 'search_history', project_id, query: 'scoped research note' });
      searches.push(performance.now() - started);
      assert.ok(result.hits.some(hit => hit.task.id === scoped && hit.role === 'user'));
      assert.ok(result.hits.every(hit => hit.task.id === scoped));
    }
    const searchSamples = searches.slice(5).sort((a, b) => a - b);
    return {
      typing: samples[Math.ceil(samples.length * 0.9) - 1],
      search: searchSamples[Math.ceil(searchSamples.length * 0.9) - 1],
    };
  }

  const baseline = await sampleAtSize(2, 16);
  const populated = await sampleAtSize(16, 1024);
  assert.ok(populated.typing < 100 && populated.typing < baseline.typing + 45,
    `P90 input-to-frame latency went from ${baseline.typing.toFixed(1)} ms to ${populated.typing.toFixed(1)} ms`);
  assert.ok(populated.search < baseline.search + 5,
    `P90 scoped search latency went from ${baseline.search.toFixed(1)} ms to ${populated.search.toFixed(1)} ms`);
  await page.getByRole('button', { name: '发送', exact: true }).click();
  const committed = await taskIdle(running.service, selected);
  assert.ok(JSON.stringify(committed.messages).includes(input), 'The browser submits the draft to its selected conversation');
});

test('a long fragmented reply reaches the browser and the journal within the streamed reply budget', { timeout: 120000 }, async t => {
  const fixture = await browserFixture(t);
  const { page, command, running } = fixture;
  const prompt = 'Stream the long report.';
  const { task_id: task } = await command({ op: 'create', profile: fixture.profile, message: prompt });
  await taskEntry(page, task).click();
  const requestDeadline = Date.now() + 10000;
  while (!fixture.requests[0] && Date.now() < requestDeadline) await delay(10);
  assert.ok(fixture.requests[0], 'The conversation reaches the provider');

  const reading = page.getByRole('region', { name: 'Conversation', exact: true });
  const opening = 'The report starts here.';
  fixture.emit(0, `${opening}\n\n`);
  await reading.getByText(opening, { exact: true }).waitFor();
  const paragraphs = Array.from({ length: 1536 }, (_, index) =>
    `Report item ${index + 1}. ${'Compare the result with the original record 六 七 八. '.repeat(9)}`);
  const source = `${paragraphs.join('\n\n')}\n\n`;
  const end = 'The full report is available.';

  // The budget is for the burst after the stream is mounted. Provider
  // inference, session setup and navigation do not enter this measurement.
  const started = performance.now();
  for (let index = 0; index < paragraphs.length; index++) {
    fixture.emit(0, source.slice(Math.floor(index * source.length / paragraphs.length),
      Math.floor((index + 1) * source.length / paragraphs.length)));
  }
  fixture.emit(0, `${end}\n\n`);
  await reading.getByText(end, { exact: true }).waitFor({ timeout: 4500 });
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => resolve())));
  assert.ok(performance.now() - started < 5000, 'A visible streamed reply must stay responsive as its accumulated prefix grows');
  fixture.finish(0);
  const committed = await taskIdle(running.service, task);
  assert.ok(performance.now() - started < 8000, 'The complete report must become durable within the same response budget');
  const rendered = await reading.locator('p').allTextContents();
  const report = rendered.filter(text => text.startsWith('Report item '));
  assert.equal(report.length, paragraphs.length);
  assert.equal(report.findIndex((text, index) => text !== paragraphs[index]), -1, 'First incorrect report paragraph');
  assert.equal(rendered.filter(text => text === end).length, 1);
  const stored = committed.messages.find(message => message.role === 'model_context' && message.content.item?.role === 'assistant');
  assert.ok(stored?.content.item.content[0]?.text === `${opening}\n\n${source}${end}\n\n`,
    'The committed provider item contains the exact streamed reply');
});

test('opening and continuing a long committed conversation stays within the reading budget', { timeout: 120000 }, async t => {
  const fixture = await browserFixture(t);
  const { page, command, running } = fixture;
  const reading = page.getByRole('region', { name: 'Conversation', exact: true });

  async function openHistory(size) {
    await page.goto('about:blank');
    const requestIndex = fixture.requests.length;
    const { task_id: task } = await command({
      op: 'create', profile: fixture.profile, message: 'Read the stored report.',
    });
    const deadline = Date.now() + 10000;
    while (!fixture.requests[requestIndex] && Date.now() < deadline) await delay(10);
    assert.ok(fixture.requests[requestIndex], 'The conversation reaches the provider');
    const paragraphs = Array.from({ length: size }, (_, index) => `Stored report item ${index + 1}.`);
    fixture.finish(requestIndex, { output: paragraphs.map((text, index) => ({
      id: `msg_${requestIndex}_${index}`, type: 'message', role: 'assistant',
      content: [{ type: 'output_text', text }],
    })) });
    await taskIdle(running.service, task, 60000);

    const query = { op: 'search_history', query: 'Stored report item', limit: 1 };
    const searches = [];
    let nextPage;
    for (let sample = 0; sample < 17; sample++) {
      const started = performance.now();
      const result = await command(query);
      searches.push(performance.now() - started);
      assert.equal(result.hits.length, 1);
      assert.equal(result.hits[0].task.id, task);
      assert.ok(result.hits[0].snippet.includes(paragraphs.at(-1)));
      assert.equal(result.has_more, true);
      nextPage = result.next_after;
    }
    const following = await command({ ...query, after: nextPage });
    assert.equal(following.hits[0].task.id, task);
    assert.ok(following.hits[0].snippet.includes(paragraphs.at(-2)));
    const search = searches.slice(3).sort((a, b) => a - b)[12];

    await page.goto(running.url);
    const entry = taskEntry(page, task);
    await entry.evaluate((button, latest) => {
      globalThis.historyOpened = new Promise(resolve => {
        button.addEventListener('click', () => {
          const started = performance.now();
          const observer = new MutationObserver(records => {
            const published = records.some(record =>
              (record.type === 'characterData' && record.target.textContent === latest) ||
              Array.from(record.addedNodes).some(node => node.textContent?.includes(latest)));
            if (published) {
              observer.disconnect();
              requestAnimationFrame(() => resolve(performance.now() - started));
            }
          });
          observer.observe(document.getElementById('surface'), {
            subtree: true, childList: true, characterData: true,
          });
        }, { capture: true, once: true });
      });
    }, paragraphs.at(-1));
    await entry.click();
    const last = reading.getByText(paragraphs.at(-1), { exact: true });
    await last.waitFor({ timeout: 6000 });
    const elapsed = await page.evaluate(() => globalThis.historyOpened);
    const visibleHistory = await reading.getByText(/^Stored report item \d+\.$/).allTextContents();
    assert.deepEqual(visibleHistory.slice(-8), paragraphs.slice(-8));
    return { task, elapsed, search };
  }

  const small = await openHistory(64);
  const large = await openHistory(2048);
  assert.ok(large.elapsed < 3500,
    `Opening history took ${small.elapsed.toFixed(0)} ms for 64 messages and ${large.elapsed.toFixed(0)} ms for 2048 messages`);
  assert.ok(large.search < small.search + 15,
    `P90 first-page search latency went from ${small.search.toFixed(1)} ms to ${large.search.toFixed(1)} ms`);

  const next = fixture.requests.length;
  await command({ op: 'send', task_id: large.task, message: 'Continue the stored report.' });
  const deadline = Date.now() + 10000;
  while (!fixture.requests[next] && Date.now() < deadline) await delay(10);
  assert.ok(fixture.requests[next], 'The follow-up reaches the provider');
  const preview = 'Here is the next part of the report.';
  await page.evaluate(text => {
    globalThis.followUpPainted = false;
    const observer = new MutationObserver(records => {
      const published = records.some(record =>
        (record.type === 'characterData' && record.target.textContent === text) ||
        Array.from(record.addedNodes).some(node => node.textContent?.includes(text)));
      if (published) {
        observer.disconnect();
        requestAnimationFrame(() => { globalThis.followUpPainted = true; });
      }
    });
    observer.observe(document.getElementById('surface'), { subtree: true, childList: true, characterData: true });
  }, preview);
  const started = performance.now();
  fixture.emit(next, `${preview}\n\n`);
  await page.waitForFunction(() => globalThis.followUpPainted, null, { timeout: 3500 });
  const elapsed = performance.now() - started;
  assert.ok(elapsed < 2200, `The first visible follow-up fragment took ${elapsed.toFixed(0)} ms`);
  await reading.getByText(preview, { exact: true }).waitFor();
  fixture.finish(next);
  await taskIdle(running.service, large.task, 60000);
});

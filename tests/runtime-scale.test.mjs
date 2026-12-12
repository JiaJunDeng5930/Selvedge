import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { DatabaseSync } from 'node:sqlite';
import { browserFixture } from './fixtures/browser.mjs';
import { interactiveMarkdownFixture } from './fixtures/interactive-markdown.mjs';
import { taskIdle } from './support.mjs';

const taskEntry = (page, id) => page.getByRole('navigation', { name: 'Task tree', exact: true })
  .locator(`[data-task-id="${id}"] > [data-task-tree-row] > button[data-semantic-key="open"]`);

test('archiving a Workflow stays responsive with completed conversations under automatic compaction', { timeout: 120000 }, async t => {
  const fixture = await interactiveMarkdownFixture({ compaction: {
    enabled: true, background_percent: 65, blocking_percent: 90, idle_lead_ms: 60000,
    targets: [{ profile: 'interactive', window_tokens: 8192, output_reserve_tokens: 1024,
      cache_ttl_ms: null, method: 'summary' }],
  } });
  t.after(() => fixture.close());
  const headers = { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' };
  async function command(input) {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers, body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply).slice(0, 400));
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  }
  const { workflow_id } = await command({ op: 'create_workflow', name: 'Selected Workflow',
    nodes: [{ key: 'start', kind: 'entrance' }, { key: 'finish', kind: 'exit' }],
    connections: [{ key: 'complete', source: 'start', target: 'finish' }],
  });
  let archived = false;
  async function archiveTime() {
    const samples = [];
    for (let sample = 0; sample < 18; sample++) {
      const started = performance.now();
      archived = !archived;
      await command({ op: 'set_workflow_archived', workflow_id, archived });
      samples.push(performance.now() - started);
    }
    return samples.slice(3).toSorted((left, right) => left - right)[7];
  }
  const small = await archiveTime();

  for (let index = 0; index < 256; index++) {
    const request = fixture.requests.length;
    const { task_id } = await command({ op: 'create', profile: 'interactive', message: 'Complete the measured task.' });
    const deadline = Date.now() + 10000;
    while (!fixture.requests[request] && Date.now() < deadline) await delay(5);
    assert.ok(fixture.requests[request]);
    fixture.finish(request, { text: 'The short conversation is complete.' });
    await taskIdle(fixture.running.service, task_id, 30000);
  }
  const response = await fetch(`${fixture.running.address}/api/browser/state`, { headers });
  assert.equal(response.status, 200);
  const { program } = await response.json();
  assert.equal(program.compaction.tasks.length, 256);
  assert.ok(program.compaction.tasks.every(entry => entry.state === 'idle'));
  const large = await archiveTime();
  assert.ok(large < 4 * small + 8,
    `Workflow archive took ${small.toFixed(1)} ms before and ${large.toFixed(1)} ms after the completed conversations`);
});

test('saving a context summary stays responsive after thousands of completed tool calls', { timeout: 120000 }, async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());
  const headers = { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' };
  async function command(input) {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers, body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply).slice(0, 400));
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  }
  async function providerRequest(index) {
    const deadline = Date.now() + 10000;
    while (!fixture.requests[index] && Date.now() < deadline) await delay(5);
    assert.ok(fixture.requests[index], 'The model receives the settled tool results');
    return fixture.requests[index];
  }
  async function summarize(calls) {
    let request = fixture.requests.length;
    const { task_id } = await command({ op: 'create', profile: 'interactive', message: 'Check the available Work.' });
    await providerRequest(request);
    const batchSize = 256;
    for (let start = 0; start < calls; start += batchSize) {
      const count = Math.min(batchSize, calls - start);
      const output = Array.from({ length: count }, (_, index) => ({
        id: `fc_${task_id}_${start + index}`, type: 'function_call',
        name: 'list_works', call_id: `works_${task_id}_${start + index}`, arguments: '{}',
      }));
      fixture.finish(request, { output });
      const next = await providerRequest(++request);
      const results = next.input.input.filter(item => item.type === 'function_call_output');
      assert.equal(results.length, start + count);
      const resultsById = new Map(results.map(item => [item.call_id, item.output]));
      for (const invocation of output) {
        const result = resultsById.get(invocation.call_id);
        assert.ok(result, `Missing tool result ${invocation.call_id}`);
        assert.equal(JSON.parse(result).is_error, false);
      }
    }
    fixture.finish(request, { text: 'The Work checks are complete.' });
    const { cursor } = await taskIdle(fixture.running.service, task_id, 30000);

    const samples = [];
    const summaries = Array.from({ length: 7 }, (_, index) => `All ${calls} Work checks completed. Summary ${index + 1}.`);
    for (const summary of summaries) {
      const started = performance.now();
      await command({ op: 'compact', task_id, summary });
      samples.push(performance.now() - started);
    }
    const page = await command({ op: 'read', task_id, after: cursor, limit: summaries.length });
    assert.equal(page.cursor, cursor + summaries.length);
    assert.deepEqual(page.messages.map(message => message.role), summaries.map(() => 'context_replacement'));

    const continuation = fixture.requests.length;
    await command({ op: 'send', task_id, message: 'Continue from the Work checks.' });
    const next = await providerRequest(continuation);
    assert.ok(JSON.stringify(next.input.input).includes(summaries.at(-1)));
    assert.ok(next.input.input.every(item => item.type !== 'function_call_output'));
    fixture.finish(continuation, { text: 'The summary is available for the next turn.' });
    await taskIdle(fixture.running.service, task_id, 30000);
    return samples.toSorted((left, right) => left - right)[3];
  }

  const small = await summarize(64);
  const large = await summarize(4096);
  assert.ok(large < 6 * small + 45,
    `Saving a summary took ${small.toFixed(1)} ms with 64 tool calls and ${large.toFixed(1)} ms with 4096`);
});

test('switching, editing, sending and scoped search stay responsive in a thousand-conversation workspace', { timeout: 120000 }, async t => {
  const { page, command, running, root } = await browserFixture(t);
  const prompt = 'The selected conversation in a retained workspace.';
  const { task_id: selected } = await command({ op: 'create', profile: 'demo', message: prompt });
  await taskIdle(running.service, selected);
  const { task_id: neighbor } = await command({ op: 'create_idle', profile: 'demo' });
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
    const switches = [];
    let previous = selected;
    for (let visit = 0; visit < 14; visit++) {
      const target = visit % 2 === 0 ? neighbor : selected;
      const entry = taskEntry(page, target);
      switches.push(await entry.evaluate((button, id) => new Promise(resolve => {
        const started = performance.now();
        const observer = new MutationObserver(() => {
          if (!document.querySelector(`[data-view="main-task/${id}"] [data-composer-dock]`)) return;
          observer.disconnect();
          requestAnimationFrame(() => resolve(performance.now() - started));
        });
        observer.observe(document.getElementById('surface'), { subtree: true, childList: true });
        button.click();
      }), target));
      assert.equal(await entry.getAttribute('aria-current'), 'true');
      assert.equal(await entry.evaluate(button => button.closest('[data-task-tree-row]').dataset.revealOnLayout), 'true');
      assert.equal(await taskEntry(page, previous).getAttribute('aria-current'), 'false');
      previous = target;
    }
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
    const switchSamples = switches.slice(4).sort((a, b) => a - b);
    return {
      switch: switchSamples[Math.ceil(switchSamples.length * 0.9) - 1],
      typing: samples[Math.ceil(samples.length * 0.9) - 1],
      search: searchSamples[Math.ceil(searchSamples.length * 0.9) - 1],
    };
  }

  const baseline = await sampleAtSize(3, 16);
  const populated = await sampleAtSize(16, 1024);
  assert.ok(populated.switch < 110 && populated.switch < baseline.switch + 50,
    `P90 conversation switching latency went from ${baseline.switch.toFixed(1)} ms to ${populated.switch.toFixed(1)} ms`);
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

test('a large reply becomes durable and reaches the next model request within budget', { timeout: 120000 }, async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());

  const command = async input => {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers: { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' },
      body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply).slice(0, 400));
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  };

  async function completeReply(size) {
    const index = fixture.requests.length;
    const { task_id } = await command({ op: 'create', profile: 'interactive', message: 'Collect the report.' });
    const deadline = Date.now() + 10000;
    while (!fixture.requests[index] && Date.now() < deadline) await delay(5);
    assert.ok(fixture.requests[index]);

    const last = `Report record ${size - 1}.`;
    const output = Array.from({ length: size }, (_, item) => ({
      id: `msg_${index}_${item}`, type: 'message', role: 'assistant',
      content: [{ type: 'output_text', text: `Report record ${item}.` }],
    }));
    const started = performance.now();
    fixture.finish(index, { output });
    const { cursor } = await taskIdle(fixture.running.service, task_id, 30000);
    const page = await command({ op: 'read', task_id, after: cursor - 1, limit: 1 });
    const elapsed = performance.now() - started;
    assert.ok(cursor >= size);
    assert.equal(page.has_more, false);
    assert.equal(page.messages.length, 1);
    assert.equal(page.messages[0].content.item.content[0].text, last);
    return { task_id, cursor, elapsed, last, size, prefix: `msg_${index}_` };
  }

  const small = await completeReply(64);
  const large = await completeReply(8192);
  assert.ok(large.elapsed < small.elapsed + 3500,
    `Receiving and reading the last record took ${small.elapsed.toFixed(0)} ms with 64 records and ${large.elapsed.toFixed(0)} ms with 8,192`);

  async function readReportPage(report, position) {
    const firstRecord = report.cursor - report.size;
    const after = firstRecord + position;
    const page = await command({ op: 'read', task_id: report.task_id, after, limit: 16 });
    assert.equal(page.after, after);
    assert.equal(page.has_more, position + 16 < report.size || report.cursor < page.cursor);
    assert.deepEqual(page.messages.map(message => message.content.item.id),
      Array.from({ length: 16 }, (_, offset) => `${report.prefix}${position + offset}`));
  }

  const pagesStarted = performance.now();
  for (let page = 0; page < 64; page++) {
    await readReportPage(large, Math.floor(page * (large.size - 16) / 63));
  }
  const pagesElapsed = performance.now() - pagesStarted;
  assert.ok(pagesElapsed < 1250, `Reading 64 pages from the long report took ${pagesElapsed.toFixed(0)} ms`);

  async function timeNextRequest({ task_id, size, prefix }) {
    const samples = [];
    let cursor;
    for (let sample = 0; sample < 9; sample++) {
      const index = fixture.requests.length;
      const started = performance.now();
      await command({ op: 'send', task_id, message: 'Continue the report.' });
      const deadline = Date.now() + 10000;
      while (!fixture.requests[index] && Date.now() < deadline) await delay(5);
      const received = fixture.requests[index];
      samples.push(performance.now() - started);
      assert.ok(received, 'The model received the continuation request');
      const retained = received.input.input.filter(item => item.id?.startsWith(prefix));
      assert.equal(retained.length, size);
      assert.ok(retained.every((item, index) => item.id === `${prefix}${index}`));
      fixture.finish(index, { text: 'The continuation is committed.' });
      ({ cursor } = await taskIdle(fixture.running.service, task_id, 30000));
    }
    return { cursor, latency: samples.slice(2).toSorted((left, right) => left - right)[3] };
  }
  const smallContinuation = await timeNextRequest(small);
  const largeContinuation = await timeNextRequest(large);
  assert.ok(largeContinuation.latency < 6 * smallContinuation.latency + 125,
    `The model received the continuation in ${smallContinuation.latency.toFixed(0)} ms with 64 records and ${largeContinuation.latency.toFixed(0)} ms with 8,192`);

  await fixture.restart();
  await readReportPage(large, large.size - 17);
  const page = await command({ op: 'read', task_id: large.task_id, after: large.cursor - 1, limit: 1 });
  assert.equal(page.cursor, largeContinuation.cursor);
  assert.equal(page.messages[0].content.item.content[0].text, large.last);
});

test('a multi-item model stream settles finalized output within the reading budget', { timeout: 60000 }, async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());
  const headers = { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' };
  async function command(input) {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers, body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply).slice(0, 400));
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  }
  const event = value => `data: ${JSON.stringify(value)}\n\n`;
  async function completeStream(size) {
    const request = fixture.requests.length;
    const { task_id } = await command({ op: 'create', profile: 'interactive', message: 'Collect the finalized records.' });
    const deadline = performance.now() + 10000;
    while (!fixture.requests[request] && performance.now() < deadline) await delay(5);
    assert.ok(fixture.requests[request], 'The model receives the report request');

    const id = index => `msg_${request}_${index}`;
    const frames = Array.from({ length: size }, (_, offset) => {
      const index = size - offset - 1;
      return event({ type: 'response.output_item.done', output_index: 2 * index,
        item: { id: id(index), type: 'message', role: 'assistant',
          content: [{ type: 'output_text', text: `Finalized record ${index}.` }] },
      });
    }).join('');
    const terminal = event({ type: 'response.completed', response: { status: 'completed' } });
    const started = performance.now();
    fixture.requests[request].response.end(frames + terminal);
    const { cursor } = await taskIdle(fixture.running.service, task_id, 35000);
    const tail = await command({ op: 'read', task_id, after: cursor - 1, limit: 1 });
    const elapsed = performance.now() - started;
    assert.ok(cursor >= size, `The stream settled ${cursor} positions for ${size} records`);
    assert.equal(tail.messages[0].content.item.id, id(size - 1));

    for (const offset of [0, size / 2, size - 8]) {
      const page = await command({ op: 'read', task_id, after: cursor - size + offset, limit: 8 });
      assert.deepEqual(page.messages.map(message => [message.origin.part, message.content.item.id]),
        Array.from({ length: 8 }, (_, index) => [2 * (offset + index), id(offset + index)]));
    }
    return elapsed;
  }
  const small = await completeStream(128);
  const large = await completeStream(4096);
  assert.ok(large < 4 * small + 2000,
    `Finalized output took ${small.toFixed(0)} ms for 128 items and ${large.toFixed(0)} ms for 4,096`);
});

test('a Fork of a long conversation reaches the model and keeps its inherited history across restart', { timeout: 60000 }, async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());
  async function command(input) {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers: {
        authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json',
      }, body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply).slice(0, 400));
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  }
  async function provider(index) {
    const deadline = performance.now() + 10000;
    while (!fixture.requests[index] && performance.now() < deadline) await delay(5);
    assert.ok(fixture.requests[index], 'The model receives the scheduled request');
    return fixture.requests[index];
  }
  function journalBytes() {
    const database = new DatabaseSync(path.join(fixture.running.service.home, 'journal.sqlite'), { readOnly: true });
    try {
      return database.prepare('PRAGMA page_count').get().page_count * database.prepare('PRAGMA page_size').get().page_size;
    } finally { database.close(); }
  }
  const { task_id: parent } = await command({
    op: 'create', profile: 'interactive', message: 'Record the original review.',
  });
  await provider(0);
  const records = 8192;
  fixture.finish(0, { output: Array.from({ length: records }, (_, index) => ({
    id: `msg_original_${index}`, type: 'message', role: 'assistant',
    content: [{ type: 'output_text', text: `Original review passage ${index + 1}.` }],
  })) });
  const original = await taskIdle(fixture.running.service, parent);
  assert.ok(original.cursor >= records);
  const after = original.cursor - 1;
  const tail = await command({ op: 'read', task_id: parent, after, limit: 1 });
  assert.equal(tail.messages[0].content.item.id, `msg_original_${records - 1}`);

  const before = journalBytes();
  const started = performance.now();
  const childInput = 'Explore only the second recommendation.';
  const { children: [child] } = await command({
    op: 'fork', task_id: parent, child_count: 1, messages: [childInput],
  });
  const childReply = 'The child followed the inherited recommendation.';
  const parentReply = 'The original review continued independently.';
  const inputs = [];
  for (const index of [1, 2]) {
    const request = await provider(index);
    const serialized = JSON.stringify(request.input.input);
    assert.ok(serialized.includes(`Original review passage ${records}.`));
    const isChild = request.input.input.some(item => item.role === 'user' && JSON.stringify(item.content).includes(childInput));
    inputs.push(isChild);
    fixture.finish(index, { text: isChild ? childReply : parentReply });
  }
  assert.deepEqual(inputs.toSorted(), [false, true]);
  const completed = await taskIdle(fixture.running.service, child);
  await taskIdle(fixture.running.service, parent);
  assert.ok(performance.now() - started < 1600, 'A Fork of the retained review completes within the model handoff budget');
  const growth = journalBytes() - before;
  assert.ok(growth < 128 * 1024, `Forking the retained review grew the journal by ${growth} bytes`);
  await fixture.restart();

  const inherited = await command({ op: 'read', task_id: child, after, limit: 1 });
  assert.equal(inherited.messages[0].content.item.id, `msg_original_${records - 1}`);
  const latest = await command({ op: 'read', task_id: child, after: completed.cursor - 1, limit: 1 });
  assert.equal(latest.messages[0].content.item.content[0].text, childReply);
  assert.deepEqual(fixture.failures, []);
});

test('Work listing and unrelated replies stay responsive after many Task Graphs are deleted', { timeout: 120000 }, async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());
  const headers = { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' };
  async function command(input) {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers, body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply).slice(0, 400));
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  }
  const { task_id: source } = await command({ op: 'create_idle', profile: 'interactive' });
  const { task_id: target } = await command({ op: 'create_idle', profile: 'demo' });
  for (let index = 0; index < 256; index++) await command({ op: 'create_work', name: `Plan ${index + 1}` });
  const declaration = {
    op: 'create_task_graph', name: 'Report forwarding',
    nodes: [{ key: 'source', task_id: source }, { key: 'target', task_id: target }],
    rules: [{ key: 'forward', source: 'source', actions: [{ target: 'target', message: { kind: 'output' } }] }],
  };
  const { graph_id } = await command(declaration);
  async function workListingTime() {
    const samples = [];
    for (let trial = 0; trial < 7; trial++) {
      const started = performance.now();
      const { works } = await command({ op: 'list_works' });
      samples.push(performance.now() - started);
      assert.equal(works.length, 256);
      assert.ok(works.every(work => work.graph_ids.length === 0));
    }
    return samples.sort((left, right) => left - right)[3];
  }
  async function providerRequest(request) {
    const deadline = performance.now() + 15000;
    while (!fixture.requests[request] && performance.now() < deadline) await delay(5);
    assert.ok(fixture.requests[request], 'The model receives its report request');
  }
  async function completeUnrelatedReports() {
    const samples = [];
    for (let trial = 0; trial < 3; trial++) {
      const request = fixture.requests.length;
      const { task_id } = await command({ op: 'create', profile: 'interactive', message: 'Generate a standalone report.' });
      await providerRequest(request);
      const size = 1024;
      const id = item => `msg_${request}_${item}`;
      const output = Array.from({ length: size }, (_, item) => ({
        id: id(item), role: 'assistant', type: 'message',
        content: [{ type: 'output_text', text: `Report passage ${item + 1}.` }],
      }));

      const started = performance.now();
      fixture.finish(request, { output });
      const { cursor } = await taskIdle(fixture.running.service, task_id, 30000);
      const tail = await command({ op: 'read', task_id, after: cursor - 1, limit: 1 });
      samples.push(performance.now() - started);
      assert.ok(cursor >= size);
      assert.equal(tail.messages[0].content.item.id, id(size - 1));
    }
    return samples.sort((left, right) => left - right)[1];
  }
  const smallListing = await workListingTime();
  const small = await completeUnrelatedReports();
  const removed = 8192;
  for (let index = 0; index < removed; index++) {
    const graph = await command(declaration);
    await command({ op: 'delete_task_graph', graph_id: graph.graph_id });
  }
  const largeListing = await workListingTime();
  assert.ok(largeListing < smallListing * 3 + 12,
    `The Work list took ${smallListing.toFixed(1)} ms initially and ${largeListing.toFixed(1)} ms after deleting ${removed} graphs`);
  const large = await completeUnrelatedReports();
  const current = await command({ op: 'read_task_graph', graph_id });
  assert.deepEqual(current.receipts, []);
  assert.ok(large < Math.max(small + 120, small * 2 + 35),
    `An unrelated report settled in ${small.toFixed(0)} ms initially and ${large.toFixed(0)} ms after deleting ${removed} graphs`);
  const { graph_id: appended } = await command({ ...declaration, name: 'Another report forwarding graph', rules: [] });
  assert.equal(appended, graph_id + removed + 1);
  await command({ ...declaration, op: 'update_task_graph', graph_id, name: 'Reviewed report forwarding' });
  const { graphs } = await command({ op: 'list_task_graphs' });
  assert.deepEqual(graphs.map(graph => [graph.graph_id, graph.name]),
    [[graph_id, 'Reviewed report forwarding'], [appended, 'Another report forwarding graph']]);

  const request = fixture.requests.length;
  await command({ op: 'send', task_id: source, message: 'Forward this report.' });
  await providerRequest(request);
  const text = 'The named graph still receives its own report.';
  fixture.finish(request, { text });
  await taskIdle(fixture.running.service, source);
  const delivered = await command({ op: 'read', task_id: target });
  assert.ok(delivered.messages.some(message => message.role === 'user' &&
    message.content.some(part => part.type === 'text' && part.text === text)));
  const receipt = await command({ op: 'read_task_graph', graph_id });
  assert.equal(receipt.receipts.length, 1);
  assert.equal(receipt.receipts[0].target, target);
});

test('opening and continuing a long committed conversation stays within the reading budget', { timeout: 120000 }, async t => {
  const fixture = await browserFixture(t);
  const { page, command, running } = fixture;
  const reading = page.getByRole('region', { name: 'Conversation', exact: true });

  const reads = [];
  page.on('request', request => {
    const url = new URL(request.url());
    if (url.pathname === '/api/browser/state' && url.searchParams.has('history'))
      reads.push(Object.fromEntries(url.searchParams));
  });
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
    const settled = await taskIdle(running.service, task, 60000);
    const storedTail = await command({ op: 'read', task_id: task, after: Math.max(0, settled.cursor - 8), limit: 8 });
    const lastRecord = storedTail.messages.at(-1);
    assert.ok(settled.cursor >= size && JSON.stringify(storedTail.messages).includes(paragraphs.at(-1)),
      `The fixture retained ${settled.cursor} of at least ${size} records. Last record: ${JSON.stringify(lastRecord)}`);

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
    const request = reads.find(read => Number(read.history) === task);
    assert.ok(request && Number(request.limit) <= 96 && Number(request.after) + Number(request.limit) === settled.cursor,
      `Opening the conversation reads just the ending at the committed cursor: ${JSON.stringify(request)}`);
    return { task, elapsed, search };
  }

  const smallSize = 64;
  const largeSize = 8192;
  const small = await openHistory(smallSize);
  const large = await openHistory(largeSize);
  assert.ok(large.elapsed < 3500,
    `Opening history took ${small.elapsed.toFixed(0)} ms for ${smallSize} messages and ${large.elapsed.toFixed(0)} ms for ${largeSize} messages`);
  assert.ok(large.search < small.search + 15,
    `P90 first-page search latency went from ${small.search.toFixed(1)} ms to ${large.search.toFixed(1)} ms`);

  const target = `Stored report item ${largeSize / 2}.`;
  assert.equal(await reading.getByText(target, { exact: true }).count(), 0);
  const beforeSearch = reads.length;
  await page.getByRole('button', { name: '搜索对话', exact: true }).click();
  const query = page.getByRole('searchbox', { name: '标题或消息关键词', exact: true });
  await query.fill(target);
  await query.press('Enter');
  await page.getByRole('main').getByRole('button', { name: / · 助手$/ }).click();
  const middle = reading.getByText(target, { exact: true });
  await middle.waitFor();
  assert.equal(reads.length, beforeSearch + 1, 'The hit opens with one direct read, without walking from either end');
  const located = reads.at(-1);
  assert.ok(Number(located.limit) <= 96 && Number(located.after) > 0 && Number(located.after) < largeSize / 2,
    `The requested passage is local to the hit: ${JSON.stringify(located)}`);
  const inReader = node => {
    const message = node.getBoundingClientRect();
    const reader = node.closest('[data-reading-root]').getBoundingClientRect();
    return message.top >= reader.top && message.bottom <= reader.bottom;
  };
  const passage = await middle.elementHandle();
  await page.waitForFunction(inReader, passage, { timeout: 5000 });
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  assert.ok(await passage.evaluate(inReader), 'The older passage stays in view after layout settles');
  assert.equal(await passage.evaluate(node => {
    const message = node.closest('[data-surface-role="assistant-message"]');
    return getComputedStyle(message.querySelector('[data-agent-attribution]')).display;
  }), 'none', 'Consecutive paragraphs retain a single visible assistant attribution');
  const latest = page.getByRole('button', { name: '返回最新消息', exact: true });
  await latest.click();
  await latest.waitFor({ state: 'hidden' });
  await reading.getByText(`Stored report item ${largeSize}.`, { exact: true }).waitFor();
  assert.ok(reads.every(read => Number(read.window_limit) <= 256));

  const next = fixture.requests.length;
  const followUp = 'Continue the stored report.';
  await page.getByRole('main').getByRole('combobox', { name: 'Message', exact: true }).fill(followUp);
  await page.getByRole('button', { name: '发送', exact: true }).click();
  const deadline = Date.now() + 10000;
  while (!fixture.requests[next] && Date.now() < deadline) await delay(10);
  assert.ok(fixture.requests[next], 'The follow-up reaches the provider');
  assert.ok(fixture.requests[next].input.input.some(item => item.role === 'user' &&
    JSON.stringify(item.content).includes(followUp)), 'The provider receives the follow-up entered in the conversation');
  const preview = 'Here is the next part of the report.';
  await page.evaluate(text => {
    globalThis.followUpPainted = null;
    const observer = new MutationObserver(records => {
      const published = records.some(record =>
        (record.type === 'characterData' && record.target.textContent === text) ||
        Array.from(record.addedNodes).some(node => node.textContent?.includes(text)));
      if (published) {
        observer.disconnect();
        requestAnimationFrame(() => { globalThis.followUpPainted = performance.timeOrigin + performance.now(); });
      }
    });
    observer.observe(document.getElementById('surface'), { subtree: true, childList: true, characterData: true });
  }, preview);
  const started = Date.now();
  fixture.emit(next, `${preview}\n\n`);
  const displayed = await page.waitForFunction(() => globalThis.followUpPainted, null, { timeout: 3500 });
  const elapsed = await displayed.jsonValue() - started;
  assert.ok(elapsed < 1500, `The first visible follow-up fragment took ${elapsed.toFixed(0)} ms`);
  await reading.getByText(preview, { exact: true }).waitFor();
  fixture.finish(next);
  await taskIdle(running.service, large.task, 60000);
  await reading.locator('[data-semantic-key="fork-current-history"]').waitFor();
  assert.equal(await reading.getByText('回复已中断，仅在本次会话保留', { exact: true }).count(), 0);
});

test('sending a reply stays responsive after opening many other conversations', { timeout: 120000 }, async t => {
  const fixture = await browserFixture(t);
  const { page, command, running } = fixture;
  await page.goto('about:blank');
  const { task_id: graphSource } = await command({ op: 'create_idle', profile: 'demo' });
  const { task_id: graphTarget } = await command({ op: 'create_idle', profile: 'demo' });
  const graph = { name: 'Stored report graph',
    nodes: [{ key: 'source', task_id: graphSource }, { key: 'target', task_id: graphTarget }],
    rules: [{ key: 'forward', source: 'source', actions: [{ target: 'target', message: { kind: 'output' } }] }],
  };
  const { graph_id } = await command({ op: 'create_task_graph', ...graph });
  function counter(live) {
    return ['```selvedge-ui', '<ui id="stored-report">',
      '<state id="count" type="integer" initial={0} min={0} max={9} />',
      ...(live ? [`<source id="graph" kind="task-graph" graph-id={${graph_id}} mode="live" />`] : []),
      '<stack id="body">',
      ...(live ? ['<resource-view id="live-graph" source="graph" let="selected"><text id="graph-name" label={selected.name} /></resource-view>'] : []),
      '<text id="value" label={"Stored count: " + text(count)} />',
      '<button id="increase" label="Increment stored count" action="set" target="count" value={count + 1} />',
      '</stack></ui>', '```'].join('\n');
  }
  const counters = [counter(false), counter(true)];
  async function providerRequest(index) {
    const deadline = performance.now() + 15000;
    while (!fixture.requests[index] && performance.now() < deadline) await delay(5);
    assert.ok(fixture.requests[index], `The model receives request ${index}`);
  }
  async function recordedConversation(name, count, authoredRecords = 0) {
    const index = fixture.requests.length;
    const { task_id: task } = await command({ op: 'create', profile: fixture.profile, message: name });
    await providerRequest(index);
    fixture.finish(index, { output: Array.from({ length: count }, (_, item) => ({
      id: `msg_${index}_${item}`, role: 'assistant', type: 'message',
      content: [{ type: 'output_text', text: `${name} entry ${item + 1}.` + (item < authoredRecords ? `\n\n${counters[item % 2]}` : '') }],
    })) });
    const settled = await taskIdle(running.service, task, 45000);
    assert.ok(settled.cursor >= count, `${name} retained ${settled.cursor} records for ${count} replies`);
    return { task, ending: `${name} entry ${count}.`, authoredRecords };
  }
  const first = await recordedConversation('Selected report A', 16);
  const second = await recordedConversation('Selected report B', 16);
  const third = await recordedConversation('Selected report C', 16);
  const previous = [];
  for (let index = 0; index < 128; index++) {
    previous.push(await recordedConversation(`Prior report ${index + 1}`, 64));
  }
  const authored = [];
  for (let index = 0; index < 48; index++) {
    authored.push(await recordedConversation(`Interactive report ${index + 1}`, 32, 8));
  }
  await page.goto(running.url);
  const main = page.getByRole('main');
  const reader = main.getByRole('region', { name: 'Conversation', exact: true });
  const composer = main.getByRole('combobox', { name: 'Message', exact: true });
  const send = main.getByRole('button', { name: '发送', exact: true });
  const fork = reader.locator('[data-semantic-key="fork-current-history"]');
  const increment = reader.getByRole('button', { name: 'Increment stored count', exact: true });
  async function open(conversation, graphName = graph.name) {
    await taskEntry(page, conversation.task).click();
    await reader.getByText(conversation.ending, { exact: true }).waitFor();
    if (conversation.authoredRecords) {
      await increment.nth(conversation.authoredRecords - 1).waitFor({ state: 'attached' });
      await reader.getByText(graphName, { exact: true }).first().waitFor({ state: 'attached' });
    }
  }
  async function completeTurns(conversation) {
    await open(conversation);
    const samples = [];
    for (let trial = 0; trial < 5; trial++) {
      const index = fixture.requests.length;
      const answer = `The selected report follow-up ${trial + 1} is ready.`;
      const started = performance.now();
      await composer.fill('Continue the selected report.');
      await send.click();
      await providerRequest(index);
      fixture.emit(index, `${answer}\n\n`);
      await reader.getByText(answer, { exact: true }).waitFor();
      fixture.finish(index);
      await taskIdle(running.service, conversation.task, 30000);
      await fork.waitFor();
      samples.push(performance.now() - started);
    }
    return samples.sort((left, right) => left - right)[2];
  }
  const small = await completeTurns(first);
  for (const conversation of previous) await open(conversation);
  const large = await completeTurns(second);
  assert.ok(large < small + 125,
    `A completed turn took ${small.toFixed(0)} ms initially and ${large.toFixed(0)} ms after opening ${previous.length} other conversations`);

  await open(authored[0]);
  await increment.nth(1).click();
  await reader.getByText('Stored count: 1', { exact: true }).waitFor();
  for (const conversation of authored.slice(1)) await open(conversation);
  const afterAuthored = await completeTurns(third);
  await open(authored[0]);
  await reader.getByText('Stored count: 1', { exact: true }).waitFor();
  assert.ok(afterAuthored < small + 275,
    `A completed turn took ${small.toFixed(0)} ms initially and ${afterAuthored.toFixed(0)} ms after opening ${authored.length} interactive reports`);

  await open(authored[1]);
  const updatedName = 'Updated report graph';
  await command({ op: 'update_task_graph', graph_id, ...graph, name: updatedName });
  await reader.getByText(updatedName, { exact: true }).first().waitFor({ state: 'attached' });
  await page.route('**/api/browser/state', route => route.abort('failed'));
  running.disconnect();
  await page.getByRole('region', { name: '服务连接', exact: true }).waitFor();
  await open(authored[0], updatedName);
  await reader.getByText('连接已断开，显示上次同步状态', { exact: true }).first().waitFor({ state: 'attached' });
  await reader.getByText('Stored count: 1', { exact: true }).waitFor();
});

test('reading and searching a Work stays responsive as other Works accumulate tasks', { timeout: 240000 }, async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());
  async function command(input) {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers: { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' },
      body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply));
    assert.equal(reply.ok, true, JSON.stringify(reply));
    return reply.result;
  }

  const { work_id } = await command({ op: 'create_work', name: 'Retained evidence' });
  const unrelated = await command({ op: 'create_work', name: 'Routine backlog' });
  const { task_id: root } = await command({ op: 'create_work_task', work_id, profile: 'demo',
    message: 'Prepare the evidence.' });
  await taskIdle(fixture.running.service, root);
  const query = 'scoped follow-up evidence';
  const { children: [child] } = await command({ op: 'fork', task_id: root, child_count: 1,
    messages: [query] });
  await taskIdle(fixture.running.service, child);
  const { workflow_id } = await command({ op: 'create_workflow', name: 'Review retained evidence',
    nodes: [{ key: 'start', kind: 'entrance' }, { key: 'finish', kind: 'exit' }],
    connections: [{ key: 'complete', source: 'start', target: 'finish' }],
  });

  async function sample(earlier, size) {
    for (let first = earlier; first < size; first += 16) {
      const created = [];
      for (let count = first; count < Math.min(first + 16, size); count++) {
        const { task_id } = await command({ op: 'create_work_task', work_id: unrelated.work_id, profile: 'demo',
          message: count === 0 ? query : 'Finish a routine note.' });
        created.push(task_id);
      }
      const last = created.pop();
      await taskIdle(fixture.running.service, last);
      await Promise.all(created.map(task => taskIdle(fixture.running.service, task)));
    }
    const searchTimes = [];
    const readTimes = [];
    const archiveTimes = [];
    for (let repetition = 0; repetition < 24; repetition++) {
      const searchStart = performance.now();
      const results = await command({ op: 'search_history', work_id, query, limit: 1, include_titles: true });
      searchTimes.push(performance.now() - searchStart);
      assert.equal(results.hits.length, 1);
      assert.equal(results.hits[0].task.id, child);
      const readStart = performance.now();
      const work = await command({ op: 'read_work', work_id });
      readTimes.push(performance.now() - readStart);
      assert.deepEqual(work.task_ids, [root, child]);
      const archiveStart = performance.now();
      await command({ op: 'set_workflow_archived', workflow_id, archived: repetition % 2 === 1 });
      archiveTimes.push(performance.now() - archiveStart);
    }
    const p90 = times => times.slice(4).sort((a, b) => a - b)[17];
    return { search: p90(searchTimes), read: p90(readTimes), archive: p90(archiveTimes) };
  }

  const small = await sample(0, 16);
  const large = await sample(16, 1024);
  assert.ok(large.search < small.search + 6,
    `Search P90 went from ${small.search.toFixed(1)} ms to ${large.search.toFixed(1)} ms`);
  assert.ok(large.read < small.read + 6,
    `Work read P90 went from ${small.read.toFixed(1)} ms to ${large.read.toFixed(1)} ms`);
  assert.ok(large.archive < small.archive + 6,
    `Workflow archive P90 went from ${small.archive.toFixed(1)} ms to ${large.archive.toFixed(1)} ms`);
  const { definitions } = await command({ op: 'list_workflows' });
  assert.equal(definitions.find(workflow => workflow.workflow_id === workflow_id).archived, true);
});

test('listing projects does not scan unrelated conversations and deleted projects', { timeout: 180000 }, async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());
  async function request(route, input) {
    const headers = { authorization: `Bearer ${fixture.running.token}` };
    const options = input === undefined ? { headers: { ...headers, 'x-selvedge-browser-outline': 'true' } } : {
      method: 'POST', headers: { ...headers, 'content-type': 'application/json' }, body: JSON.stringify(input),
    };
    const response = await fetch(`${fixture.running.address}${route}`, options);
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply).slice(0, 400));
    if (input === undefined) return reply;
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  }
  const command = input => request('/api/commands', input);
  const create = name => command({ op: 'create_project', name, workspace: { roots: [fixture.root] } });
  const expected = [];
  for (let index = 0; index < 64; index++) {
    const { id } = await create(`Project ${index}`);
    const conversations = index % 3;
    for (let count = 0; count < conversations; count++) {
      await command({ op: 'create_idle', profile: 'demo', settings: { project_id: id } });
    }
    expected.unshift({ id, task_count: conversations, archived: false });
  }
  const selection = expected.pop();
  await command({ op: 'update_project', project_id: selection.id, name: 'Most recently edited project' });
  await command({ op: 'set_project_archived', project_id: selection.id, archived: true });
  expected.unshift({ ...selection, archived: true });

  const facts = projects => projects.map(({ id, task_count, archived }) => ({ id, task_count, archived }));
  async function measureList() {
    const samples = [];
    for (let index = 0; index < 19; index++) {
      const started = performance.now();
      const projects = await command({ op: 'list_projects' });
      samples.push(performance.now() - started);
      assert.deepEqual(facts(projects), expected);
    }
    return samples.slice(4).toSorted((left, right) => left - right)[13];
  }

  const small = await measureList();
  for (let index = 0; index < 256; index++) {
    const { id } = await create(`Project removed after use ${index}`);
    await command({ op: 'delete_project', project_id: id });
  }
  for (let first = 0; first < 2048; first += 16) {
    await Promise.all(Array.from({ length: 16 }, () => command({ op: 'create_idle', profile: 'demo' })));
  }
  const large = await measureList();
  assert.ok(large < small + 20, `Project listing P90 went from ${small.toFixed(1)} ms to ${large.toFixed(1)} ms`);

  const reopening = performance.now();
  await fixture.restart();
  const snapshot = await request('/api/browser/state');
  const ready = performance.now() - reopening;
  assert.deepEqual(facts(snapshot.program.projects), expected);
  assert.ok(ready < 7000, `Reopening the populated workspace and reading its outline took ${ready.toFixed(0)} ms`);
  assert.deepEqual(facts(await command({ op: 'list_projects' })), expected);
});

test('editing one Work and Workflow stays responsive as unrelated definitions accumulate', { timeout: 180000 }, async t => {
  const fixture = await interactiveMarkdownFixture();
  t.after(() => fixture.close());
  async function command(input) {
    const response = await fetch(`${fixture.running.address}/api/commands`, {
      method: 'POST', headers: { authorization: `Bearer ${fixture.running.token}`, 'content-type': 'application/json' },
      body: JSON.stringify(input),
    });
    const reply = await response.json();
    assert.equal(response.status, 200, JSON.stringify(reply).slice(0, 400));
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  }
  const createWork = name => command({ op: 'create_work', name });
  const define = name => command({ op: 'create_workflow', name,
    nodes: [{ key: 'start', kind: 'entrance' }, { key: 'finish', kind: 'exit' }],
    connections: [{ key: 'complete', source: 'start', target: 'finish' }],
  });
  const { work_id } = await createWork('Selected Work');
  const { workflow_id } = await define('Selected Workflow');
  const { workflow_id: neighbor } = await define('Independent Workflow');

  async function measure() {
    const rename = [];
    const archive = [];
    for (let sample = 0; sample < 24; sample++) {
      const name = `Selected Work ${sample % 2}`;
      const started = performance.now();
      await command({ op: 'rename_work', work_id, name });
      rename.push(performance.now() - started);
      const archiving = performance.now();
      await command({ op: 'set_workflow_archived', workflow_id, archived: sample % 2 === 1 });
      archive.push(performance.now() - archiving);
    }
    const percentile = values => values.slice(4).sort((left, right) => left - right)[17];
    return { rename: percentile(rename), archive: percentile(archive) };
  }

  const small = await measure();
  for (let index = 0; index < 4096; index++) {
    await define(`Retained workflow ${index}`);
    if (index < 1024) await createWork(`Retained work ${index}`);
  }
  const large = await measure();
  assert.ok(large.rename < small.rename + 8,
    `Work rename P90 went from ${small.rename.toFixed(1)} ms to ${large.rename.toFixed(1)} ms`);
  assert.ok(large.archive < small.archive + 8,
    `Workflow archive P90 went from ${small.archive.toFixed(1)} ms to ${large.archive.toFixed(1)} ms`);

  await fixture.restart();
  const work = await command({ op: 'read_work', work_id });
  assert.equal(work.name, 'Selected Work 1');
  const response = await fetch(`${fixture.running.address}/api/browser/state`, {
    headers: { authorization: `Bearer ${fixture.running.token}`, 'x-selvedge-browser-outline': 'true' },
  });
  assert.equal(response.status, 200);
  const { program } = await response.json();
  assert.equal(program.workflows.find(value => value.workflow_id === workflow_id).archived, true);
  assert.equal(program.workflows.find(value => value.workflow_id === neighbor).archived, false);
});

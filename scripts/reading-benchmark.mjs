import assert from 'node:assert/strict';
import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { Journal } from '../host/journal.mjs';
import { interactiveMarkdownFixture } from '../tests/fixtures/interactive-markdown.mjs';
import { launchChromium } from '../tests/fixtures/chromium.mjs';
import { taskIdle } from '../tests/fixtures/task-idle.mjs';
import { root } from './build-tools.mjs';

function p90(samples) {
  return samples.toSorted((a, b) => a - b)[Math.ceil(samples.length * 0.9) - 1];
}

const marker = index => `Retained passage number ${index}.`;
async function waitForRequest(fixture, index) {
  const deadline = Date.now() + 90_000;
  while (!fixture.requests[index] && Date.now() < deadline) await delay(10);
  assert.ok(fixture.requests[index], `Missing model request ${index}`);
}

// Use the public command API to populate real SQLite state. Keep background
// conversations unchanged throughout the measured reads and live replies.
async function populate(fixture, command, workload) {
  const idle = id => taskIdle(fixture.running.service, id, 90_000);
  const { tasks, archived, messages, forks } = workload;
  for (let index = 0; index < tasks - forks - 1; index++) {
    const { task_id } = await command({ op: 'create', profile: 'demo', message: `Earlier case ${index}.` });
    await idle(task_id);
    if (index < archived) await command({ op: 'archive', task_id });
  }
  const { task_id: parent } = await command({ op: 'create', profile: 'interactive', message: 'Read the long report.' });
  await waitForRequest(fixture, 0);
  fixture.finish(0, { output: Array.from({ length: messages }, (_, index) => ({
    id: `msg_reading_${index}`, type: 'message', role: 'assistant',
    content: [{ type: 'output_text', text: marker(index + 1) }],
  })) });
  const { cursor } = await idle(parent);
  assert.ok(cursor >= messages);
  const { children } = await command({ op: 'fork', task_id: parent, child_count: forks,
    messages: Array.from({ length: forks }, (_, i) => `Continue a separate review ${i}.`) });
  const family = [parent, ...children];
  for (const [index] of family.entries()) {
    await waitForRequest(fixture, index + 1);
    fixture.finish(index + 1, { text: 'Review complete.' });
  }
  await Promise.all(family.map(idle));
  return { parent, cursor, children };
}

async function measureRestore(fixture) {
  const owner = fixture.running;
  const filename = path.join(owner.service.home, 'journal.sqlite');
  const start = performance.now();
  let validated, released;
  const next = await Journal.open(filename, { waitForOwnership: async () => {
    validated = performance.now();
    await owner.close();
    released = performance.now();
  } });
  const acquired = performance.now();
  try {
    assert.equal(next.namespace, owner.service.journal.namespace);
  } finally { await next.close(); }
  const restart = performance.now();
  await fixture.restart();
  return { update_preparation_ms: validated - start, update_acquisition_ms: acquired - released,
    restart_ms: performance.now() - restart, restart_rss_bytes: process.memoryUsage.rss() };
}

async function openReader(browser, fixture, parent, messages, errors) {
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  page.setDefaultTimeout(60_000);
  page.on('pageerror', error => errors.push(String(error)));
  const payloads = [];
  const observePayload = response => {
    const url = new URL(response.url());
    if (url.pathname !== '/api/browser/state' || !response.ok()) return;
    const kind = url.searchParams.has('history') ? 'history' : 'outline';
    payloads.push(response.body().then(bytes => ({ kind, bytes: bytes.length })));
  };
  page.on('response', observePayload);
  const opening = performance.now();
  await page.goto(fixture.running.url);
  const entry = page.getByRole('navigation', { name: 'Task tree', exact: true })
    .locator(`[data-task-id="${parent}"] > [data-task-tree-row] > button[data-semantic-key="open"]`);
  await entry.waitFor();
  const selected = performance.now();
  await entry.click();
  const reader = page.getByRole('region', { name: 'Conversation', exact: true });
  await reader.getByText(marker(messages), { exact: true }).waitFor();
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const displayed = performance.now();
  page.off('response', observePayload);
  const traffic = await Promise.all(payloads);
  const bytes = kind => traffic.reduce((sum, item) => sum + (item.kind === kind ? item.bytes : 0), 0);
  const cdp = await page.context().newCDPSession(page);
  const memory = await cdp.send('Runtime.getHeapUsage');
  await cdp.detach();
  return { reader, page, measurement: { sidebar_ms: selected - opening, open_ms: displayed - selected,
    outline_json_bytes: bytes('outline'), history_json_bytes: bytes('history'),
    browser_heap_used_bytes: memory.usedSize } };
}

async function measureLive(fixture, readers, command, parent, samples) {
  const draft = 'A private unsent note.';
  const editor = readers[0].page.getByRole('main').getByRole('combobox', { name: 'Message', exact: true });
  await editor.fill(draft);
  const index = fixture.requests.length;
  await command({ op: 'send', task_id: parent, message: 'Give a live progress report.' });
  await waitForRequest(fixture, index);
  const sent = performance.now();
  const latencies = readers.map(async ({ reader }) => {
    await reader.getByText('Live reading update.', { exact: true }).waitFor();
    return performance.now() - sent;
  });
  fixture.emit(index, 'Live reading update.\n\n');
  const stream = await Promise.all(latencies);
  const queries = [];
  for (let sample = 0; sample < samples; sample++) {
    const started = performance.now();
    const result = await command({ op: 'search_history', query: 'Retained passage number', limit: 10 });
    queries.push(performance.now() - started);
    assert.equal(result.hits.length, 10);
    assert.equal(result.has_more, true);
  }
  fixture.finish(index, { suffix: 'The review is finished.' });
  await taskIdle(fixture.running.service, parent, 90_000);
  await Promise.all(readers.map(({ reader }) => reader.getByText('The review is finished.', { exact: true }).waitFor()));
  assert.equal(await editor.inputValue(), draft);
  return { live_display_ms: stream, search_p90_ms: p90(queries), search_samples_ms: queries };
}

export async function runReadingBenchmark({ quick, provenance }) {
  const workload = quick
    ? { tasks: 32, archived: 24, messages: 384, forks: 2, readers: 2, samples: 5 }
    : { tasks: 3000, archived: 2850, messages: 8192, forks: 3, readers: 3, samples: 21 };
  const fixture = await interactiveMarkdownFixture();
  let browser;
  try {
    const command = async input => {
      const response = await fetch(fixture.running.address + '/api/commands', { method: 'POST',
        headers: { authorization: 'Bearer ' + fixture.running.token, 'content-type': 'application/json' },
        body: JSON.stringify(input) });
      assert.equal(response.status, 200);
      const reply = await response.json();
      assert.equal(reply.ok, true, JSON.stringify(reply.error));
      return reply.result;
    };
    const { parent, cursor, children } = await populate(fixture, command, workload);
    const restore = await measureRestore(fixture);
    for (const id of [parent, ...children]) {
      const result = await command({ op: 'read', task_id: id, after: cursor - 1, limit: 1 });
      assert.ok(JSON.stringify(result.messages).includes(marker(workload.messages)));
    }
    const errors = [];
    browser = await launchChromium();
    const readers = await Promise.all(Array.from({ length: workload.readers }, () =>
      openReader(browser, fixture, parent, workload.messages, errors)));
    const live = await measureLive(fixture, readers, command, parent, workload.samples);
    assert.deepEqual(errors, []);
    assert.deepEqual(fixture.failures, []);
    const measurements = { ...restore, readers: readers.map(reader => reader.measurement), ...live,
      live_rss_bytes: process.memoryUsage.rss() };
    const report = { provenance, workload, measurements,
      scope: 'Temporary service, real SQLite journal and isolated Chromium contexts with a loopback provider. Update timings cover Journal preparation and writer acquisition separately. Response sizes are decoded JSON bytes. RSS includes the Bun host, worker, provider and driver. Browser heap is sampled after opening. Timings include local scheduling and browser automation.' };
    await mkdir(path.join(root, '.workpad'), { recursive: true });
    await writeFile(path.join(root, '.workpad/reading-benchmark.json'), JSON.stringify(report, null, 2) + '\n');
    return report;
  } finally {
    try { await browser?.close(); } finally { await fixture.close(); }
  }
}

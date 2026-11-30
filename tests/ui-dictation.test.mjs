import test from 'node:test';
import assert from 'node:assert/strict';
import { browserFixture } from './fixtures/browser.mjs';

test('the voice help opens the same conversation and leaves the guidance available', async t => {
  const { page, running, command } = await browserFixture(t);
  const { task_id } = await command({ op: 'create_idle', profile: 'demo' });
  const { task } = await command({ op: 'read', task_id });
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'mediaDevices', { value: undefined });
    Object.defineProperty(navigator, 'clipboard', { configurable: true, value: {
      writeText: async value => { window.voiceDraftCopied = value; },
    } });
  });
  await page.route('**/api/audio/capabilities', route => route.fulfill({
    json: { connections: [{ id: 'fixture', label: 'Fixture microphone', asr: true, voice: true }] },
  }));
  await page.reload();
  await page.getByRole('navigation', { name: 'Task tree', exact: true })
    .getByRole('button', { name: task.title, exact: true }).click();
  const tools = page.getByRole('main').locator('details[data-voice-controls]');
  const draft = page.getByRole('combobox', { name: 'Message', exact: true });
  const text = 'Keep the unpublished text in the original tab.';
  await draft.fill(text);
  await tools.locator('summary').click();
  const guidance = tools.locator('[data-semantic-key="speech-microphone-unavailable"]');
  await guidance.waitFor();
  assert.match(await guidance.textContent(), /当前地址无法使用麦克风。/);
  assert.ok(await tools.getByRole('button', { name: '听写', exact: true }).isDisabled());
  assert.ok(await tools.getByRole('button', { name: '开始语音对话', exact: true }).isDisabled());
  await tools.getByRole('button', { name: '复制文字草稿', exact: true }).click();
  await page.waitForFunction(value => window.voiceDraftCopied === value, text);
  const popup = page.waitForEvent('popup');
  await tools.getByRole('link', { name: '查看如何打开语音入口', exact: true }).click();
  const help = await popup;
  await help.getByRole('heading', { name: '打开 Selvedge 语音入口', exact: true }).waitFor();
  await help.getByText(/未发送的草稿留在原标签页/).waitFor();
  const forward = help.getByRole('link', { name: '打开本机语音入口', exact: true });
  const { port } = new URL(running.address);
  assert.equal(await forward.getAttribute('href'), `http://127.0.0.1:${port}/#conversation=${task_id}`);
  assert.match(await help.locator('code').textContent(),
    new RegExp(`ssh -N -L 127\\.0\\.0\\.1:${port}:127\\.0\\.0\\.1:${port} `));
  const entry = help.waitForEvent('popup');
  await forward.click();
  const forwarded = await entry;
  await forwarded.getByRole('main').getByRole('heading', { name: task.title, exact: true }).waitFor();
  assert.ok(await forward.isVisible(), 'The guidance stays open while the user tries the link');
  await forwarded.close();
  await help.close();
  assert.ok(await tools.locator('summary').isVisible(), 'Opening the recovery path preserves the original tab');
  assert.equal(await draft.inputValue(), text);
});

test('a retained dictation is appended on its own line after draft edits', async t => {
  const { page } = await browserFixture(t);
  await page.addInitScript(() => {
    navigator.mediaDevices.getUserMedia = async () => {
      const context = new AudioContext();
      const destination = context.createMediaStreamDestination();
      const source = context.createOscillator();
      source.connect(destination);
      source.start();
      await context.resume();
      window.fixtureMicrophoneTime = () => context.currentTime;
      return destination.stream;
    };
  });
  await page.route('**/api/audio/capabilities', route => route.fulfill({
    json: { connections: [{ id: 'fixture', label: 'Fixture microphone', asr: true, voice: false }] },
  }));
  const transcript = 'The transcription belongs on its own line.';
  await page.route('**/api/audio/transcribe?*', route => route.fulfill({ json: { text: transcript } }));
  await page.reload();
  const main = page.getByRole('main');
  const draft = main.getByRole('combobox', { name: 'Task', exact: true });
  const tools = main.locator('details[data-voice-controls]');
  await draft.fill('Draft before the recording.');
  await tools.locator('summary').click();
  await tools.getByRole('button', { name: '听写', exact: true }).click();
  const finish = main.getByRole('button', { name: '录音中 · 停止', exact: true });
  await finish.waitFor();
  await tools.locator('summary').click();
  await tools.getByText('正在录音…', { exact: true }).waitFor({ state: 'hidden' });
  const edited = 'My updated draft';
  await draft.fill(edited);
  await page.waitForFunction(() => window.fixtureMicrophoneTime?.() > 0.1);
  await finish.click();
  await finish.waitFor({ state: 'hidden' });
  await tools.getByRole('button', { name: '追加到原草稿', exact: true }).click();
  assert.equal(await draft.inputValue(), edited + '\n' + transcript);
});

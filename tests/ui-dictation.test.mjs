import test from 'node:test';
import assert from 'node:assert/strict';
import { browserFixture } from './fixtures/browser.mjs';

test('the voice menu explains unavailable microphone access before an action', async t => {
  const { page } = await browserFixture(t);
  await page.addInitScript(() => Object.defineProperty(navigator, 'mediaDevices', { value: undefined }));
  await page.route('**/api/audio/capabilities', route => route.fulfill({
    json: { connections: [{ id: 'fixture', label: 'Fixture microphone', asr: true, voice: true }] },
  }));
  await page.reload();
  const tools = page.getByRole('main').locator('details[data-voice-controls]');
  await tools.locator('summary').click();
  const guidance = tools.locator('[data-semantic-key="speech-microphone-unavailable"]');
  await guidance.waitFor();
  assert.match(await guidance.textContent(), /当前地址无法使用麦克风。/);
  assert.ok(await tools.getByRole('button', { name: '听写', exact: true }).isDisabled());
  assert.ok(await tools.getByRole('button', { name: '开始语音对话', exact: true }).isDisabled());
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
  const finish = tools.getByRole('button', { name: '结束听写', exact: true });
  await finish.waitFor();
  const edited = 'My updated draft';
  await draft.fill(edited);
  await page.waitForFunction(() => window.fixtureMicrophoneTime?.() > 0.1);
  await finish.click();
  await tools.getByRole('button', { name: '追加到原草稿', exact: true }).click();
  assert.equal(await draft.inputValue(), edited + '\n' + transcript);
});

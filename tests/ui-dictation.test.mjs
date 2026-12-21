import test from 'node:test';
import assert from 'node:assert/strict';
import { browserFixture } from './fixtures/browser.mjs';

test('the voice help opens the same conversation and leaves the guidance available', async t => {
  const { page, browser, running, command } = await browserFixture(t);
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
  assert.equal(await page.getByRole('button', { name: '开始 GPT Live 语音对话' }).count(), 0);
  assert.match(await guidance.textContent(), /当前地址无法使用麦克风。/);
  assert.ok(await tools.getByRole('button', { name: '听写', exact: true }).isDisabled());
  assert.ok(await tools.getByRole('button', { name: '开始语音对话', exact: true }).isDisabled());
  await tools.getByRole('button', { name: '复制文字草稿', exact: true }).click();
  await page.waitForFunction(value => window.voiceDraftCopied === value, text);
  const popup = page.waitForEvent('popup');
  await tools.getByRole('link', { name: '查看如何打开语音入口', exact: true }).click();
  const help = await popup;
  await help.getByRole('heading', { name: '打开 Selvedge 语音入口', exact: true }).waitFor();
  await help.getByRole('heading', { name: '已设置本机转发', exact: true }).waitFor();
  await help.getByRole('heading', { name: '建立本机转发', exact: true }).waitFor();
  assert.equal(await draft.inputValue(), text);
  const forward = help.getByRole('link', { name: '打开本机语音入口', exact: true });
  const { port } = new URL(running.address);
  assert.equal(await forward.getAttribute('href'), `http://127.0.0.1:${port}/?restore-draft=1#conversation=${task_id}`);
  const supportPopup = help.waitForEvent('popup');
  await help.getByRole('link', { name: '在看板申请语音入口', exact: true }).click();
  const support = await supportPopup;
  const request = support.getByRole('dialog', { name: '申请语音入口', exact: true });
  await request.getByRole('textbox', { name: '标题', exact: true }).waitFor();
  assert.equal(await request.getByRole('textbox', { name: '标题', exact: true }).inputValue(), '申请语音入口');
  assert.equal(await request.getByRole('combobox', { name: '状态', exact: true }).count(), 0);
  assert.equal(await request.getByRole('checkbox', { name: '创建后继续添加', exact: true }).count(), 0);
  assert.equal(new URL(support.url()).origin, new URL(help.url()).origin);
  await request.getByRole('button', { name: '提交申请', exact: true }).click();
  const board = support.getByRole('main');
  const receipt = board.getByRole('status').filter({ hasText: '语音入口申请已提交。' });
  await receipt.waitFor();
  const identifier = (await board.getByText(/^申请编号 SV-\d+$/).textContent()).match(/SV-\d+/)?.[0];
  assert.ok(identifier, 'The receipt identifies this request for later lookup');
  await board.getByRole('button', { name: '查看语音入口申请', exact: true }).click();
  const details = support.getByRole('dialog', { name: '卡片详情', exact: true });
  await details.getByText('待处理', { exact: true }).waitFor();
  assert.equal(await details.getByText('执行', { exact: true }).count(), 0);
  await details.getByText(/打开卡片详情查看维护者在描述中填写的回复/).waitFor();
  const response = '维护者已在这里回复申请。';
  await details.getByRole('button', { name: '编辑卡片', exact: true }).click();
  const editor = support.getByRole('dialog', { name: '编辑卡片', exact: true });
  await editor.getByRole('textbox', { name: '描述', exact: true }).fill(response);
  await editor.getByRole('button', { name: '保存', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  await support.close();
  const revisit = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  await revisit.goto(running.url);
  await revisit.getByRole('button', { name: '卡片看板', exact: true }).click();
  const reopenedBoard = revisit.getByRole('main');
  await reopenedBoard.getByRole('searchbox', { name: '搜索卡片', exact: true }).fill(identifier);
  await reopenedBoard.getByRole('article', { name: '申请语音入口', exact: true })
    .getByRole('button', { name: '打开 申请语音入口', exact: true }).click();
  await revisit.getByRole('dialog', { name: '卡片详情', exact: true }).getByText(response, { exact: true }).waitFor();
  await revisit.close();
  assert.match(await help.locator('code').textContent(),
    new RegExp(`ssh -N -L 127\\.0\\.0\\.1:${port}:127\\.0\\.0\\.1:${port} `));
  const entry = help.waitForEvent('popup');
  await forward.click();
  const forwarded = await entry;
  await forwarded.getByRole('main').getByRole('heading', { name: task.title, exact: true }).waitFor();
  const recovery = forwarded.getByRole('main').locator('[data-composer-dock]')
    .getByRole('complementary', { name: '继续编辑原来的草稿', exact: true });
  await recovery.waitFor();
  assert.ok(!forwarded.url().includes(text));
  await recovery.getByRole('button', { name: '关闭提示', exact: true }).click();
  await recovery.waitFor({ state:'hidden' });
  assert.ok(await forward.isVisible(), 'The guidance stays open while the user tries the link');
  await forwarded.close();
  await help.close();
  assert.ok(await tools.locator('summary').isVisible(), 'Opening the recovery path preserves the original tab');
  assert.equal(await draft.inputValue(), text);
});

test('a draft waits for dictation with the menu closed and sends the completed text', async t => {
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
  const transcribing = Promise.withResolvers();
  const complete = Promise.withResolvers();
  t.after(() => complete.resolve());
  await page.route('**/api/audio/transcribe?*', async route => {
    transcribing.resolve();
    await complete.promise;
    return route.fulfill({ json: { text: transcript } });
  });
  await page.reload();
  const main = page.getByRole('main');
  const draft = main.getByRole('combobox', { name: 'Task', exact: true });
  const tools = main.locator('details[data-voice-controls]');
  const send = main.getByRole('button', { name: '发送新对话', exact: true });
  await draft.fill('Draft before the recording.');
  await send.and(page.locator(':enabled')).waitFor();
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
  await transcribing.promise;
  const status = main.getByRole('button', { name: '转写中 · 取消', exact: true });
  await status.waitFor();
  const menuStatus = tools.getByText('正在转写…', { exact: true });
  if (await menuStatus.isVisible()) await tools.locator('summary').click();
  await menuStatus.waitFor({ state: 'hidden' });
  assert.equal(await send.isDisabled(), true);
  await draft.press('Enter');
  await draft.waitFor();
  assert.equal(await send.isDisabled(), true);
  if (await draft.inputValue() !== edited) await draft.fill(edited);

  complete.resolve();
  const attach = main.getByRole('button', { name: '添加听写', exact: true });
  await attach.waitFor();
  assert.equal(await send.isDisabled(), true, 'Retained speech still needs a decision');
  await attach.click();
  const sent = edited + '\n' + transcript;
  assert.equal(await draft.inputValue(), sent);
  const created = page.waitForResponse(response => response.url().endsWith('/api/browser/command') &&
    response.request().postDataJSON()?.command?.op === 'create');
  await send.click();
  const receipt = await created;
  assert.deepEqual(receipt.request().postDataJSON().command.message, [{ type: 'text', text: sent }]);
  assert.equal((await receipt.json()).reply.ok, true);
});

async function voicePeer(page) {
  await page.addInitScript(() => {
    const track = { enabled: false, stop() { window.fixtureTrackStopped = true; } };
    navigator.mediaDevices.getUserMedia = async () => ({ getTracks: () => [track], getAudioTracks: () => [track] });
    const EventStream = window.EventSource;
    window.EventSource = function(url, options) {
      if (!url.includes('/api/audio/sessions/')) return new EventStream(url, options);
      const stream = { close() {} };
      window.fixtureVoiceEvent = payload => stream.onmessage({ data: JSON.stringify(payload) });
      setTimeout(() => window.fixtureVoiceEvent({ type: 'ready' }), 0);
      return stream;
    };
    window.RTCPeerConnection = class {
      iceGatheringState = 'complete';
      addTrack() {}
      createDataChannel() { return this.channel = { close() {} }; }
      async createOffer() { return { type: 'offer', sdp: 'fixture offer' }; }
      async setLocalDescription(value) { this.localDescription = value; }
      async setRemoteDescription() {
        this.connectionState = 'connected';
        this.channel.readyState = 'open';
        this.channel.onmessage({ data: '{"type":"session.created"}' });
      }
      close() {}
    };
  });
  await page.route('**/api/audio/capabilities', route => route.fulfill({
    json: { connections: [{ id: 'fixture', label: 'Fixture microphone', asr: true, voice: true }] },
  }));
  const session = 'voice-hangup-fixture';
  await page.route('**/api/audio/sessions', route => route.fulfill({ json: { id: session, sdp: 'fixture answer' } }));
  return session;
}

test('ending a voice conversation shows progress until its spoken words enter history', async t => {
  const { page, running, command } = await browserFixture(t);
  const { task_id } = await command({ op: 'create_idle', profile: 'demo' });
  const { task } = await command({ op: 'read', task_id });
  const session = await voicePeer(page);
  const stopping = Promise.withResolvers();
  const drained = Promise.withResolvers();
  t.after(() => drained.resolve());
  await page.route(`**/api/audio/sessions/${session}/stop?*`, async route => {
    stopping.resolve();
    await drained.promise;
    await route.fulfill({ json: { transcripts: 1 } });
  });
  await page.reload();
  await page.getByRole('navigation', { name: 'Task tree', exact: true })
    .getByRole('button', { name: task.title, exact: true }).click();
  const main = page.getByRole('main');
  const tools = main.locator('details[data-voice-controls]');
  await tools.locator('summary').click();
  await tools.getByRole('button', { name: '开始语音对话', exact: true }).click();
  const call = main.locator('[data-semantic-key="voice-call-controls"]');
  const end = call.getByRole('button', { name: '结束语音对话', exact: true });
  await end.waitFor();
  await tools.waitFor({ state: 'hidden' });
  const callTitle = `语音对话 · #${task_id}`;
  await main.getByRole('heading', { name: callTitle, exact: true }).waitFor();
  await page.getByRole('navigation', { name: 'Task tree', exact: true })
    .getByRole('button', { name: callTitle, exact: true }).waitFor();
  const transcript = 'Check the platform before leaving and look for the marked signs.';
  const reading = main.locator('[data-reading-root]');
  const live = reading.locator('[data-semantic-key="voice-live"]');
  await page.evaluate(text => window.fixtureVoiceEvent({ type: 'transcript', role: 'user', text }), transcript);
  await live.getByText(transcript, { exact: true }).waitFor();
  await call.getByRole('button', { name: '麦克风静音', exact: true }).click();
  await call.getByRole('status').filter({ hasText: '麦克风已静音' }).waitFor();
  assert.equal(await live.getByText(transcript, { exact: true }).isVisible(), true);
  await page.evaluate(text => window.fixtureVoiceEvent({ type: 'transcript', role: 'assistant', text }), 'The platform is clear.');
  await live.getByText('The platform is clear.', { exact: false }).waitFor();
  await page.setViewportSize({ width: 420, height: 720 });
  await page.evaluate(() => document.documentElement.style.setProperty('font-size', '200%', 'important'));
  await live.evaluate(node => node.lastElementChild.scrollIntoView({ block: 'end' }));
  await page.waitForFunction(() => {
    const toolbar = document.querySelector('[data-semantic-key="voice-call-controls"]');
    const live = document.querySelector('[data-semantic-key="voice-live"]');
    const area = toolbar?.getBoundingClientRect();
    const reader = live?.closest('[data-reading-root]')?.getBoundingClientRect();
    return area && reader && area.bottom <= reader.top + 1 &&
      [...toolbar.querySelectorAll('button')].every(button => {
        const bounds = button.getBoundingClientRect();
        const hit = document.elementFromPoint(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
        return bounds.bottom <= area.bottom + 1 && button.contains(hit);
      });
  });
  await end.click();
  await stopping.promise;
  const pending = main.getByRole('status').filter({ hasText: '正在将收到的转写写入对话' });
  await pending.waitFor();
  assert.ok(await pending.evaluate(status => {
    const bounds = status.getBoundingClientRect();
    const reader = document.querySelector('[data-reading-root]').getBoundingClientRect();
    return bounds.top >= 0 && bounds.bottom <= reader.top + 1 && bounds.bottom <= innerHeight;
  }), 'The save status remains visible above the transcript after hanging up in large type');
  await live.getByText('待保存的转写', { exact: true }).waitFor();
  const actions = main.getByRole('button', { name: '对话操作', exact: true });
  const menu = page.getByRole('menu', { name: '对话操作', exact: true });
  const archive = menu.getByRole('button', { name: '归档对话', exact: true });
  await actions.click();
  await archive.waitFor();
  assert.equal(await archive.isDisabled(), true);
  await menu.getByLabel('转写正在写入，完成后即可归档。', { exact: true }).waitFor();
  await page.waitForFunction(() => window.fixtureTrackStopped);
  const committed = await running.service.journal.execute({ kind: 'command', command: {
    op: 'record_speech_transcript', task_id, session_id: session, item_id: 'utterance', speaker: 'user',
    completion: 'interrupted', text: transcript,
  } });
  assert.equal(committed.reply.ok, true);
  drained.resolve();
  await pending.waitFor({ state: 'hidden' });
  await archive.and(page.locator(':enabled')).waitFor();
  await page.keyboard.press('Escape');
  await main.getByRole('status').filter({ hasText: '语音对话已结束。已保存 1 段转写，可在对话中查看。' }).waitFor();
  await live.waitFor({ state: 'hidden' });
  await reading.getByText(transcript, { exact: true }).waitFor();
  const spokenTitle = `语音 · Check the platform before leaving… · #${task_id}`;
  await main.getByRole('heading', { name: spokenTitle, exact: true }).waitFor();
  await page.setViewportSize({ width: 1280, height: 900 });
  await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
  await actions.click();
  const archived = page.waitForResponse(response => response.url().endsWith('/api/browser/command')
    && response.request().postDataJSON()?.command?.op === 'archive');
  await archive.click();
  assert.equal((await (await archived).json()).reply.ok, true);
  await page.getByRole('button', { name: '设置', exact: true }).click();
  const settings = page.getByRole('dialog', { name: '设置', exact: true });
  await settings.getByRole('radio', { name: '已归档会话', exact: true }).click();
  await settings.getByRole('searchbox', { name: '按标题搜索已归档会话', exact: true }).fill('Check the platform');
  await settings.getByRole('button', { name: spokenTitle, exact: true }).click();
  await main.getByRole('heading', { name: spokenTitle, exact: true }).waitFor();
  await main.locator('[data-reading-root]').getByText(transcript, { exact: true }).waitFor();
});

test('pointing at a streaming paragraph shares the range while writing and speech stay independent', async t => {
  const { page, command, requests, emit, finish, running } = await browserFixture(t);
  const session = await voicePeer(page);
  const selections = [];
  await page.route(`**/api/audio/sessions/${session}/reading?*`, route => {
    selections.push(route.request().postDataJSON());
    return route.fulfill({ json: {} });
  });
  await page.route(`**/api/audio/sessions/${session}/stop?*`, route => route.fulfill({ json: { transcripts: 0 } }));
  const { task_id } = await command({ op: 'create', profile: 'interactive', message: 'Write a long lesson' });
  await page.goto(`${running.address}/#conversation=${task_id}`);
  await page.reload();
  const main = page.getByRole('main');
  const draft = main.getByRole('combobox', { name: 'Message', exact: true });
  await draft.fill('Unsent draft');
  const live = main.getByRole('button', { name: '开始 GPT Live 语音对话', exact: true });
  await live.click();
  await main.locator('[data-semantic-key="voice-call-controls"]').waitFor();
  assert.equal(await live.count(), 0);
  assert.equal(requests.length, 1);
  emit(0, Array.from({ length: 90 }, (_, n) => `段落 ${n} · 假设 🔭 · 结论\n\n`).join(''));
  const paragraph = main.getByText('段落 42 · 假设 🔭 · 结论', { exact: true });
  await paragraph.waitFor();
  const pointed = page.waitForRequest(`**/api/audio/sessions/${session}/reading?*`);
  await paragraph.evaluate(node => {
    node.scrollIntoView({ block: 'center' });
    const text = node.firstChild;
    const start = text.data.indexOf('假设');
    const range = new Range();
    range.setStart(text, start);
    range.setEnd(text, start + '假设 🔭'.length);
    getSelection().removeAllRanges();
    getSelection().addRange(range);
  });
  await pointed;
  const initial = await paragraph.boundingBox();
  emit(0, 'The writer continues.\n\n');
  await page.evaluate(() => window.fixtureVoiceEvent({ type: 'transcript', role: 'assistant', text: 'Discussing this hypothesis' }));
  await main.getByText('The writer continues.', { exact: true }).waitFor();
  assert.equal(selections.at(-1).task_id, task_id);
  assert.equal(selections.at(-1).selection, '假设 🔭');
  assert.match(selections.at(-1).before, /段落 42/);
  assert.match(selections.at(-1).after, /结论/);
  assert.equal(await page.evaluate(() => getSelection().toString()), '假设 🔭');
  const verifyReading = async () => {
    await page.waitForFunction(() => getSelection().toString() === '假设 🔭');
    assert.ok(Math.abs((await paragraph.boundingBox()).y - initial.y) < 3);
    assert.equal(await draft.inputValue(), 'Unsent draft');
  };
  await verifyReading();
  // Let another turn commit between requesting the page and observing its cursor.
  await page.route('**/api/browser/state?history=*', async route => {
    const turn = await running.service.journal.execute({ kind: 'command', command: {
      op: 'record_speech_transcript', task_id, session_id: session, item_id: 'follow-up',
      speaker: 'user', completion: 'completed', text: 'And the other assumption?',
    } });
    assert.equal(turn.reply.ok, true);
    await route.continue();
  }, { times: 1 });
  const committed = await running.service.journal.execute({ kind: 'command', command: {
    op: 'record_speech_transcript', task_id, session_id: session, item_id: 'local-discussion',
    speaker: 'assistant', completion: 'completed', text: 'Discussing this hypothesis',
  } });
  assert.equal(committed.reply.ok, true);
  const archive = main.locator('[data-semantic-key="voice-history"]');
  await archive.locator('summary').filter({ hasText: '2 段转写' }).waitFor();
  assert.equal(await archive.evaluate(node => node.open), false);
  await verifyReading();
  finish(0);
  await main.getByRole('status').filter({ hasText: /^执行中$/u }).waitFor({ state: 'hidden' });
  await paragraph.waitFor();
  await verifyReading();
  assert.equal(await draft.inputValue(), 'Unsent draft');
  await draft.focus();
  await page.evaluate(() => window.fixtureVoiceEvent({ type: 'work', text: '子代理 #1 · 处理中' }));
  await main.getByText('子代理 #1 · 处理中', { exact: true }).waitFor();
  assert.equal(await draft.evaluate(node => document.activeElement === node), true);
  await draft.fill('Check the units in the derivation.');
  await draft.press('Enter');
  await main.getByText('Check the units in the derivation.', { exact: true }).waitFor();
  await main.getByRole('button', { name: '返回最新消息', exact: true }).waitFor();
  assert.ok(Math.abs((await paragraph.boundingBox()).y - initial.y) < 3);
  await draft.fill('Unsent draft');
  await main.getByRole('button', { name: '结束语音对话' }).click();
  await live.waitFor();
  assert.equal(await draft.inputValue(), 'Unsent draft');
  await archive.locator('summary').click();
  await archive.getByText('Discussing this hypothesis', { exact: true }).waitFor();
  await archive.getByText('And the other assumption?', { exact: true }).waitFor();
});

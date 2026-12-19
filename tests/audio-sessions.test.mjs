import test from 'node:test';
import assert from 'node:assert/strict';
import { on } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { setTimeout as delay } from 'node:timers/promises';
import { Service } from '../host/service.mjs';
import { defaultConfig, validateConfig } from '../host/config.mjs';
import { interactiveMarkdownFixture } from './fixtures/interactive-markdown.mjs';
import { taskIdle } from './fixtures/task-idle.mjs';

async function eventually(observe) {
  const deadline = Date.now() + 5000;
  while (Date.now() < deadline) {
    const result = await observe();
    if (result) return result;
    await delay(5);
  }
  assert.fail('Audio public behavior did not settle within five seconds');
}

function transport(upgradeStatus = () => undefined) {
  const sockets = [];
  const calls = [];
  class Socket extends EventTarget {
    readyState = 0;
    sent = [];
    handlers = new Map();
    constructor() {
      super(); sockets.push(this);
      const rejection = upgradeStatus(sockets.length - 1);
      queueMicrotask(() => {
        if (rejection) this.handlers.get('unexpected-response')({}, { statusCode: rejection, destroy() {} });
        else { this.readyState = 1; this.dispatchEvent(new Event('open')); }
      });
    }
    on(name, listener) { this.handlers.set(name, listener); }
    send(value) { this.sent.push(JSON.parse(value)); }
    close() { this.readyState = 3; this.dispatchEvent(Object.assign(new Event('close'), { code: 1000 })); }
    terminate() { this.close(); }
    provider(value) { this.dispatchEvent(new MessageEvent('message', { data: JSON.stringify(value) })); }
  }
  return {
    sockets, calls,
    options: {
      WebSocketImpl: Socket,
      routeSpeech: async () => JSON.stringify({ mode: 'discuss', note: '' }),
      authorityFactory: () => ({
        async connections() { return [{ id: 'audio-fixture', source: 'chatgpt_audio', authorized: true }]; },
        async authorize() { return { headers: {}, account_id: 'test-account' }; },
        async close() {},
      }),
      fetchImpl: async (_url, request) => {
        calls.push(JSON.parse(request.body));
        return new Response('v=0\r\n', { status: 201, headers: { location: 'https://api.openai.com/v1/live/rtc_test' } });
      },
    },
  };
}

async function serviceFixture(t, wire = transport()) {
  const home = await mkdtemp(path.join(os.tmpdir(), 'selvedge-audio-'));
  const service = await Service.open({ home, cwd: home,
    config: validateConfig({ ...defaultConfig, chatgpt: false,
      profiles: { demo: { provider: 'echo', model: 'echo' } } }), audioOptions: wire.options });
  t.after(async () => { await service.close(); await rm(home, { recursive: true, force: true }); });
  const created = await service.command({ op: 'create_idle', profile: 'demo' });
  assert.equal(created.reply.ok, true);
  const task_id = created.reply.result.task_id;
  const read = async () => (await service.command({ op: 'read', task_id })).reply.result.messages;
  return { service, wire, task_id, read, directory: home };
}

test('a spoken title and a later written title keep their first eligible source across restart', async t => {
  const { service, wire, task_id, read, directory } = await serviceFixture(t);
  const events = [];
  service.on('audio', event => events.push(event));
  const browser_id = 'voice-title';
  const session = await service.audioCreate({ browser_id, connection: 'audio-fixture', task_id, sdp: 'v=0' });
  await eventually(() => events.some(event => event.type === 'ready'));
  const socket = wire.sockets[0];
  async function transcript(id, role, text) {
    socket.provider({ type: 'turn.done', turn: { role, id, transcript: text } });
    await eventually(async () => (await read()).some(message => message.item_id === id));
  }
  const initialTitle = async () => (await service.command({ op: 'read', task_id })).reply.result.task.title;
  await transcript('assistant', 'assistant', 'Read the entrance notice.');
  await transcript('punctuation', 'user', '...!?');
  assert.equal(await initialTitle(), `Task #${task_id}`);

  const firstSpoken = 'Check the east entrance';
  await transcript('first-spoken', 'user', firstSpoken);
  await transcript('later-spoken', 'user', 'The north gate is open.');
  await service.audioStop(session.id, browser_id);
  await service.close();

  const open = () => Service.open({ home: directory, cwd: directory, config: validateConfig({
    ...defaultConfig, chatgpt: false, profiles: { demo: { provider: 'echo', model: 'echo' } },
  }) });
  let reopened = await open();
  async function command(input) {
    const { reply } = await reopened.command(input);
    assert.equal(reply.ok, true, JSON.stringify(reply));
    return reply.result;
  }
  try {
    const spoken = await command({ op: 'search_history', query: firstSpoken, include_titles: true });
    const spokenTitle = `语音 · ${firstSpoken} · #${task_id}`;
    assert.deepEqual(spoken.hits.map(hit => [hit.kind ?? hit.role, hit.task.title]), [
      ['title', spokenTitle], ['user', spokenTitle],
    ]);
    const firstWritten = 'Write down the entrance plan';
    await command({ op: 'send', task_id, message: firstWritten });
    await taskIdle(reopened, task_id);
    await command({ op: 'send', task_id, message: 'Confirm the last point as well.' });
    await taskIdle(reopened, task_id);
    await reopened.close();
    reopened = await open();
    assert.equal((await command({ op: 'read', task_id })).task.title, firstWritten);
  } finally {
    await reopened.close();
  }
});

test('voice control resolves referenced turns, commits before publication and flushes tails once', async t => {
  const wire = transport();
  wire.options.routeSpeech = async () => JSON.stringify({ mode: 'send', note: '' });
  const { service, task_id, read } = await serviceFixture(t, wire);
  const published = [];
  const visibleCommits = [];
  service.on('audio', event => {
    published.push(event);
    if (event.type === 'transcript' && event.final) visibleCommits.push(read().then(messages =>
      assert.ok(messages.some(message => message.item_id === event.item_id), 'A final transcript must already be committed when published')));
  });
  const result = await service.audioCreate({ browser_id: 'browser', connection: 'audio-fixture', task_id, sdp: 'v=0' });
  await eventually(() => published.some(event => event.type === 'ready'));
  const socket = wire.sockets[0];
  socket.provider({ type: 'delegation.created', item: { type: 'delegation', target: 'client', id: 'work', user_bidi_turn_id: 'turn', content: [] } });
  socket.provider({ type: 'delegation.created', item: { type: 'delegation', target: 'client', id: 'next-work', user_bidi_turn_id: 'turn', content: [] } });
  socket.provider({ type: 'turn.created', turn: { role: 'user', id: 'turn', transcript: 'Please explain the answer' } });
  assert.equal(socket.sent.some(event => event.delegation_item_id === 'work'), false);
  socket.provider({ type: 'turn.done', turn: { role: 'user', id: 'turn', transcript: 'Please explain the answer in full' } });
  const accepted = await eventually(() => socket.sent.find(event => event.type === 'delegation.context.append' && event.delegation_item_id === 'work'));
  assert.ok(accepted.content.some(part => typeof part.text === 'string' && part.text.trim()),
    'The committed delegation supplies feedback to the voice session');
  assert.ok((await read()).some(message => message.role === 'speech_delegation_receipt' && message.delegation_id === 'work' && message.content.includes('Please explain the answer in full')));
  assert.deepEqual((await read()).filter(message => message.role === 'speech_delegation_receipt').map(message => message.delegation_id), ['work']);
  socket.provider({ type: 'output_transcript.added', item: { text: 'unfinished answer' } });
  await eventually(() => published.some(event => event.type === 'transcript' && event.text === 'unfinished answer'));
  await Promise.all([service.audioStop(result.id, 'browser'), service.audioDisconnect(result.id, 'browser')]);
  socket.provider({ type: 'turn.done', turn: { role: 'assistant', id: 'late', transcript: 'late callback' } });
  await delay(10);
  const messages = await read();
  assert.equal(messages.filter(message => message.role === 'speech_transcript' && message.content === 'unfinished answer').length, 1);
  assert.equal(messages.some(message => message.item_id === 'late'), false);
  assert.equal(published.filter(event => event.type === 'stopped').length, 1);
  await Promise.all(visibleCommits);
});

test('a stopped voice session cannot close or write to the same browser after reconnect', async t => {
  const { service, wire, task_id, read } = await serviceFixture(t);
  const events = [];
  service.on('audio', event => events.push(event));
  const input = { browser_id: 'browser', connection: 'audio-fixture', task_id, sdp: 'v=0' };
  const first = await service.audioCreate(input);
  await eventually(() => events.some(event => event.type === 'ready' && event.session_id === first.id));
  wire.sockets[0].provider({ type: 'turn.done', turn: { role: 'user', id: 'earlier', transcript: 'Prior committed input' } });
  await eventually(async () => (await read()).some(message => message.item_id === 'earlier'));
  await service.audioStop(first.id, input.browser_id);
  const second = await service.audioCreate(input);
  assert.notEqual(second.id, first.id);
  assert.deepEqual(wire.calls[1].session.initial_items, [
    { type: 'message', role: 'user', content: [{ type: 'input_text', text: 'Prior committed input' }] },
  ]);
  await eventually(() => events.some(event => event.type === 'ready' && event.session_id === second.id));
  wire.sockets[0].provider({ type: 'output_transcript.added', item: { text: 'retired data' } });
  wire.sockets[0].close();
  wire.sockets[1].provider({ type: 'turn.done', turn: { role: 'user', id: 'current', transcript: 'current input' } });
  await eventually(async () => (await read()).some(message => message.item_id === 'current' && message.content === 'current input'));
  assert.equal((await read()).some(message => message.content === 'retired data'), false);
  assert.equal(events.some(event => event.text === 'retired data'), false);
  assert.equal(events.some(event => event.session_id === second.id && ['error', 'stopped'].includes(event.type)), false);
  await service.audioStop(second.id, input.browser_id);
});

test('a live voice transcript stays responsive with thousands of earlier ordinary messages', { timeout: 60000 }, async t => {
  const wire = transport();
  const fixture = await interactiveMarkdownFixture({ audioOptions: wire.options });
  t.after(() => fixture.close());
  async function prepareConversation(size) {
    const { reply } = await fixture.command({ op: 'create_idle', profile: 'interactive' });
    assert.equal(reply.ok, true);
    const task = reply.result.task_id;
    let cursor = 0;
    for (let start = 0; start < size; start += 8192) {
      const request = fixture.requests.length;
      const { reply } = await fixture.command({ op: 'send', task_id: task, message: 'Prepare the next part of the report.' });
      assert.equal(reply.ok, true);
      await eventually(() => fixture.requests[request]);
      fixture.finish(request, { output: Array.from({ length: Math.min(size - start, 8192) }, (_, item) => ({
        id: `msg_${request}_${item}`, role: 'assistant', type: 'message',
        content: [{ type: 'output_text', text: `Report passage ${start + item + 1}.` }],
      })) });
      ({ cursor } = await taskIdle(fixture.running.service, task, 30000));
    }
    assert.ok(cursor >= size);
    return { task, cursor };
  }
  const short = await prepareConversation(64);
  const long = await prepareConversation(16384);
  await fixture.restart();

  const transcript = 'Keep this voice transcript with the report.';
  const browser_id = 'voice-pressure';
  const itemCount = 96;
  const { service } = fixture.running;
  async function observeAudio(matches) {
    for await (const [event] of on(service, 'audio', { signal: AbortSignal.timeout(5000) })) {
      if (matches(event)) return event;
    }
  }
  async function completeVoiceFollowUps({ task, cursor }) {
    const [ready, session] = await Promise.all([
      observeAudio(event => event.type === 'ready' && event.task_id === task),
      service.audioCreate({ browser_id, connection: 'audio-fixture', task_id: task, sdp: 'v=0' }),
    ]);
    assert.equal(ready.session_id, session.id);
    const socket = wire.sockets.at(-1);
    async function publish(item_id) {
      const published = observeAudio(event => event.session_id === session.id && event.type === 'transcript' &&
        event.final && event.item_id === item_id);
      socket.provider({ type: 'turn.done', turn: { role: 'user', id: item_id, transcript } });
      assert.equal((await published).text, transcript);
    }
    const start = performance.now();
    for (let index = 0; index < itemCount; index++) await publish(`voice-${index}`);
    const elapsed = performance.now() - start;
    await publish('voice-0');
    const result = await service.audioStop(session.id, browser_id);
    assert.equal(String(result.transcripts), String(itemCount));
    const { reply } = await fixture.command({ op: 'read', task_id: task, after: cursor, limit: 100 });
    assert.equal(reply.ok, true);
    assert.deepEqual(reply.result.messages.filter(message => message.role === 'speech_transcript')
      .map(message => [message.item_id, message.content]),
    Array.from({ length: itemCount }, (_, index) => [`voice-${index}`, transcript]));
    return elapsed;
  }
  const small = await completeVoiceFollowUps(short);
  const large = await completeVoiceFollowUps(long);
  assert.ok(large < Math.max(small + 50, small * 1.85),
    `Finalized voice transcripts took ${small.toFixed(0)} ms with 64 previous messages and ${large.toFixed(0)} ms with 16,384`);
});


test('voice activation recovers from an initial 404 and reports a persistent 404 failure', async t => {
  for (const recovers of [true, false]) {
    const { service, wire, task_id } = await serviceFixture(t, transport(attempt => recovers && attempt > 0 ? undefined : 404));
    const events = [];
    service.on('audio', event => events.push(event));
    const session = await service.audioCreate({ browser_id: 'browser', connection: 'audio-fixture', task_id, sdp: 'v=0' });
    await eventually(() => events.some(event => event.type === (recovers ? 'ready' : 'stopped')));
    assert.ok(wire.sockets.length > 1);
    assert.equal(events.filter(event => event.type === 'ready').length, recovers ? 1 : 0);
    assert.equal(events.filter(event => event.type === 'error').length, recovers ? 0 : 1);
    if (recovers) await service.audioStop(session.id, 'browser');
  }
});

test('stopping voice drains received transcripts and its final tail once into Task history', async t => {
  const { service, wire, task_id, read } = await serviceFixture(t);
  const events = [];
  service.on('audio', event => events.push(event));
  const session = await service.audioCreate({ browser_id: 'browser', connection: 'audio-fixture', task_id, sdp: 'v=0' });
  await eventually(() => events.some(event => event.type === 'ready'));
  const socket = wire.sockets[0];
  socket.provider({ type: 'output_transcript.added', item: { text: 'Yes, first draft' } });
  socket.provider({ type: 'turn.created', turn: { role: 'assistant', id: 'first', transcript: 'Yes, first draft' } });
  socket.provider({ type: 'turn.done', turn: { role: 'assistant', id: 'first', transcript: 'first committed answer' } });
  socket.provider({ type: 'turn.done', turn: { role: 'assistant', id: 'second', transcript: 'second received answer' } });
  socket.provider({ type: 'output_transcript.added', item: { text: 'latest unfinished tail' } });
  await assert.rejects(service.command({ op: 'archive', task_id }), /请先结束语音通话/u);
  const stopped = await service.audioStop(session.id, 'browser');
  const expected = ['first committed answer', 'second received answer', 'latest unfinished tail'];
  assert.equal(String(stopped.transcripts), String(expected.length));
  assert.equal((await service.command({ op: 'archive', task_id })).reply.ok, true);
  assert.deepEqual((await read()).filter(message => message.role === 'speech_transcript').map(message => message.content), expected);
  assert.deepEqual(events.filter(event => event.type === 'transcript' && event.final).map(event => event.text), expected);
  assert.equal(events.filter(event => event.type === 'stopped').length, 1);
});

test('a failed speech journal write publishes no acceptance and reopens with only its committed prefix', async t => {
  const { service, wire, task_id, read, directory } = await serviceFixture(t);
  const events = [];
  service.on('audio', event => events.push(event));
  const session = await service.audioCreate({ browser_id: 'browser', connection: 'audio-fixture', task_id, sdp: 'v=0' });
  await eventually(() => events.some(event => event.type === 'ready'));
  const socket = wire.sockets[0];
  socket.provider({ type: 'turn.done', turn: { role: 'user', id: 'prefix', transcript: 'acknowledged speech' } });
  await eventually(() => events.some(event => event.item_id === 'prefix' && event.final));
  const committed = (await read()).filter(message => message.role === 'speech_transcript');
  assert.deepEqual(committed.map(message => [message.item_id, message.content]), [['prefix', 'acknowledged speech']]);
  const database = new DatabaseSync(path.join(directory, 'journal.sqlite'));
  try {
    database.exec("CREATE TRIGGER reject_speech_write BEFORE UPDATE ON state BEGIN SELECT RAISE(ABORT, 'speech disk write failed'); END");
    socket.provider({ type: 'turn.done', turn: { role: 'user', id: 'rejected', transcript: 'uncommitted request' } });
    socket.provider({ type: 'turn.done', turn: { role: 'user', id: 'suffix', transcript: 'must not commit after failure' } });
    socket.provider({ type: 'delegation.created', item: { type: 'delegation', target: 'client', id: 'unaccepted-work', user_bidi_turn_id: 'rejected', content: [] } });
    socket.provider({ type: 'output_transcript.added', item: { text: 'failed session tail' } });
    const stopped = await service.audioStop(session.id, 'browser');
    assert.equal(stopped.transcripts, null);
    await assert.rejects(service.command({ op: 'read', task_id }), /speech disk write failed/);
    assert.deepEqual(events.filter(event => event.type === 'transcript' && event.final).map(event => event.item_id), ['prefix']);
    assert.equal(socket.sent.some(event => event.type === 'delegation.context.append' && event.delegation_item_id === 'unaccepted-work'), false);
    await service.close();
    database.exec('DROP TRIGGER reject_speech_write');
  } finally { database.close(); }
  const reopened = await Service.open({ home: directory, cwd: directory,
    config: validateConfig({ ...defaultConfig, chatgpt: false }), audioOptions: wire.options });
  try {
    const recovered = await reopened.command({ op: 'read', task_id });
    assert.equal(recovered.reply.ok, true);
    assert.deepEqual(recovered.reply.result.messages.filter(message => message.role === 'speech_transcript'), committed);
    assert.equal(recovered.reply.result.messages.some(message => message.role === 'speech_delegation_receipt'), false);
  } finally { await reopened.close(); }
});

test('accepted Task progress reaches the active voice provider', async t => {
  const { service, wire, task_id, read } = await serviceFixture(t);
  const events = [];
  service.on('audio', event => events.push(event));
  const session = await service.audioCreate({ browser_id: 'browser', connection: 'audio-fixture', task_id, sdp: 'v=0' });
  await eventually(() => events.some(event => event.type === 'ready'));
  const messages = ['first progress delivery', 'second progress delivery'];
  assert.equal((await service.command({ op: 'send', task_id, message: messages[0] })).reply.ok, true);
  await eventually(async () => (await read()).some(message => message.role === 'model_context' && message.content?.item?.role === 'assistant'));
  assert.equal((await service.command({ op: 'send', task_id, message: messages[1] })).reply.ok, true);
  await eventually(async () => (await read()).filter(message => message.role === 'model_context' && message.content?.item?.role === 'assistant').length === 2);
  await eventually(() => {
    const progress = wire.sockets[0].sent.filter(event => ['session.context.append', 'delegation.context.append'].includes(event.type))
      .flatMap(event => event.content ?? []).map(part => part.text ?? '');
    return messages.every(message => progress.some(text => text.includes(message)));
  });
  await service.audioStop(session.id, 'browser');
});

test('a reader can delegate alongside a streaming task, discuss the result and address the writer once', async t => {
  const wire = transport();
  const decisions = [
    { mode: 'discuss', note: '' },
    { mode: 'agent', note: 'Check the selected assumption.' },
    { mode: 'live', note: 'Use a local tool.' },
    { mode: 'send', note: 'The source gives a different period.' },
  ];
  const observations = [];
  wire.options.routeSpeech = async ({ background }) => {
    observations.push(background);
    return background ? decisions.shift().note : JSON.stringify(decisions[0].mode === 'discuss' ? decisions.shift() : decisions[0]);
  };
  const fixture = await interactiveMarkdownFixture({ audioOptions: wire.options });
  t.after(() => fixture.close());
  const { service } = fixture.running;
  const command = async input => {
    const { reply } = await fixture.command(input);
    assert.ok(reply.ok, JSON.stringify(reply));
    return reply.result;
  };
  const { task_id } = await command({ op: 'create', profile: 'interactive', message: 'Write a report.' });
  await eventually(() => fixture.requests.length === 1);
  fixture.emit(0, 'The orbital period is 600 days.');
  const browser_id = 'shared-reading';
  const { id } = await service.audioCreate({ browser_id, task_id, connection: 'audio-fixture', sdp: 'v=0' });
  const socket = wire.sockets[0];
  const context = phrase => socket.sent.some(item => item.content?.some(part => part.text.includes(phrase)));
  await eventually(() => context('600 days'));
  const pointer = { task_id, anchor: 'stream-0', end_anchor: 'stream-0', offset: 22, before: 'period is ', selection: '600 days', after: '.' };
  await assert.rejects(service.audioReading(id, 'other-browser', pointer));
  await assert.rejects(service.audioReading(id, browser_id, { ...pointer, task_id: task_id + 1 }));
  await service.audioReading(id, browser_id, pointer);
  assert.ok(context('Current reading selection'));
  socket.provider({ type: 'turn.created', turn: { id: 'empty', role: 'user', transcript: '' } });
  socket.provider({ type: 'turn.done', turn: { id: 'empty', role: 'user', transcript: ' ' } });
  const privateText = 'A private tangent about Mars';
  socket.provider({ type: 'turn.done', turn: { id: 'quiet', role: 'user', transcript: privateText } });
  function delegate(id, text) {
    socket.provider({ type: 'delegation.created', item: { id, type: 'delegation', target: 'client',
      content: [{ type: 'input_text', text }] } });
  }
  await eventually(() => observations.length === 1);
  assert.equal(fixture.requests.length, 1);
  socket.provider({ type: 'turn.done', turn: { role: 'user', id: 'verify', transcript: 'Ask an agent to verify this.' } });
  socket.provider({ type: 'delegation.created', item: { id: 'late', type: 'delegation', target: 'client',
    user_bidi_turn_id: 'verify', content: [] } });
  await eventually(() => fixture.requests.length === 2);
  assert.equal(observations[1], undefined);
  assert.deepEqual(observations[2].reading, pointer);
  assert.equal(fixture.requests[0].closed, false);
  await command({ op: 'send', task_id, message: 'Include the units.' });
  delegate('tool', 'Look it up yourself.');
  await eventually(() => fixture.requests.length === 3);
  fixture.finish(1, { text: 'The verified result is 687 days.' });
  await eventually(() => context('687 days'));
  assert.equal(context('Check the selected assumption.'), false,
    'The agent assignment is not a finding from the agent');
  delegate('tell', 'Tell the main writer what you found.');
  await eventually(() => context('send accepted'));
  assert.ok(observations.at(-1).recent_work.some(text => text.includes('687 days')));
  const parent = await command({ op: 'read', task_id });
  const receipts = parent.messages.filter(item => item.role === 'speech_delegation_receipt');
  assert.deepEqual(receipts.map(item => item.mode), ['agent', 'live', 'send']);
  assert.notEqual(receipts[0].worker_id, receipts[1].worker_id);
  assert.ok(socket.sent.every(item => item.channel === 'commentary'));
  await service.audioStop(id, browser_id);
  fixture.finish(2, { text: 'Tool work survived hangup.' });
  fixture.finish(0);
  await eventually(() => fixture.requests.length === 4);
  const request = JSON.stringify(fixture.requests[3].input);
  assert.ok(request.includes('Include the units.') && request.includes('different period'));
  assert.ok(!request.includes(privateText) && !request.includes('Look it up yourself.'));
  fixture.finish(3, { text: 'Revised.' });
  const work = await taskIdle(service, receipts[1].worker_id);
  assert.match(JSON.stringify(work.messages), /Tool work survived hangup/);
  await taskIdle(service, task_id);
  const resumed = await service.audioCreate({ browser_id, task_id, connection: 'audio-fixture', sdp: 'v=0' });
  const resumedSocket = wire.sockets.at(-1);
  await eventually(() => resumedSocket.sent.some(item =>
    item.content?.some(part => part.text.includes('Tool work survived hangup.'))));
  assert.equal(resumedSocket.sent.some(item => item.content?.some(part =>
    part.text.includes('Use a local tool.') || part.text.includes('Check the selected assumption.'))), false);
  assert.equal(fixture.requests.length, 4);
  await service.audioStop(resumed.id, browser_id);
});

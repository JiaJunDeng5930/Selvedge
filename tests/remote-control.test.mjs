import test from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { randomBytes, randomUUID } from 'node:crypto';
import { lstat, mkdir, readFile, realpath, stat, symlink, unlink, writeFile } from 'node:fs/promises';
import { setTimeout as delay } from 'node:timers/promises';
import path from 'node:path';
import { defaultConfig, validateConfig } from '../host/config.mjs';
import { Service } from '../host/service.mjs';
import { RemoteConnector } from '../host/remote-connector.mjs';
import { provisionRemote } from '../host/remote-control.mjs';
import { home, taskIdle } from './support.mjs';

async function until(condition) {
  const deadline = Date.now() + 5000;
  while (Date.now() < deadline) {
    const result = await condition();
    if (result) return result;
    await delay(10);
  }
  throw new Error('Remote fixture did not reach its physical boundary');
}

test('private identity publication and lost remote command receipts survive restart', async t => {
  const base = await realpath(await home(t));
  const directory = path.join(base, 'state');
  const workspace = path.join(base, 'project');
  await mkdir(workspace);
  const guidance = path.join(workspace, 'AGENTS.override.md');
  await writeFile(guidance, 'Observe the remote task workspace.');
  const enrollmentToken = randomBytes(32).toString('base64url');
  const controller_id = 'a'.repeat(64);
  const pairing_id = randomUUID();
  const registrations = [];
  let socket;
  let publishedGrants = [];
  let lostReply;
  // This peer only delivers wire messages; grants and receipts come from the
  // production service and its actual SQLite journal.
  const relay = Bun.serve({ hostname: '127.0.0.1', port: 0,
    async fetch(request, server) {
      if (new URL(request.url).pathname === '/v1/hosts/register') {
        assert.equal(request.headers.get('authorization'), `Bearer ${enrollmentToken}`);
        const identity = await request.json();
        registrations.push(identity);
        return Response.json({ host_id: identity.host_id }, { status: 201 });
      }
      if (server.upgrade(request)) return;
      return new Response(null, { status: 426 });
    },
    websocket: {
      open(peer) { socket = peer; },
      message(peer, text) {
        const frame = JSON.parse(text);
        if (frame.type === 'hello') peer.send(JSON.stringify({ type: 'ready', version: 1 }));
        if (frame.type === 'grants') publishedGrants = frame.grants;
        if (frame.type === 'pairing') peer.send(JSON.stringify({ type: 'pair_request',
          request_id: pairing_id, controller_id, label: 'Local owner approved device' }));
        if (frame.type === 'ping') peer.send(JSON.stringify({ type: 'pong' }));
        if (frame.type === 'response' && frame.response.id === 'lost') {
          // The relay observes the committed response but loses it before
          // controller delivery, using only the public wire boundary.
          peer.terminate();
          lostReply = frame.response.result.reply;
        }
      },
    },
  });
  let service;
  t.after(async () => { await service?.close(); await relay.stop(true); });
  const relayUrl = `http://127.0.0.1:${relay.port}`;
  const provision = { home: directory, relayUrl, enrollmentToken, allowLoopback: true };
  const [firstIdentity, secondIdentity] = await Promise.all([provisionRemote(provision), provisionRemote(provision)]);
  assert.deepEqual(firstIdentity, secondIdentity);
  assert.deepEqual(registrations[0], registrations[1], 'Concurrent initializers register the same completed private identity');
  const filename = path.join(directory, 'remote-identity.json');
  assert.equal((await stat(filename)).mode & 0o477, 0o400,
    'Published credentials must be owner-readable and deny group/other permissions');
  const identity = JSON.parse(await readFile(filename, 'utf8'));
  assert.equal(identity.host_id, firstIdentity.host_id);
  const config = { ...validateConfig({ ...defaultConfig, chatgpt: false,
    profiles: { demo: { provider: 'echo', model: 'echo' } } }), remote: { relay_url: relayUrl } };
  const options = { home: directory, cwd: workspace, config, remoteOptions: { allowLoopback: true } };
  service = await Service.open(options);
  await service.remote.enable();
  await until(async () => (await service.remote.status()).connection.connected);

  const submit = service.command.bind(service);
  let statusQueries = 0;
  service.command = (command, ...arguments_) => {
    if (command.op === 'remote_status') statusQueries++;
    return submit(command, ...arguments_);
  };
  assert.equal((await service.remote.enable()).enabled, true);
  assert.equal(statusQueries, 0, 'Enabling an already enabled transport uses the command reply');
  const unrelated = await service.command({ op: 'create_work', name: 'Unrelated local work' });
  assert.equal(unrelated.reply.ok, true);
  assert.equal(unrelated.durable, true);
  assert.equal(statusQueries, 0, 'A durable commit outside remote authority needs no reconciliation query');

  await service.remote.pair();
  await until(() => service.remote.pending().some(request => request.request_id === pairing_id));
  assert.deepEqual(publishedGrants, []);
  const grant = await service.remote.approve(pairing_id, { read: true, control: true, configure: true, approve: false });
  await until(() => publishedGrants.some(item => item.controller_id === controller_id && item.grant_epoch === grant.grant_epoch));

  const request_id = randomUUID();
  const command = { op: 'create', profile: 'demo', message: 'Retain this remote command after reply loss.',
    settings: { workspace: { roots: [workspace], primary_root: workspace } } };
  const connection = { connection_id: 'lost-reply', controller_id, grant_epoch: grant.grant_epoch };
  socket.send(JSON.stringify({ type: 'controller_open', ...connection }));
  socket.send(JSON.stringify({ type: 'request', ...connection,
    request: { id: 'lost', method: 'command', params: { request_id, command } } }));
  const reply = await until(() => lostReply);
  assert.equal(reply.ok, true, JSON.stringify(reply));
  await taskIdle(service, reply.result.task_id);
  await service.close();
  service = await Service.open(options);
  // Retrying a receipt must precede new filesystem observations, including a
  // source that became unreadable after this service finished opening.
  await unlink(guidance);
  await symlink(filename, guidance);
  const retried = await service.remoteCommand(controller_id, grant.grant_epoch, { request_id, command });
  assert.deepEqual(retried.reply, reply);
  const listed = await service.command({ op: 'list' });
  assert.equal(listed.reply.ok, true, JSON.stringify(listed.reply));
  assert.deepEqual(listed.reply.result.tasks.map(task => task.id), [reply.result.task_id]);
  await service.close();
  await unlink(filename);
  await promisify(execFile)('mkfifo', ['-m', '600', filename]);
  const existing = await lstat(filename, { bigint: true });
  const registered = registrations.length;
  await assert.rejects(provisionRemote(provision), error => {
    assert.equal(String(error).includes(enrollmentToken), false, 'Refusal must not expose the enrollment credential');
    return true;
  });
  const retained = await lstat(filename, { bigint: true });
  assert.ok(retained.isFIFO(), 'Refusal must preserve the original non-regular identity path');
  assert.equal(retained.dev, existing.dev);
  assert.equal(retained.ino, existing.ino);
  assert.equal(registrations.length, registered, 'An unusable existing identity must not cause another registration');
});

test('committing remote commands stays responsive near receipt capacity', { timeout: 120000 }, async t => {
  const directory = await home(t);
  const options = { home: directory, cwd: directory, config: validateConfig({
    ...defaultConfig, chatgpt: false, profiles: { demo: { provider: 'echo', model: 'echo' } },
  }) };
  const hostId = randomUUID();
  let service, connector, socket, receive;
  const relay = Bun.serve({ hostname: '127.0.0.1', port: 0,
    fetch(request, server) {
      if (new URL(request.url).pathname === `/v1/hosts/${hostId}/host` && server.upgrade(request)) return;
      return new Response(null, { status: 426 });
    },
    websocket: {
      open(peer) { socket = peer; peer.send(JSON.stringify({ type: 'ready', version: 1 })); },
      message(peer, data) {
        const frame = JSON.parse(data);
        if (frame.type === 'ping') peer.send(JSON.stringify({ type: 'pong' }));
        if (frame.type === 'response') receive?.(frame.response);
      },
    },
  });
  t.after(async () => { connector?.close(); await service?.close(); await relay.stop(true); });
  async function local(command) {
    const { reply } = await service.command(command);
    assert.equal(reply.ok, true, JSON.stringify(reply).slice(0, 400));
    return reply.result;
  }
  async function openConnections() {
    connector = new RemoteConnector({ relayUrl: relay.url.origin, hostId,
      hostToken: randomBytes(32).toString('base64url'), service, allowLoopback: true,
      getGrants: async () => (await local({ op: 'remote_status' })).grants });
    connector.start();
    await until(() => socket && connector.status().connected);
    const { grants } = await local({ op: 'remote_status' });
    for (const { controller_id, grant_epoch } of grants)
      socket.send(JSON.stringify({ type: 'controller_open', connection_id: controller_id, controller_id, grant_epoch }));
    await until(() => connector.status().controller_count === grants.length);
  }
  async function reopen() {
    connector.close();
    socket = undefined;
    await service.close();
    service = await Service.open(options);
    await openConnections();
  }
  async function request(grant, command, request_id = randomUUID()) {
    const { controller_id, grant_epoch } = grant;
    const id = randomUUID();
    const response = new Promise(resolve => { receive = resolve; });
    socket.send(JSON.stringify({ type: 'request', connection_id: controller_id, controller_id, grant_epoch,
      request: { id, method: 'command', params: { request_id, command } } }));
    let timeout;
    try {
      const result = await Promise.race([response, new Promise((_, reject) => {
        timeout = setTimeout(() => reject(new Error('A remote command did not receive its reply')), 5000);
      })]);
      assert.equal(result.id, id);
      assert.equal(result.result?.reply?.ok, true, JSON.stringify(result).slice(0, 400));
      return result.result.reply.result;
    } finally { clearTimeout(timeout); receive = undefined; }
  }
  const permissions = { read: true, control: true, configure: true, approve: false };
  service = await Service.open(options);
  await local({ op: 'remote_enable' });
  const controller_id = 'a'.repeat(64);
  const first = await local({ op: 'remote_grant', controller_id, permissions });
  const second = await local({ op: 'remote_grant', controller_id: 'b'.repeat(64), permissions });
  await openConnections();

  let selected = await local({ op: 'create_card', title: 'Selected report', description: 'Ready.' });
  let other = await local({ op: 'create_card', title: 'Deployment notes', description: 'Ready.' });
  const observed_at = String(Math.floor(Date.now() / 1000));
  const edit = (card, description) =>
    ({ op: 'update_card', card_id: card.card_id, revision: card.revision, observed_at, description });
  const original = edit(selected, 'First report.');
  const originalId = 'remote report 确认\0';
  const originalReply = await request(first, original, originalId);
  selected = originalReply;
  const retained = [];
  async function editAsSecond(description) {
    const command = edit(other, description);
    const id = randomUUID();
    other = await request(second, command, id);
    retained.push({ command, id, reply: other });
  }
  async function medianEditTime() {
    const samples = [];
    for (let sample = 0; sample < 15; sample++) {
      const start = performance.now();
      selected = await request(first, edit(selected, 'The current report is ready.'));
      samples.push(performance.now() - start);
    }
    return samples.sort((left, right) => left - right)[7];
  }
  await editAsSecond('The second device reported before the deployment.');
  const small = await medianEditTime();
  for (let index = 0; index < 980; index++) {
    if (index === 450) await editAsSecond('The second device reported during the deployment.');
    const description = `Deployment update ${index}. ` + 'The deployment status remains under observation. '.repeat(120);
    other = await request(first, edit(other, description));
  }
  const large = await medianEditTime();
  assert.ok(large < small * 3 + 5,
    `A remote edit committed in ${small.toFixed(2)} ms initially and ${large.toFixed(2)} ms near the receipt limit`);
  await reopen();
  assert.deepEqual(await request(first, original, originalId), originalReply);

  // Refreshing one grant commits removal of its receipts but leaves receipts
  // from another controller at their original command revisions.
  const refreshed = await local({ op: 'remote_grant', controller_id, permissions });
  await reopen();
  assert.equal((await local({ op: 'remote_status' })).receipt_count, retained.length);
  for (const { command, id, reply } of retained)
    assert.deepEqual(await request(second, command, id), reply);
  const fresh = await request(refreshed, edit(selected, 'The refreshed grant can reuse the request ID.'), originalId);
  assert.ok(fresh.revision > selected.revision);
});

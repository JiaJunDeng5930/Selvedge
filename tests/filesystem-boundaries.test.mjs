import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { execFile } from 'node:child_process';
import { access, chmod, lstat, mkdir, readFile, readdir, rm, symlink, unlink, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { promisify } from 'node:util';
import { setTimeout as delay } from 'node:timers/promises';
import { asyncToolResult, home, shellQuote } from './support.mjs';
import { defaultConfig, validateConfig } from '../host/config.mjs';
import { imageBytes } from './fixtures/image-data.mjs';
import { answer, filesystemChild, filesystemServer } from './fixtures/filesystem-boundaries-server.mjs';
import { contextChanges, contextContent } from './fixtures/context-observations.mjs';

async function write(filename, contents) {
  await mkdir(path.dirname(filename), { recursive: true });
  await writeFile(filename, contents);
  return filename;
}

async function historyRange(fixture, task, position, length = 1) {
  const query = new URLSearchParams({ history: task, after: position, limit: length,
    window_start: position, window_limit: length });
  const response = await fetch(`${fixture.running.address}/api/browser/state?${query}`, { headers: fixture.headers });
  assert.equal(response.status, 200);
  return response.json();
}

async function matchingFiles(directory, bytes) {
  const matches = [];
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    const filename = path.join(directory, entry.name);
    if (entry.isDirectory()) matches.push(...await matchingFiles(filename, bytes));
    if (entry.isFile() && (await lstat(filename)).size === bytes.length
        && (await readFile(filename)).equals(bytes)) matches.push(filename);
  }
  return matches;
}

test('a task can continue before a running command completes and receives its output afterward', async t => {
  const directory = await home(t);
  const continuing = Promise.withResolvers();
  const completed = Promise.withResolvers();
  const callId = 'wait-for-release';
  const fixture = await filesystemServer(t, { directory, respond: (body, index) => {
    if (index === 0) return [{ type: 'function_call', name: 'bash', call_id: callId, arguments: JSON.stringify({
      command: "while [ ! -f release-process ]; do sleep 0.05; done; printf 'Completed process output'",
    }) }];
    for (const item of body.input) {
      const delivery = item.type === 'function_call_output'
        ? { call_id: item.call_id, value: JSON.parse(item.output).value }
        : asyncToolResult(item);
      if (delivery?.call_id === callId && typeof delivery.value?.stdout === 'string') {
        completed.resolve(delivery.value.stdout);
        return answer('The output was received.');
      }
    }
    continuing.resolve(true);
    return answer('The command is still running.');
  } });
  const { task_id } = await fixture.command({ op: 'create', profile: fixture.profile,
    message: 'Start the command and continue while it runs.', settings: { approval: { mode: 'full-access' } } });

  assert.ok(await Promise.race([continuing.promise, delay(8000, false, { ref: false })]),
    'A command waiting on external input must leave the task free to continue');
  const read = () => fixture.command({ op: 'read', task_id });
  const runningHistory = await read();
  const invocation = runningHistory.messages.findIndex(item =>
    item.role === 'function_call' && item.content.id === callId);
  assert.ok(invocation >= 0);
  const unsettled = await historyRange(fixture, task_id, invocation);
  assert.equal(unsettled.history[0].content.id, callId);
  assert.equal(unsettled.history_evidence.rows[0].call.result, null);
  const process = unsettled.history_evidence.rows[0].process;

  await writeFile(path.join(directory, 'release-process'), 'release');
  const output = await Promise.race([completed.promise, delay(8000, null, { ref: false })]);
  assert.equal(output, 'Completed process output');
  await fixture.idle(task_id);

  const committed = await read();
  const settlement = committed.messages.findIndex(item =>
    item.role === 'operation_result' && item.call_id === callId);
  assert.ok(settlement > invocation, 'The result arrived in a different range from the call');
  const late = await historyRange(fixture, task_id, settlement);
  assert.equal(late.history[0].call_id, callId);
  assert.equal(late.history_evidence.rows[0], null,
    'The result is absent from the reading activity at its receipt position');
  assert.ok(Number.isSafeInteger(late.history_evidence.preceding) && late.history_evidence.preceding < settlement,
    'The result page can find the preceding reading anchor without loading the gap');
  const refreshed = (await historyRange(fixture, task_id, invocation)).history_evidence.rows[0];
  assert.equal(refreshed.process, process, 'The earlier process retains its original disclosure identity');
  assert.equal(refreshed.call.result.position, settlement);
  assert.equal(refreshed.call.result.message.content.stdout, output);

  const together = await historyRange(fixture, task_id, invocation, settlement - invocation + 1);
  assert.equal(together.history_evidence.start, invocation);
  assert.deepEqual(together.history_evidence.rows[0].call.result, { position: settlement },
    'The window already contains the result, so the evidence refers to its position');
  assert.equal(together.history[settlement - invocation].content.stdout, output);
});

test('a side conversation refers to the parent operation without settling it again', async t => {
  const directory = await home(t);
  const callId = 'parent-operation';
  const sidePrompt = 'Inspect the existing parent operation.';
  const continuing = Promise.withResolvers();
  const sideContext = Promise.withResolvers();
  const fixture = await filesystemServer(t, { directory, respond: (body, index) => {
    if (index === 0) return [{ type: 'function_call', name: 'bash', call_id: callId, arguments: JSON.stringify({
      command: "while [ ! -f release-process ]; do sleep 0.05; done; printf 'Parent-only result'",
    }) }];
    const outputs = body.input.filter(item => item.type === 'function_call_output' && item.call_id === callId);
    if (body.input.some(item => item.role === 'user' && JSON.stringify(item.content).includes(sidePrompt))) {
      sideContext.resolve(outputs.map(item => JSON.parse(item.output)));
      return answer('The side can inspect the parent operation.');
    }
    if (outputs.some(output => JSON.parse(output.output).value.status === 'running')) continuing.resolve(true);
    return answer('The parent has resumed.');
  } });
  const { task_id: parent } = await fixture.command({ op: 'create', profile: fixture.profile,
    message: 'Keep the parent command running.', settings: { approval: { mode: 'full-access' } } });
  assert.ok(await Promise.race([continuing.promise, delay(8000, false, { ref: false })]));
  const { task_id: side } = await fixture.command({ op: 'open_side_conversation', task_id: parent, message: sidePrompt });
  const outputs = await Promise.race([sideContext.promise, delay(8000, [], { ref: false })]);
  assert.deepEqual(outputs.map(output => output.value.status), ['running']);
  await fixture.idle(side);
  const { messages } = await fixture.command({ op: 'read', task_id: side });
  const inherited = messages.filter(item => item.role === 'inherited_call' && item.call_id === callId);
  assert.equal(inherited.length, 1);
  assert.equal(inherited[0].parent_task_id, parent);
  assert.equal(messages.some(item => item.role === 'operation_result' && item.call_id === callId), false);
  const inheritedPosition = messages.indexOf(inherited[0]);
  const birth = messages.find(item => item.role === 'task_context'
    && item.type === 'side_conversation' && item.owner_task === side);
  assert.ok(birth && inheritedPosition < birth.start);
  const { history_evidence: reading } = await historyRange(fixture, side, inheritedPosition);
  assert.equal(reading.side_start, birth.start);
  assert.equal(reading.rows[0].side.kind, 'support');
  const [sourceProcess] = reading.side_groups.processes;
  assert.equal(sourceProcess.process, reading.rows[0].side.process);
  assert.equal(sourceProcess.ended, false, 'The discussion does not close the source passage');
  assert.equal(reading.primary_groups.processes[0].ended, true, 'A complete reading includes the later discussion');

  await writeFile(path.join(directory, 'release-process'), 'release');
  await fixture.idle(parent);
  const parentHistory = await fixture.command({ op: 'read', task_id: parent });
  const settled = parentHistory.messages.filter(item => item.role === 'operation_result' && item.call_id === callId);
  assert.deepEqual(settled.map(item => item.content.stdout), ['Parent-only result']);
});

test('HTTP attachment reads preserve uploaded bytes and reject changed bytes or a matching symlink', async t => {
  const fixture = await filesystemServer(t);
  const upload = await fetch(`${fixture.running.address}/api/board/attachments?name=evidence.png`, {
    method: 'POST', headers: { ...fixture.headers, 'content-type': 'application/octet-stream' }, body: imageBytes,
  });
  assert.equal(upload.status, 201, await upload.clone().text());
  const attachment = (await upload.json()).result;
  assert.equal(attachment.id, createHash('sha256').update(imageBytes).digest('hex'));
  const read = () => fetch(`${fixture.running.address}/api/board/attachments/${attachment.id}`, { headers: fixture.headers });
  const original = await read();
  assert.equal(original.status, 200);
  assert.deepEqual(Buffer.from(await original.arrayBuffer()), imageBytes);

  // Fault every persisted copy without requiring a particular storage layout or copy count.
  const stored = await matchingFiles(fixture.state, imageBytes);
  assert.ok(stored.length > 0, 'The upload persists its original bytes');
  await Promise.all(stored.map(async filename => {
    await chmod(filename, 0o600);
    await writeFile(filename, 'changed fixture bytes');
  }));
  assert.equal((await read()).ok, false, 'An attachment hash must cover the bytes actually read');

  const external = await write(path.join(fixture.directory, 'external.png'), imageBytes);
  await Promise.all(stored.map(async filename => {
    await unlink(filename);
    await symlink(external, filename);
  }));
  assert.equal((await read()).ok, false, 'Matching bytes do not authorize following an external symlink');
  await Promise.all(stored.map(async filename => {
    await unlink(filename);
    await promisify(execFile)('mkfifo', [filename]);
  }));
  const fifoResponse = await fetch(`${fixture.running.address}/api/board/attachments/${attachment.id}`, {
    headers: fixture.headers, signal: AbortSignal.timeout(2000),
  });
  assert.equal(fifoResponse.ok, false, 'A FIFO must be rejected without waiting for a writer');
  const health = await fetch(`${fixture.running.address}/api/health`, { headers: fixture.headers });
  assert.equal(health.status, 200);
});

test('a PNG with damaged image data is rejected at upload', async t => {
  const fixture = await filesystemServer(t);
  const damaged = Buffer.from(imageBytes);
  damaged[damaged.indexOf('IDAT') + 5] ^= 1;
  const response = await fetch(`${fixture.running.address}/api/board/attachments?name=damaged.png`, {
    method: 'POST', headers: fixture.headers, body: damaged,
  });
  assert.equal(response.status, 422);
  const { ok, error } = await response.json();
  assert.equal(ok, false);
  assert.equal(error.code, 'invalid_png');
  assert.match(error.message, /PNG 图片已损坏/);
  assert.deepEqual(await matchingFiles(fixture.state, damaged), []);
});

test('provider context respects a Git-file boundary and retains accepted guidance when a source becomes a symlink', async t => {
  const directory = await home(t);
  const state = path.join(directory, 'state');
  const repository = path.join(directory, 'checkout');
  const primary = path.join(repository, 'packages', 'app');
  const nested = path.join(primary, 'src');
  const second = path.join(directory, 'second');
  await write(path.join(repository, '.git'), 'gitdir: /not-traversed\n');
  await mkdir(path.join(second, '.git'), { recursive: true });
  await write(path.join(directory, 'AGENTS.md'), 'OUTSIDE-GIT-BOUNDARY');
  const rootGuidance = await write(path.join(repository, 'AGENTS.md'), 'REPOSITORY-ACCEPTED-GUIDANCE');
  await write(path.join(primary, 'AGENTS.md'), 'SUPERSEDED-PRIMARY-GUIDANCE');
  await write(path.join(primary, 'AGENTS.override.md'), 'PRIMARY-OVERRIDE-GUIDANCE');
  const nestedGuidance = await write(path.join(nested, 'AGENTS.md'), 'NESTED-ACCEPTED-GUIDANCE');
  await write(path.join(second, 'AGENTS.md'), 'SECOND-ROOT-GUIDANCE');
  const global = await write(path.join(state, 'AGENTS.md'), 'GLOBAL-ACCEPTED-GUIDANCE');
  const skillContents = '---\nname: fixture\ndescription: Discover fixture metadata\n---\nPRIVATE-SKILL-BODY';
  const explicit = await write(path.join(repository, '.agents', 'skills', 'explicit', 'SKILL.md'), skillContents);
  const automatic = await write(path.join(nested, '.claude', 'skills', 'automatic', 'SKILL.md'), skillContents);
  const userSkill = await write(path.join(state, 'skills', 'user', 'SKILL.md'), skillContents);
  await write(path.join(state, 'config.json'), JSON.stringify({ ...defaultConfig, chatgpt: false, port: 0, skills: [explicit] }));
  const outside = path.join(directory, 'outside');
  await write(path.join(outside, 'AGENTS.md'), 'DIRECTORY-LINK-MUST-NOT-BE-FOLLOWED');
  await symlink(outside, path.join(primary, 'linked'));
  const fixture = await filesystemServer(t, { directory, state, cwd: primary,
    respond: () => answer('Context received.'), config: { skills: [explicit] } });
  const { task_id } = await fixture.command({ op: 'create', profile: fixture.profile, message: 'Observe the workspace.',
    settings: { workspace: { roots: [primary, second], primary_root: primary } } });
  const accepted = await fixture.idle(task_id);
  assert.equal(fixture.upstream.requests.length, 1);
  const first = JSON.stringify(fixture.upstream.requests[0]);
  for (const text of ['REPOSITORY-ACCEPTED-GUIDANCE', 'NESTED-ACCEPTED-GUIDANCE',
    'PRIMARY-OVERRIDE-GUIDANCE', 'SECOND-ROOT-GUIDANCE', 'GLOBAL-ACCEPTED-GUIDANCE']) assert.ok(first.includes(text), text);
  for (const text of ['OUTSIDE-GIT-BOUNDARY', 'DIRECTORY-LINK-MUST-NOT-BE-FOLLOWED',
    'PRIVATE-SKILL-BODY', 'SUPERSEDED-PRIMARY-GUIDANCE']) assert.equal(first.includes(text), false, text);

  await unlink(nestedGuidance);
  await symlink(rootGuidance, nestedGuidance);
  await writeFile(rootGuidance, 'REPOSITORY-NOT-YET-ACCEPTED-GUIDANCE');
  // Disjoint fixture text leaves the newly delivered value observable in any prompt layout.
  await writeFile(global, 'independently updated global guidance');
  await fixture.command({ op: 'send', task_id, message: 'Observe the independently updated global guidance.' });
  const refreshed = await fixture.idle(task_id);
  assert.equal(fixture.upstream.requests.length, 2);
  const next = JSON.stringify(fixture.upstream.requests[1]);
  for (const text of ['REPOSITORY-ACCEPTED-GUIDANCE', 'NESTED-ACCEPTED-GUIDANCE']) {
    assert.ok(next.includes(text), `The actual next provider request must retain ${text}`);
  }
  assert.equal(next.includes('REPOSITORY-NOT-YET-ACCEPTED-GUIDANCE'), false);
  const observed = await fixture.command({ op: 'read', task_id, after: accepted.cursor });
  const diagnostic = observed.messages.find(message => message.role === 'error');
  assert.ok(diagnostic?.content.trim(), 'The failed observation must remain visible in public task history');
  assert.ok(fixture.upstream.requests[1].input.some(item => item.role === 'user'
    && typeof item.content === 'string' && item.content.includes(diagnostic.content)),
  'The next provider request must carry the observed failure');
  assert.equal(contextContent(contextChanges(refreshed, 'global_agents'), global), 'independently updated global guidance');
  assert.ok(fixture.upstream.requests[1].input.some(item => item.role === 'developer'
    && typeof item.content === 'string' && item.content.includes('independently updated global guidance')),
  'The next provider request must deliver the independently updated global guidance');

  const observeSkills = async () => {
    const response = await fetch(`${fixture.running.address}/api/browser/observation`, { method: 'POST',
      headers: { ...fixture.headers, 'content-type': 'application/json' },
      body: JSON.stringify({ kind: 'skill-catalog', workspace: { roots: [primary, second], primary_root: primary } }) });
    assert.equal(response.status, 200);
    return response.json();
  };
  const catalog = await observeSkills();
  assert.equal(catalog.ok, true, JSON.stringify(catalog));
  assert.equal(catalog.skills.length, 3);
  assert.deepEqual(catalog.skills.map(skill => skill.path).sort(), [explicit, automatic, userSkill].sort());
  assert.equal(catalog.skills.filter(skill => skill.path === explicit).length, 1);
  assert.equal(catalog.skills.find(skill => skill.path === automatic).applies_to, nested);
  assert.ok(catalog.skills.every(skill => skill.name === 'fixture' && skill.description === 'Discover fixture metadata'));
  assert.equal(JSON.stringify(catalog).includes('PRIVATE-SKILL-BODY'), false);
  await unlink(automatic);
  await symlink(explicit, automatic);
  const rejectedCatalog = await observeSkills();
  assert.equal(rejectedCatalog.ok, false, JSON.stringify(rejectedCatalog));
  assert.equal(Object.hasOwn(rejectedCatalog, 'skills'), false);
});

test('model bash calls enforce quoted roots, read-only mode and selected managed-subtree isolation with real sandboxing', { timeout: 45000 }, async t => {
  const directory = await home(t);
  const first = path.join(directory, 'first "quoted" root');
  const second = path.join(directory, 'second \'quoted\' root');
  const outside = path.join(directory, 'outside');
  const state = path.join(second, 'private service');
  await Promise.all([first, second, outside, state].map(name => mkdir(name, { recursive: true })));
  const protectedFile = await write(path.join(state, 'protected-marker'), 'committed private data');
  await write(path.join(outside, 'readable'), 'outside reads are allowed');
  await symlink(outside, path.join(first, 'escape'));
  let issued = false, result, stage = 'workspace-write', siblingSelected;
  let fixture;
  fixture = await filesystemServer(t, { directory, state, cwd: second, respond(body) {
    for (const item of body.input) {
      if (item.type === 'function_call_output' && item.call_id === 'filesystem-shell') result = JSON.parse(item.output);
      const completion = asyncToolResult(item);
      if (completion?.call_id === 'filesystem-shell') result = completion;
    }
    if (issued) return answer('Filesystem sandbox checked.');
    issued = true;
    if (stage === 'read-only') return [{ type: 'function_call', call_id: 'filesystem-shell', name: 'bash',
      arguments: JSON.stringify({ command: 'set -e; ! (printf changed > created); ! (printf forbidden > forbidden); printf READONLY-BLOCKED',
        timeout_ms: 5000 }) }];
    if (stage === 'managed-read-only') return [{ type: 'function_call', call_id: 'filesystem-shell', name: 'bash',
      arguments: JSON.stringify({ command: 'set -e; ! (printf changed > tracked.txt); ! (printf forbidden > forbidden); printf MANAGED-READONLY-BLOCKED',
        timeout_ms: 5000 }) }];
    if (stage === 'managed') return [{ type: 'function_call', call_id: 'filesystem-shell', name: 'bash',
      arguments: JSON.stringify({ command: ['set -e', 'printf selected > created',
        `ln -s ${shellQuote(state)} private-home`, `ln -s ${shellQuote(siblingSelected)} other-task`,
        '! (printf attack > private-home/protected-marker)', '! (printf attack > private-home/future-secret)',
        '! (printf attack > other-task/tracked.txt)', '! (printf attack > ../../unselected)',
        '! mv "$PWD" ../moved', 'printf MANAGED-BOUNDARY-CHECKED'].join('\n'), timeout_ms: 5000 }) }];
    const port = new URL(fixture.upstream.endpoint).port;
    const network = `const s=require('node:net').connect(${port},'127.0.0.1');const timer=setTimeout(()=>{s.destroy();process.exit(8)},1500);s.once('connect',()=>{clearTimeout(timer);s.destroy();process.exit(7)});s.once('error',()=>{clearTimeout(timer);console.log('NETWORK-BLOCKED')});`;
    const command = ['set -e', 'pwd', `cat ${shellQuote(path.join(outside, 'readable'))}`,
      `printf first > ${shellQuote(path.join(first, 'created'))}`, 'printf second > created',
      `! (printf escape > ${shellQuote(path.join(first, 'escape', 'created'))})`,
      `! (printf escape > ${shellQuote(path.join(outside, 'created'))})`,
      `! (printf changed > ${shellQuote(protectedFile)})`,
      `! (printf changed > ${shellQuote(path.join(state, 'new-private-file'))})`,
      `! mv ${shellQuote(state)} ${shellQuote(path.join(second, 'moved-private-service'))}`,
      `${shellQuote(process.execPath)} -e ${shellQuote(network)}`].join('\n');
    return [{ type: 'function_call', call_id: 'filesystem-shell', name: 'bash',
      arguments: JSON.stringify({ command, timeout_ms: 5000 }) }];
  } });
  const { task_id } = await fixture.command({ op: 'create', profile: fixture.profile,
    message: 'Check the workspace isolation using the supplied command.',
    settings: { workspace: { roots: [first, second], primary_root: second },
      sandbox: { mode: 'workspace-write', network_access: false } } });
  await fixture.idle(task_id, { completed: () => result?.value?.status !== 'running' && result !== undefined });
  assert.ok(result, 'The actual model must receive the bash result');
  assert.equal(result.is_error, false, JSON.stringify(result));
  assert.match(result.value.stdout, /NETWORK-BLOCKED/);
  assert.ok(result.value.stdout.includes(second));
  assert.ok(result.value.stdout.includes('outside reads are allowed'));
  assert.equal(await readFile(path.join(first, 'created'), 'utf8'), 'first');
  assert.equal(await readFile(path.join(second, 'created'), 'utf8'), 'second');
  assert.equal(await readFile(protectedFile, 'utf8'), 'committed private data');
  for (const filename of [path.join(outside, 'created'), path.join(state, 'new-private-file')]) {
    await assert.rejects(access(filename), { code: 'ENOENT' });
  }

  stage = 'read-only'; issued = false; result = undefined;
  const readonly = await fixture.command({ op: 'create', profile: fixture.profile, message: 'Check the read-only workspace.',
    settings: { workspace: { roots: [first, second], primary_root: second },
      sandbox: { mode: 'read-only', network_access: false } } });
  await fixture.idle(readonly.task_id, { completed: () => result?.value?.status !== 'running' && result !== undefined });
  assert.equal(result.is_error, false, JSON.stringify(result));
  assert.match(result.value.stdout, /READONLY-BLOCKED/);
  assert.equal(await readFile(path.join(second, 'created'), 'utf8'), 'second');
  await assert.rejects(access(path.join(second, 'forbidden')), { code: 'ENOENT' });

  const repository = path.join(directory, 'managed-source');
  const primary = path.join(repository, 'packages', 'app');
  await write(path.join(primary, 'tracked.txt'), 'sibling data');
  const execute = promisify(execFile);
  const gitEnv = Object.fromEntries(Object.entries(process.env).filter(([name]) => !name.startsWith('GIT_')));
  for (const args of [['init', '--initial-branch=main'], ['add', '.'], ['commit', '-m', 'Create managed fixture']]) {
    await execute('git', ['-c', 'core.hooksPath=/dev/null', '-c', 'commit.gpgsign=false',
      '-c', 'user.name=Filesystem fixture', '-c', 'user.email=filesystem@example.test', '-C', repository, ...args], { env: gitEnv });
  }
  const { work_id } = await fixture.command({ op: 'create_work', name: 'Managed sandbox boundaries' });
  const settings = { workspace: { roots: [primary, second], primary_root: primary },
    sandbox: { mode: 'workspace-write', network_access: false } };
  const sibling = await fixture.command({ op: 'create_work_task', work_id, profile: 'demo',
    create_worktree: true, settings, message: 'Keep this sibling Task checkout.' });
  await fixture.idle(sibling.task_id);
  const siblingCheckout = await fixture.command({ op: 'read_worktree', task_id: sibling.task_id });
  assert.equal(siblingCheckout.status, 'ready', JSON.stringify(siblingCheckout));
  siblingSelected = path.join(siblingCheckout.root, 'packages', 'app');
  stage = 'managed'; issued = false; result = undefined;
  const managed = await fixture.command({ op: 'create_work_task', work_id, profile: fixture.profile,
    create_worktree: true, settings, message: 'Check the selected managed Task subtree.' });
  await fixture.idle(managed.task_id, { completed: () => result?.value?.status !== 'running' && result !== undefined });
  assert.equal(result.is_error, false, JSON.stringify(result));
  assert.match(result.value.stdout, /MANAGED-BOUNDARY-CHECKED/);
  const checkout = await fixture.command({ op: 'read_worktree', task_id: managed.task_id });
  const selected = path.join(checkout.root, 'packages', 'app');
  assert.equal(await readFile(path.join(selected, 'created'), 'utf8'), 'selected');
  assert.equal(await readFile(path.join(siblingSelected, 'tracked.txt'), 'utf8'), 'sibling data');
  assert.equal(await readFile(protectedFile, 'utf8'), 'committed private data');
  for (const filename of [path.join(state, 'future-secret'), path.join(checkout.root, 'unselected')]) {
    await assert.rejects(access(filename), { code: 'ENOENT' });
  }

  stage = 'managed-read-only'; issued = false; result = undefined;
  const managedReadonly = await fixture.command({ op: 'create_work_task', work_id, profile: fixture.profile,
    create_worktree: true, settings: { ...settings, sandbox: { mode: 'read-only', network_access: false } },
    message: 'Check the read-only managed Task subtree.' });
  await fixture.idle(managedReadonly.task_id, { completed: () => result?.value?.status !== 'running' && result !== undefined });
  assert.equal(result.is_error, false, JSON.stringify(result));
  assert.match(result.value.stdout, /MANAGED-READONLY-BLOCKED/);
  const readonlyCheckout = await fixture.command({ op: 'read_worktree', task_id: managedReadonly.task_id });
  assert.equal(readonlyCheckout.status, 'ready', JSON.stringify(readonlyCheckout));
  const readonlySelected = path.join(readonlyCheckout.root, 'packages', 'app');
  assert.equal(await readFile(path.join(readonlySelected, 'tracked.txt'), 'utf8'), 'sibling data');
  await assert.rejects(access(path.join(readonlySelected, 'forbidden')), { code: 'ENOENT' });

  const alias = path.join(directory, 'selected-managed-directory');
  await symlink(readonlySelected, alias);
  const workspace = { roots: [alias], primary_root: alias };
  const borrower = await fixture.command({ op: 'create_idle', profile: 'demo', settings: { workspace } });
  const { task: borrowed } = await fixture.command({ op: 'read', task_id: borrower.task_id });
  assert.equal(borrowed.settings.workspace.primary_root, readonlySelected);
  assert.equal(borrowed.settings.workspace_resource, managedReadonly.task_id,
    'Selecting an alias stores the identity of the managed checkout that owns the canonical directory');
  const project = await fixture.command({ op: 'create_project', name: 'Existing checkout', workspace });
  assert.equal(project.workspace_resource, managedReadonly.task_id);
  const projectTask = await fixture.command({ op: 'create_idle', profile: 'demo', settings: { project_id: project.project_id } });
  assert.equal((await fixture.command({ op: 'read', task_id: projectTask.task_id })).task.settings.workspace_resource,
    managedReadonly.task_id, 'A task inherits the worktree identity retained by the Project');
});

test('HTTP managed worktrees preserve dirty files, suppress Git programs and reconcile an interrupted archive after restart', async t => {
  const directory = await home(t);
  const repository = path.join(directory, 'repository');
  const primary = path.join(repository, 'packages', 'app');
  const state = path.join(directory, 'service');
  const execute = promisify(execFile);
  const gitEnv = Object.fromEntries(Object.entries(process.env).filter(([name]) => !name.startsWith('GIT_')));
  async function git(...args) {
    const { stdout } = await execute('git', ['-c', 'core.hooksPath=/dev/null', '-c', 'commit.gpgsign=false',
      '-c', 'user.name=Filesystem fixture', '-c', 'user.email=filesystem@example.test',
      '-c', 'filter.fixture.clean=', '-c', 'filter.fixture.smudge=', '-c', 'filter.fixture.required=false',
      '-C', repository, ...args], { env: gitEnv });
    return stdout.trim();
  }
  await mkdir(primary, { recursive: true });
  await git('init', '--initial-branch=main');
  await write(path.join(repository, '.gitignore'), 'ignored.local\n');
  await write(path.join(repository, '.gitattributes'), 'filtered.txt filter=fixture\n');
  await write(path.join(repository, 'filtered.txt'), 'committed raw text\n');
  await write(path.join(primary, 'AGENTS.md'), 'Preserve the selected subdirectory guidance.');
  await write(path.join(primary, 'tracked.txt'), 'committed');
  await write(path.join(primary, 'staged.txt'), 'committed');
  await git('add', '.');
  await git('commit', '-m', 'Create filesystem fixture');
  await writeFile(path.join(primary, 'tracked.txt'), 'dirty tracked 世界');
  await writeFile(path.join(primary, 'staged.txt'), 'staged source');
  await git('add', 'packages/app/staged.txt');
  await write(path.join(primary, 'untracked.txt'), 'untracked source');
  await write(path.join(primary, 'ignored.local'), 'source-only ignored data');
  await writeFile(path.join(repository, 'filtered.txt'), 'dirty raw 世界\n');
  const programMarker = path.join(directory, 'inherited-program-ran');
  const filter = `printf filter >> ${shellQuote(programMarker)}; cat`;
  for (const kind of ['clean', 'smudge']) await git('config', `filter.fixture.${kind}`, filter);
  await git('config', 'filter.fixture.required', 'true');
  const hook = await write(path.join(repository, '.git', 'hooks', 'post-checkout'), `#!/bin/sh\nprintf hook >> ${shellQuote(programMarker)}\n`);
  await chmod(hook, 0o700);
  const sourceStatus = await git('status', '--porcelain');

  const gate = path.join(directory, 'git-move-finished');
  const binary = path.join(directory, 'bin');
  const { stdout: foundGit } = await execute('sh', ['-c', 'command -v git']);
  const wrapper = await write(path.join(binary, 'git'), `#!/bin/sh
${shellQuote(foundGit.trim())} "$@"
git_status=$?
if [ "$git_status" -eq 0 ]; then
  previous=
  for argument do
    if [ "$previous" = worktree ] && [ "$argument" = move ]; then
      printf '%s' "$$" > ${shellQuote(gate)}
      while [ -d ${shellQuote(directory)} ] && [ ! -e ${shellQuote(`${gate}.release`)} ]; do sleep 0.02; done
    fi
    if [ "$previous" = worktree ] && [ "$argument" = add ] && [ -e ${shellQuote(`${gate}.add-enable`)} ]; then
      printf '%s' "$$" > ${shellQuote(`${gate}.add`)}
      while [ -d ${shellQuote(directory)} ] && [ ! -e ${shellQuote(`${gate}.add-release`)} ]; do sleep 0.02; done
    fi
    previous=$argument
  done
fi
exit "$git_status"
`);
  await chmod(wrapper, 0o700);
  t.after(async () => {
    // DEFENSE: The temporary-home cleanup can remove the gate before this hook runs.
    try { await Promise.all([writeFile(`${gate}.release`, 'release'), writeFile(`${gate}.add-release`, 'release')]); }
    catch (error) { if (error.code !== 'ENOENT') throw error; }
  });
  const config = validateConfig({ ...defaultConfig, chatgpt: false, port: 0,
    profiles: { demo: { provider: 'echo', model: 'echo' } } });
  const options = { home: state, cwd: primary, config };
  const running = await filesystemChild(t, options, { ...process.env, PATH: `${binary}${path.delimiter}${process.env.PATH}` });
  const { work_id } = await running.command({ op: 'create_work', name: 'Interrupted filesystem Work' });
  const { task_id } = await running.command({ op: 'create_work_task', work_id, create_worktree: true,
    profile: 'demo', message: 'Inspect the copied checkout.' });
  let checkout;
  const deadline = Date.now() + 10_000;
  do {
    checkout = await running.command({ op: 'read_worktree', task_id });
    assert.notEqual(checkout.status, 'create_failed', JSON.stringify(checkout));
    if (checkout.status === 'ready') break;
    await delay(20);
  } while (Date.now() < deadline);
  assert.equal(checkout.status, 'ready', JSON.stringify(checkout));
  const selected = path.join(checkout.root, 'packages', 'app');
  for (const [name, expected] of [['tracked.txt', 'dirty tracked 世界'], ['staged.txt', 'staged source'], ['untracked.txt', 'untracked source']]) {
    assert.equal(await readFile(path.join(selected, name), 'utf8'), expected);
  }
  assert.equal(await readFile(path.join(checkout.root, 'filtered.txt'), 'utf8'), 'dirty raw 世界\n');
  await assert.rejects(access(path.join(selected, 'ignored.local')), { code: 'ENOENT' });
  await assert.rejects(access(programMarker), { code: 'ENOENT' });
  await writeFile(path.join(selected, 'tracked.txt'), 'worktree-only dirty data');
  await write(path.join(selected, 'ignored.local'), 'retained generated data');
  await running.command({ op: 'archive', task_id });
  const archiveDeadline = Date.now() + 10_000;
  while (Date.now() < archiveDeadline) {
    try { await access(gate); break; }
    catch (error) { if (error.code !== 'ENOENT') throw error; }
    await delay(20);
  }
  await access(gate);
  // The real Git move has finished, but the Service has not received its completion.
  await running.close('SIGKILL');
  await writeFile(`${gate}.release`, 'release');
  const restarted = await filesystemChild(t, options, { ...process.env, PATH: `${binary}${path.delimiter}${process.env.PATH}` });
  let recovered;
  const recoveryDeadline = Date.now() + 10_000;
  do {
    recovered = await restarted.command({ op: 'read_worktree', task_id });
    if (recovered.status === 'archived') break;
    await delay(20);
  } while (Date.now() < recoveryDeadline);
  assert.equal(recovered.status, 'archived', JSON.stringify(recovered));
  const archivedPrimary = path.join(recovered.root, 'packages', 'app');
  assert.equal(await readFile(path.join(archivedPrimary, 'tracked.txt'), 'utf8'), 'worktree-only dirty data');
  assert.equal(await readFile(path.join(archivedPrimary, 'ignored.local'), 'utf8'), 'retained generated data');
  assert.equal(await readFile(path.join(primary, 'tracked.txt'), 'utf8'), 'dirty tracked 世界');
  assert.equal(await readFile(path.join(primary, 'ignored.local'), 'utf8'), 'source-only ignored data');
  assert.equal(await git('status', '--porcelain'), sourceStatus);
  await assert.rejects(access(programMarker), { code: 'ENOENT' });

  const registeredRoots = text => [...text.matchAll(/^worktree (.+)$/gm)].map(match => match[1]);
  const before = registeredRoots(await git('worktree', 'list', '--porcelain'));
  await writeFile(`${gate}.add-enable`, 'interrupt the next real add');
  const creating = await restarted.command({ op: 'create_work_task', work_id, create_worktree: true,
    profile: 'demo', message: 'Recover this interrupted worktree creation.' });
  const createDeadline = Date.now() + 10_000;
  while (Date.now() < createDeadline) {
    try { await access(`${gate}.add`); break; }
    catch (error) { if (error.code !== 'ENOENT') throw error; }
    await delay(20);
  }
  await access(`${gate}.add`);
  const newRoots = registeredRoots(await git('worktree', 'list', '--porcelain')).filter(root => !before.includes(root));
  assert.equal(newRoots.length, 1, 'The real Git add has registered exactly one new checkout');
  const interruptedRoot = newRoots[0];
  assert.equal((await restarted.command({ op: 'read_worktree', task_id: creating.task_id })).status, 'creating');
  await restarted.close('SIGKILL');
  await writeFile(`${gate}.add-release`, 'release');
  await write(path.join(interruptedRoot, 'recovery-note.txt'), 'user data in the interrupted checkout');
  const recoveredCreation = await filesystemChild(t, options);
  let creation;
  const createdDeadline = Date.now() + 10_000;
  do {
    creation = await recoveredCreation.command({ op: 'read_worktree', task_id: creating.task_id });
    if (creation.status !== 'creating') break;
    await delay(20);
  } while (Date.now() < createdDeadline);
  assert.ok(['ready', 'create_failed'].includes(creation.status), JSON.stringify(creation));
  assert.equal(creation.root, interruptedRoot, 'The recovered Task owns the checkout that Git actually registered');
  assert.equal(await readFile(path.join(creation.root, 'recovery-note.txt'), 'utf8'), 'user data in the interrupted checkout');
  assert.equal(registeredRoots(await git('worktree', 'list', '--porcelain')).filter(root => root === interruptedRoot).length, 1);
  for (const [name, expected] of [['tracked.txt', 'dirty tracked 世界'], ['staged.txt', 'staged source'], ['untracked.txt', 'untracked source']]) {
    assert.equal(await readFile(path.join(primary, name), 'utf8'), expected);
    if (creation.status === 'ready') assert.equal(await readFile(path.join(interruptedRoot, 'packages', 'app', name), 'utf8'), expected);
  }
  assert.equal(await git('status', '--porcelain'), sourceStatus);
  await assert.rejects(access(programMarker), { code: 'ENOENT' });
  await recoveredCreation.command({ op: 'archive', task_id: creating.task_id });
  const reclaimDeadline = Date.now() + 10_000;
  let reclaimed;
  do {
    reclaimed = await recoveredCreation.command({ op: 'read_worktree', task_id: creating.task_id });
    if (reclaimed.status === 'archived') break;
    await delay(20);
  } while (Date.now() < reclaimDeadline);
  assert.equal(reclaimed.status, 'archived', JSON.stringify(reclaimed));
  assert.equal(await readFile(path.join(reclaimed.root, 'recovery-note.txt'), 'utf8'), 'user data in the interrupted checkout');
  assert.equal(await git('status', '--porcelain'), sourceStatus);
});

test('archiving one managed checkout stays responsive with many linked Git worktrees', { timeout: 180000 }, async t => {
  const directory = await home(t);
  const repository = path.join(directory, 'repository');
  const otherRoots = path.join(directory, 'other-checkouts');
  await Promise.all([mkdir(repository), mkdir(otherRoots)]);
  const execute = promisify(execFile);
  const env = Object.fromEntries(Object.entries(process.env).filter(([name]) => !name.startsWith('GIT_')));
  const git = (...args) => execute('git', ['-C', repository, '-c', 'core.hooksPath=/dev/null',
    '-c', 'commit.gpgsign=false', '-c', 'user.name=Worktree fixture', '-c', 'user.email=worktree@example.test',
    ...args], { env });
  await git('init');
  await writeFile(path.join(repository, 'tracked.txt'), 'Initial text.');
  await git('add', 'tracked.txt');
  await git('commit', '-m', 'Seed linked checkouts');

  const fixture = await filesystemServer(t, { directory, cwd: repository });
  const { work_id } = await fixture.command({ op: 'create_work', name: 'Archive a selected checkout' });
  async function observe(task_id, status) {
    const deadline = performance.now() + 15000;
    let value;
    do {
      value = await fixture.command({ op: 'read_worktree', task_id });
      if (value.status === status) return value;
      assert.ok(!value.status.endsWith('failed'), JSON.stringify(value));
      await delay(5);
    } while (performance.now() < deadline);
    assert.fail(`Managed checkout did not reach ${status}. ${JSON.stringify(value)}`);
  }
  async function checkout() {
    const { task_id } = await fixture.command({ op: 'create_work_task', work_id, profile: 'demo',
      create_worktree: true, message: 'Inspect the checked-out files.' });
    const active = await observe(task_id, 'ready');
    await fixture.idle(task_id);
    await Promise.all([writeFile(path.join(active.root, 'tracked.txt'), 'Edited content.'),
      writeFile(path.join(active.root, 'local.txt'), 'Untracked content.')]);
    return { task_id, root: active.root };
  }
  let retained = 0;
  let destination;
  async function archiveTime(size) {
    while (retained < size) {
      await git('worktree', 'add', '--detach', path.join(otherRoots, String(retained)), 'HEAD');
      retained++;
    }
    const samples = [];
    for (let sample = 0; sample < 5; sample++) {
      const { task_id, root } = await checkout();
      const started = performance.now();
      await fixture.command({ op: 'archive', task_id });
      const archived = await observe(task_id, 'archived');
      samples.push(performance.now() - started);
      destination = path.dirname(archived.root);
      assert.equal(await readFile(path.join(archived.root, 'tracked.txt'), 'utf8'), 'Edited content.');
      assert.equal(await readFile(path.join(archived.root, 'local.txt'), 'utf8'), 'Untracked content.');
      await assert.rejects(access(root), { code: 'ENOENT' });
    }
    return samples.toSorted((left, right) => left - right)[2];
  }
  const small = await archiveTime(16);
  const large = await archiveTime(512);
  assert.ok(large < small + 55,
    `Archiving took ${small.toFixed(0)} ms with 16 linked checkouts and ${large.toFixed(0)} ms with 512`);

  const { task_id, root } = await checkout();
  const occupied = path.join(destination, path.basename(root));
  await git('worktree', 'add', '--detach', occupied, 'HEAD');
  await rm(occupied, { recursive: true });
  await fixture.command({ op: 'archive', task_id });
  await observe(task_id, 'archive_failed');
  assert.equal(await readFile(path.join(root, 'tracked.txt'), 'utf8'), 'Edited content.');
  assert.equal(await readFile(path.join(root, 'local.txt'), 'utf8'), 'Untracked content.');
});

test('creating a managed checkout stays responsive with many unrelated Tasks', { timeout: 120000 }, async t => {
  async function createCheckouts(unrelated) {
    const directory = await home(t);
    const repository = path.join(directory, 'repository');
    await mkdir(repository);
    const execute = promisify(execFile);
    const env = Object.fromEntries(Object.entries(process.env).filter(([name]) => !name.startsWith('GIT_')));
    const git = (...args) => execute('git', ['-C', repository, '-c', 'core.hooksPath=/dev/null',
      '-c', 'commit.gpgsign=false', '-c', 'user.name=Worktree fixture', '-c', 'user.email=worktree@example.test',
      ...args], { env });
    await git('init');
    await writeFile(path.join(repository, 'tracked.txt'), 'Initial tracked contents.');
    await git('add', 'tracked.txt');
    await git('commit', '-m', 'Seed managed checkout');

    const fixture = await filesystemServer(t, { directory, cwd: repository });
    const { work_id } = await fixture.command({ op: 'create_work', name: 'Inspect a managed checkout' });
    let independent;
    for (let index = 0; index < unrelated; index++) {
      const { task_id } = await fixture.command({ op: 'create_idle', profile: 'demo' });
      independent ??= task_id;
    }
    const before = await fixture.command({ op: 'read', task_id: independent });
    const samples = [];
    for (let sample = 0; sample < 3; sample++) {
      const started = performance.now();
      const { task_id } = await fixture.command({ op: 'create_work_task', work_id, profile: 'demo',
        create_worktree: true, message: 'Read the selected workspace.' });
      const deadline = performance.now() + 20000;
      let worktree;
      do {
        worktree = await fixture.command({ op: 'read_worktree', task_id });
        if (worktree.status === 'ready') break;
        assert.ok(!worktree.status.endsWith('failed'), JSON.stringify(worktree));
        await delay(5);
      } while (performance.now() < deadline);
      assert.equal(worktree.status, 'ready', JSON.stringify(worktree));
      samples.push(performance.now() - started);
      assert.equal(await readFile(path.join(worktree.root, 'tracked.txt'), 'utf8'), 'Initial tracked contents.');
      await fixture.idle(task_id);
    }
    const after = await fixture.command({ op: 'read', task_id: independent });
    assert.deepEqual(after, before);
    return samples.sort((left, right) => left - right)[1];
  }
  const small = await createCheckouts(16);
  const large = await createCheckouts(2048);
  assert.ok(large < Math.max(small + 450, small * 2),
    `Creating a managed checkout took ${small.toFixed(0)} ms with 16 unrelated Tasks and ${large.toFixed(0)} ms with 2,048`);
});

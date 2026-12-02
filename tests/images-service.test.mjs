import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { unlink, writeFile } from 'node:fs/promises';
import { imagesFixture, imageBase64, imageBytes, largeImageBytes } from './fixtures/images.mjs';
import { taskIdle } from './support.mjs';

function inputImages(value) {
  if (Array.isArray(value)) return value.flatMap(inputImages);
  if (value === null || typeof value !== 'object') return [];
  if (value.type === 'input_image') return [value];
  return Object.values(value).flatMap(inputImages);
}

function advertisedFunctions(tools, namespace) {
  return tools.flatMap(tool => tool.type === 'namespace'
    ? advertisedFunctions(tool.tools, tool.name) : [{ ...tool, namespace }]);
}

function assertImageBytes(request, count, detail, expectedBase64 = Array(count).fill(imageBase64)) {
  const images = inputImages(request.input);
  assert.equal(images.length, count, 'The actual provider request must contain image blocks, not attachment paths');
  for (const [index, image] of images.entries()) {
    assert.ok(image.image_url === `data:image/png;base64,${expectedBase64[index]}`,
      'The image URL must contain the exact uploaded PNG bytes');
    if (detail !== undefined) assert.equal(image.detail, detail);
  }
}

async function waitForImageRequest(fixture, taskId, count) {
  const deadline = Date.now() + 10_000;
  // DEFENSE: A send after restart can await preparation while the task still reports idle.
  while (fixture.requests.length < count && Date.now() < deadline) await delay(10);
  assert.equal(fixture.requests.length, count, 'The public operation must reach the signed-in model');
  await taskIdle(fixture.running.service, taskId);
}

test('HTTP and board images reach the signed-in model and survive journal recovery', async t => {
  const fixture = await imagesFixture(t);
  const large = largeImageBytes();
  assert.ok(large.length > 3 * 1024 * 1024);
  const encoded = large.toString('base64');
  const uploaded = await fixture.upload('large RGB screenshot.png', large);
  const { task_id } = await fixture.command({ op: 'create', profile: fixture.profile,
    message: '', images: [uploaded] });
  await taskIdle(fixture.running.service, task_id);
  assert.equal(fixture.requests.length, 1);
  assertImageBytes(fixture.requests[0], 1, 'auto', [encoded]);

  const renamed = await fixture.upload('renamed screenshot.png', large);
  assert.equal(renamed.id, uploaded.id);
  assert.equal(renamed.name, 'renamed screenshot.png');
  await fixture.command({ op: 'send', task_id, message: '', images: [renamed] });
  await taskIdle(fixture.running.service, task_id);
  assert.equal(fixture.requests.length, 2);
  assertImageBytes(fixture.requests[1], 2, 'auto', [encoded, encoded]);

  await fixture.restart();
  await fixture.command({ op: 'send', task_id, message: 'Compare the two earlier images.' });
  await waitForImageRequest(fixture, task_id, 3);
  assertImageBytes(fixture.requests[2], 2, 'auto', [encoded, encoded]);

  await fixture.upload('original.png');
  const boardAttachment = await fixture.upload('board evidence.png');
  const created = await fixture.command({ op: 'create_card', title: 'Inspect board evidence',
    description: 'Read the image before deciding.', assignee: `profile/${fixture.profile}`, attachments: [boardAttachment] });
  const { card_id } = created;
  const card = await fixture.command({ op: 'read_card', card_id });
  assert.equal(card.attachments[0].name, 'board evidence.png');
  await fixture.command({ op: 'run_card', card_id, revision: card.revision });
  const { task_id: boardTask } = await fixture.command({ op: 'read_card', card_id });
  assert.equal(typeof boardTask, 'number');
  await waitForImageRequest(fixture, boardTask, 4);
  assertImageBytes(fixture.requests[3], 1, 'auto');

  const unsupportedAttachment = await fixture.upload();
  const reply = await fixture.rawCommand({ op: 'create', profile: 'text',
    message: 'Inspect this image.', images: [unsupportedAttachment] });
  if (reply.ok) {
    const page = await taskIdle(fixture.running.service, reply.result.task_id);
    assert.ok(page.messages.some(message => message.role === 'error'
      && typeof message.content === 'string' && message.content.trim()),
      'A settled rejected image request must expose an error with an explanation');
  } else {
    assert.equal(reply.ok, false);
    assert.ok(typeof reply.error?.message === 'string' && reply.error.message.trim(),
      'A rejected image command must expose an explanation');
  }
  assert.equal(fixture.requests.length, 4, 'A rejected image must never become another account request');
  assert.equal(fixture.textBackend.requests.length, 0, 'The unsupported backend must never receive a text-only fallback');
  assert.deepEqual(fixture.textBackend.failures, []);
  assert.deepEqual(fixture.upstream.failures, []);
});

test('local and MCP images reach subsequent model turns and preserve their snapshots after restart', async t => {
  let filename;
  const mcpDescription = 'Return an image from the MCP fixture.';
  const mcpImageBase64 = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAD0lEQVR4nGNgYPgPRmAKABf2A/1+6zfzAAAAAElFTkSuQmCC';
  // NOTE: Seventeen valid MCP images reproduce the former sixteen-image request rejection.
  const mcpCopies = 17;
  const expectedImages = [imageBase64, ...Array(mcpCopies).fill(mcpImageBase64)];
  const mcpProgram = `
    const { createInterface } = require('node:readline');
    const send = (id, result) => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, result }) + '\\n');
    createInterface({ input: process.stdin }).on('line', line => {
      const request = JSON.parse(line);
      if (request.id === undefined) return;
      if (request.method === 'initialize') send(request.id, { protocolVersion: request.params.protocolVersion,
        capabilities: { tools: {} }, serverInfo: { name: 'image-fixture', version: '1' } });
      if (request.method === 'tools/list') send(request.id, { tools: [{ name: 'picture',
        description: ${JSON.stringify(mcpDescription)}, inputSchema: { type: 'object', properties: {}, additionalProperties: false } }] });
      if (request.method === 'tools/call') send(request.id, { content: [
        { type: 'text', text: 'Image from the external MCP peer.' },
        ...Array.from({ length: ${mcpCopies} }, () =>
          ({ type: 'image', mimeType: 'image/png', data: ${JSON.stringify(mcpImageBase64)} }))] });
    });`;
  const fixture = await imagesFixture(t, { mcp: { images: { command: process.execPath, args: ['-e', mcpProgram] } },
    respond(body, index) {
      const tools = advertisedFunctions(body.tools);
      if (index === 0) {
        const tool = tools.find(tool => tool.name === 'read_image');
        assert.ok(tool, 'The model must be able to discover the image reader');
        return [{ type: 'function_call', call_id: 'inspect-local-image', name: 'read_image',
          namespace: tool.namespace, arguments: JSON.stringify({ path: filename, detail: 'high' }) }];
      }
      if (index === 1) {
        const tool = tools.find(tool => tool.name === 'mcp__images__picture');
        assert.ok(tool, 'The production MCP connection must publish the external image tool');
        return [{ type: 'function_call', call_id: 'inspect-mcp-image', name: tool.name, namespace: tool.namespace, arguments: '{}' }];
      }
      return [{ type: 'message', role: 'assistant', content: [{ type: 'output_text', text: 'Read both images.' }] }];
    }
  });
  filename = path.join(fixture.workspace, 'local screenshot.png');
  await writeFile(filename, imageBytes);
  const { task_id } = await fixture.command({ op: 'create', profile: fixture.profile, message: `Inspect ${filename}` });
  await taskIdle(fixture.running.service, task_id);
  assert.equal(fixture.requests.length, 3);
  const output = fixture.requests[1].input.find(item => item.type === 'function_call_output' && item.call_id === 'inspect-local-image');
  assert.ok(output, 'The accepted image tool call must settle through its public tool result');
  assertImageBytes(fixture.requests[1], 1, 'high');
  const history = (await fixture.command({ op: 'read', task_id })).messages;
  assert.ok(history.some(item => item.role === 'function_output' && item.call_id === 'inspect-mcp-image'),
    'The completed MCP call must remain in committed history when the model context is summarized');
  assertImageBytes(fixture.requests[2], expectedImages.length, undefined, expectedImages);

  await unlink(filename);
  await fixture.restart();
  await fixture.command({ op: 'send', task_id, message: 'Describe the saved image again.' });
  await waitForImageRequest(fixture, task_id, 4);
  assertImageBytes(fixture.requests[3], expectedImages.length, undefined, expectedImages);
  assert.deepEqual(fixture.upstream.failures, []);
});

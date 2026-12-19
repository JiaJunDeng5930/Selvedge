import http from 'node:http';
import { promisify } from 'node:util';
import { gzip } from 'node:zlib';
import { boundary } from './public/model-boundary.mjs';
import { interpretHttpPlan, requireAudioAdmission, httpReplyStatus } from './model-api.ts';
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { readFile, readdir, unlink } from 'node:fs/promises';
import path from 'node:path';
import { Service } from './service.mjs';
import { stringifyJson } from './codec.mjs';
import { readText } from './network.mjs';
import { writeAtomic } from './files.mjs';
import { saveBoardAttachment, readBoardAttachment, AttachmentImageError } from './board-files.mjs';
import { connectionCredentials, connectionAuthorized, connectionCommand } from './chatgpt-plugin.mjs';
import { configurationFilename, readServiceConfiguration, changeServiceConfiguration } from './config.mjs';
import { browserHistoryTasksHeader, browserOutlineHeader, browserRequestHeader, browserSequenceHeader } from './public/program-updates.mjs';

function browserHistories(request) {
  if (request.headers[browserOutlineHeader] !== 'true') return undefined;
  const visible = request.headers[browserHistoryTasksHeader];
  return new Set(typeof visible === 'string' && visible ? visible.split(',') : []);
}

const compressAsset = promisify(gzip);
function browserSequence(request) {
  const value = request.headers[browserSequenceHeader];
  return typeof value === 'string' && /^(0|[1-9]\d*)$/.test(value) ? Number(value) : undefined;
}

async function publicAssets(directory, prefix = '') {
  const assets = new Map();
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    const name = encodeURIComponent(entry.name);
    const file = `${prefix}${name}`;
    if (entry.isDirectory()) {
      for (const [pathname, resource] of await publicAssets(new URL(`${name}/`, directory), `${file}/`)) {
        assets.set(pathname, resource);
      }
    } else if (entry.isFile()) {
      const extension = path.extname(entry.name);
      const contentType = extension === '.html' ? 'text/html; charset=utf-8'
        : ['.mjs', '.js'].includes(extension) ? 'text/javascript; charset=utf-8'
        : extension === '.css' ? 'text/css; charset=utf-8' : null;
      if (contentType) assets.set(`/${file}`, [file, contentType]);
    }
  }
  return assets;
}

// NOTE: Request paths select fixed resources; they never become filesystem paths.
const assets = await publicAssets(new URL('./public/', import.meta.url));
assets.set('/', assets.get('/index.html'));

export async function startServer(options) {
  const connections = connectionCredentials(options.config.chatgpt_plugin);
  const { release } = options;
  const configurationLocation = { home: options.home, filename: options.filename ?? configurationFilename(options.config) };
  const service = await Service.open({ ...options, holdEffects: Boolean(release) });
  const token = release?.token ?? randomBytes(32).toString('hex');
  const clients = new Set();
  const audioClients = new Set();
  const sockets = new Set();
  const compressedAssets = new Map();
  const filename = path.join(options.home, 'server.json');
  let closing;
  let address;
  let ready = !release;
  let update = release?.failure ? { status: 'failed', message: release.failure } : { status: 'idle' };
  const server = http.createServer({ maxHeaderSize: service.limits.header_bytes }, (request, response) => {
    // DEFENSE: Requests can fail UTF-8/JSON admission, authentication or external filesystem/service work; return the declared HTTP failure before headers, otherwise close the partial response.
    route(request, response).catch(error => {
      if (response.headersSent) response.destroy();
      else if (error.status === 503) json(response, 503, { ok: false, error: { code: 'service_updating', message: error.message } });
      else {
        const failure = boundary('http.error', { name: error.name, message: error.message });
        json(response, failure.status, failure.value);
      }
    });
  });
  server.on('connection', socket => {
    sockets.add(socket);
    socket.once('close', () => sockets.delete(socket));
  });
  server.requestTimeout = service.limits.request_timeout_ms;
  server.headersTimeout = service.limits.request_timeout_ms;
  server.keepAliveTimeout = service.limits.request_timeout_ms;

  function json(response, status, value, gzip = false) {
    const text = stringifyJson(value);
    const body = gzip ? Bun.gzipSync(text, { level: 1 }) : text;
    response.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store',
      ...(gzip ? { 'content-encoding': 'gzip' } : {}) });
    response.end(body);
  }
  function acceptsGzip(request) {
    return request.headers['accept-encoding']?.split(',').some(value => {
      const [coding, quality] = value.toLowerCase().split(';').map(part => part.trim());
      return coding === 'gzip' && (quality === undefined || Number(quality.split('=')[1]) > 0);
    }) ?? false;
  }

  function browserJson(request, response, status, value) {
    response.setHeader('vary', 'Accept-Encoding');
    json(response, status, value, acceptsGzip(request));
  }

  function authorized(request) {
    // DEFENSE: A request can contain an invalid explicit Authorization plus a valid browser cookie; the explicit credential must stand on its own.
    const authorization = request.headers.authorization;
    const credential = authorization !== undefined ? authorization : sessionCookie(request.headers.cookie);
    // DEFENSE: An unauthenticated request may omit both Authorization and the session cookie.
    if (typeof credential !== 'string') return false;
    const supplied = Buffer.from(credential);
    const expected = Buffer.from(authorization !== undefined ? `Bearer ${token}` : token);
    // DEFENSE: Attackers can supply arbitrary credential lengths; timingSafeEqual requires equal-size buffers.
    return supplied.length === expected.length && timingSafeEqual(supplied, expected);
  }

  function sessionCookie(header) {
    // DEFENSE: Non-browser requests can have no Cookie header.
    if (typeof header !== 'string') return null;
    let session = null;
    for (const part of header.split(';')) {
      const cookie = part.trim();
      const separator = cookie.indexOf('=');
      const name = separator < 0 ? cookie : cookie.slice(0, separator);
      if (name.trim() !== 'selvedge-session') continue;
      // DEFENSE: Forged Cookie headers can repeat, omit '=' from, or add whitespace to the session field; reject ambiguous credentials.
      if (name !== 'selvedge-session' || separator < 0 || session !== null) return null;
      session = cookie.slice(separator + 1);
    }
    return session;
  }

  function writeSseFrame(response, frame) {
    // DEFENSE: A client can disconnect while a committed notice or heartbeat is being delivered.
    if (response.destroyed || response.writableEnded) return;
    // DEFENSE: A slow SSE client can accumulate queued frames; disconnect it when retained bytes exceed the published budget.
    if (response.writableLength + Buffer.byteLength(frame) > service.limits.frame_bytes) {
      response.destroy();
      return;
    }
    // A false result means this frame was accepted with backpressure. Keep the
    // connection; the byte limit above bounds a client that cannot keep up.
    response.write(frame);
  }

  function eventFrame(event) {
    const id = event.type === 'commit' ? `id: ${event.sequence}\n` : '';
    return Buffer.from(`${id}data: ${stringifyJson(event)}\n\n`);
  }

  function sendEvent(response, event) {
    writeSseFrame(response, eventFrame(event));
  }

  function broadcastNotice(event) {
    if (clients.size === 0) return;
    const frame = eventFrame(event);
    for (const client of clients) writeSseFrame(client, frame);
  }

  function sendUpdate(response) {
    sendEvent(response, { type: 'selvedge-update', ...update });
  }

  function updateStatus(status) {
    update = status;
    broadcastNotice({ type: 'selvedge-update', ...update });
  }

  function requestSignal(request, response) {
    const controller = new AbortController();
    const abort = () => controller.abort(new Error('Client disconnected'));
    request.once('aborted', abort);
    const closed = () => { if (!response.writableEnded) abort(); };
    response.once('close', closed);
    return { signal: controller.signal, close() {
      request.off('aborted', abort);
      response.off('close', closed);
    } };
  }

  async function readAudio(request) {
    const started = Date.now();
    const mime = request.headers['content-type'] ?? '';
    const admit = body_bytes => {
      return requireAudioAdmission(boundary('http.audio', { kind: 'transcribe', mime,
        body_bytes, elapsed_ms: Date.now() - started }), 'range');
    };
    const plan = admit(Number(request.headers['content-length'] ?? 0));
    const chunks = [];
    let size = 0;
    // DEFENSE: A client can hold an upload open without sending bytes; stop retaining the request when its declared duration expires.
    const timer = setTimeout(() => request.destroy(new Error('Audio upload timed out')), plan.timeout_ms);
    timer.unref();
    try {
      for await (const chunk of request) {
        size += chunk.byteLength;
        admit(size);
        chunks.push(chunk);
      }
      return { audio: Buffer.concat(chunks, size), mime, elapsed_ms: Date.now() - started };
    } finally { clearTimeout(timer); }
  }

  async function route(request, response) {
    // DEFENSE: An HTTP request can arrive after binding but before managed startup publishes the ready instance.
    if (!ready) return json(response, 503, { ok: false, error: { code: 'service_starting', message: 'Selvedge is starting' } });
    if (release && request.method === 'POST' && request.url === '/_selvedge/update/drain') {
      // DEFENSE: Browser cookies and cross-origin requests must never authorize a process handoff.
      if (!request.headers.authorization || request.headers.origin || request.headers.host !== new URL(address).host || !authorized(request)) {
        return json(response, 403, { ok: false, error: { code: 'forbidden', message: 'Local update authorization required' } });
      }
      // DEFENSE: A concurrent authenticated request can arrive while the first handoff is waiting for tool completion.
      if (['draining', 'switching'].includes(update.status)) return json(response, 409, { ok: false, error: { code: 'updating', message: 'An update is already draining this service' } });
      response.setHeader('connection', 'close');
      const waiting = new AbortController();
      const disconnect = () => waiting.abort(new Error('The update command disconnected'));
      response.once('close', disconnect);
      try {
        await service.drain(operations => updateStatus({ status: 'draining', operations }), waiting.signal);
      } catch (error) {
        // DEFENSE: The updater may disconnect or a settling tool can expose a fatal commit failure.
        updateStatus({ status: 'failed', message: error.message });
        if (!waiting.signal.aborted) throw error;
        return;
      } finally { response.off('close', disconnect); }
      updateStatus({ status: 'switching' });
      await close(response);
      return;
    }
    // Secrets stay opaque. Each observation is made only when the native plan
    // requests it, preserving rejection before later parsing or secret access.
    const headers = {};
    for (const name of ['host', 'origin', 'content-length']) headers[name] = request.headers[name];
    const source = {
      method: request.method, url: request.url, headers,
      closing: Boolean(closing), address_present: Boolean(address), address: address ?? null,
    };
    const decide = operation => boundary(operation, source);
    let plan = decide('http.closing');
    let url;
    let connectionId;
    for (;;) {
      const next = await interpretHttpPlan(plan, service.limits.frame_bytes, {
        respond: (status, value) => json(response, status, value),
        observe_host: () => {
          source.expected_host = address ? new URL(address).host : null;
          return decide('http.preflight');
        },
        parse_url: () => {
          url = new URL(request.url, address);
          Object.assign(source, { pathname: url.pathname, search: url.search,
            query: [...url.searchParams.entries()], asset: assets.has(url.pathname) });
          return decide('http.route');
        },
        observe_connection_authorization: () => {
          connectionId = url.pathname.slice('/api/chatgpt/'.length);
          source.authorized = connectionAuthorized(connections, connectionId, request.headers.authorization);
          return decide('http.authorization');
        },
        observe_local_authorization: () => {
          source.authorized = authorized(request);
          return decide('http.authorization');
        },
        observe_content_type: target => {
          source.target = target;
          source.content_type = request.headers['content-type']?.toLowerCase() ?? null;
          return decide('http.content_type');
        },
        readBody: async (target, maximum) => {
          const text = await readText(request, maximum);
          Object.assign(source, { text, target });
          return decide('http.body');
        },
        asset: async () => {
          const [file, contentType] = assets.get(url.pathname);
          const bytes = await readFile(new URL(`./public/${file}`, import.meta.url));
          const voiceHelp = file === 'voice-help.html';
          const document = file === 'index.html' || voiceHelp;
          let data = bytes;
          if (voiceHelp) {
            const listener = server.address();
            const destination = listener.address === '0.0.0.0' ? '127.0.0.1'
              : listener.address === '::' ? '[::1]' : new URL(address).hostname;
            const conversation = url.searchParams.get('conversation');
            const fragment = /^(0|[1-9][0-9]*)$/u.test(conversation ?? '') ? `#conversation=${conversation}` : '';
            const recoverDraft = url.searchParams.get('draft') === '1' ? '?restore-draft=1' : '';
            data = bytes.toString('utf8').replaceAll('LOCAL_FORWARD_PORT', String(listener.port))
              .replace('SSH_FORWARD_DESTINATION', destination).replace('VOICE_ENTRY_FRAGMENT', recoverDraft + fragment);
          } else if (document && release) {
            data = bytes.toString('utf8').replace('<head>', `<head>\n<meta name="selvedge-release" content="${release.id}">`);
          }
          const headers = { 'content-type': contentType, 'cache-control': document ? 'no-store' : 'no-cache',
            ...(url.pathname === '/' ? { 'set-cookie': `selvedge-session=${token}; Path=/api; HttpOnly; SameSite=Strict` } : {}),
            // Browser annotations use inline styles. Admitted MCP icons are embedded raster images.
            'content-security-policy': "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self'; img-src 'self' blob: data:; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'",
            'x-content-type-options': 'nosniff', 'referrer-policy': 'no-referrer' };
          if (document) {
            response.writeHead(200, headers);
            response.end(data);
            return;
          }
          // Both encodings represent the same public file. Read its current bytes
          // so a running checkout can serve an edit on the next revalidation.
          const digest = createHash('sha256').update(bytes).digest('base64');
          const tag = `"${digest}"`;
          headers.etag = `W/${tag}`;
          headers.vary = 'Accept-Encoding';
          const validators = request.headers['if-none-match']?.split(',').map(value => value.trim());
          if (validators?.some(value => value === '*' || value === tag || value === headers.etag)) {
            response.writeHead(304, headers);
            response.end();
            return;
          }
          let body = bytes;
          if (acceptsGzip(request)) {
            let cached = compressedAssets.get(file);
            if (cached?.digest !== digest) {
              cached = { digest, body: compressAsset(bytes, { level: 4 }) };
              compressedAssets.set(file, cached);
            }
            headers['content-encoding'] = 'gzip';
            try { body = await cached.body; }
            catch (error) {
              // DEFENSE: A failed compression job must not poison later requests for this file.
              if (compressedAssets.get(file) === cached) compressedAssets.delete(file);
              throw error;
            }
          }
          response.writeHead(200, headers);
          response.end(body);
          return;
        },
        audio_capabilities: async () => {
          const operation = requestSignal(request, response);
          try { json(response, 200, await service.audioCapabilities({ signal: operation.signal })); }
          finally { operation.close(); }
          return;
        },
        audio_transcribe: async () => {
          const operation = requestSignal(request, response);
          try {
            const upload = await readAudio(request);
            json(response, 200, await service.audioTranscribe({ ...upload,
              connection: url.searchParams.get('connection'), language: url.searchParams.get('language'), signal: operation.signal }));
          } finally { operation.close(); }
          return;
        },
        audio_events: async () => {
          const id = url.pathname.split('/')[4];
          // Validate and register before sending headers: the callback's first ready observation is sent below.
          const pending = [];
          let opened = false;
          const unsubscribe = service.audioSubscribe(id, url.searchParams.get('browser_id'), event => {
            if (!opened) { pending.push(event); return; }
            sendEvent(response, event);
            if (event.type === 'stopped') response.end();
          });
          response.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-store', connection: 'keep-alive' });
          response.flushHeaders();
          audioClients.add(response);
          opened = true;
          for (const event of pending) sendEvent(response, event);
          response.once('close', () => {
            audioClients.delete(response);
            unsubscribe();
            service.audioDisconnect(id, url.searchParams.get('browser_id')).catch(error => service.notify({ type: 'diagnostic', message: error.message }));
          });
          return;
        },
        audio_stop: async () => {
          json(response, 200, await service.audioStop(url.pathname.split('/')[4], url.searchParams.get('browser_id')));
          return;
        },
        attachment_upload: async () => {
          try {
            const attachment = await saveBoardAttachment(service.home, url.searchParams.get('name'), request);
            json(response, 201, { ok: true, result: attachment });
          } catch (error) {
            // DEFENSE: An apparently supported PNG may be corrupt or exceed the pixel budget.
            if (!(error instanceof AttachmentImageError)) throw error;
            json(response, 422, { ok: false, error: { code: error.code, message: error.message } });
          }
          return;
        },
        attachment_download: async () => {
          const { attachment, data } = await readBoardAttachment(service.home, url.pathname.slice('/api/board/attachments/'.length));
          response.writeHead(200, {
            'content-type': attachment.mime, 'content-length': data.length, 'cache-control': 'no-store',
            'x-content-type-options': 'nosniff', 'content-security-policy': "default-src 'none'; sandbox",
            'content-disposition': `${attachment.mime.startsWith('image/') ? 'inline' : 'attachment'}; filename*=UTF-8''${encodeURIComponent(attachment.name)}`,
          });
          response.end(data);
          return;
        },
        browser_state: async () => {
          if (release) response.setHeader('x-selvedge-release', release.id);
          const requested = url.searchParams.get('history');
          if (requested !== null) {
            const history = await service.browserTaskHistory({ task: requested,
              after: url.searchParams.get('after') ?? '0', limit: url.searchParams.get('limit'),
              window_start: url.searchParams.get('window_start'), window_limit: url.searchParams.get('window_limit'),
              tools: url.searchParams.get('tools'), outputs: url.searchParams.getAll('output'),
            });
            if (history.status === 'invalid') {
              // DEFENSE: A caller can request an invalid task identity or range.
              browserJson(request, response, 400, { error: 'Invalid conversation history request' });
              return;
            }
            const missing = history.status === 'missing';
            browserJson(request, response, missing ? 404 : 200, missing ? { error: 'Conversation unavailable' } : history.value);
            return;
          }
          const outline = request.headers[browserOutlineHeader] === 'true';
          const snapshot = await service.browserSnapshot(browserSequence(request), outline, browserHistories(request));
          browserJson(request, response, 200, snapshot);
          return;
        },
        describe: async () => {
          json(response, 200, { ok: true, result: service.description });
          return;
        },
        remote_status: async () => {
          json(response, 200, { ok: true, result: await service.remote.status() });
          return;
        },
        remote_pending: async () => {
          json(response, 200, { ok: true, result: await service.remote.pending() });
          return;
        },
        events: async () => {
          const supplied = request.headers['last-event-id'] ?? url.searchParams.get('after');
          const after = supplied === null || supplied === undefined ? service.journal.sequence : Number(supplied);
          service.journal.assertEventCursor(after);
          response.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-store', connection: 'keep-alive' });
          response.flushHeaders();
          clients.add(response);
          response.once('close', () => clients.delete(response));
          if (release) sendUpdate(response);
          // Capture active streams before this synchronous subscription yields to notices.
          sendEvent(response, { type: 'stream-state', namespace: service.journal.namespace, streams: service.browserStreams(),
            tool_activity: service.browserToolActivity() });
          // Reconnection needs the current durable revision, not historical invalidations.
          sendEvent(response, { type: 'commit', namespace: service.journal.namespace, sequence: service.journal.sequence });
          return;
        },
        event_page: async () => {
          json(response, 200, { ok: true, result: service.journal.events(Number(url.searchParams.get('after') ?? 0), Number(url.searchParams.get('limit') ?? 100)) });
          return;
        },
        health: async () => {
          json(response, 200, { ok: true, result: { sequence: service.journal.sequence } });
          return;
        },
        service_configuration_read: async () => {
          json(response, 200, { ok: true, result: await readServiceConfiguration(configurationLocation) });
        },
        service_configuration_change: async body => {
          json(response, 200, { ok: true, result: await changeServiceConfiguration(configurationLocation, body) });
        },
        account_refresh: async () => {
          json(response, 200, { ok: true, result: await service.refreshAccounts() });
          return;
        },
        audio_reading: async body => {
          await service.audioReading(url.pathname.split('/')[4], url.searchParams.get('browser_id'), body);
          json(response, 200, {});
        },
        audio_create: async (body) => {
          const operation = requestSignal(request, response);
          try { json(response, 200, await service.audioCreate(body, { signal: operation.signal })); }
          finally { operation.close(); }
          return;
        },
        audio_login: async body => {
          const operation = requestSignal(request, response);
          try { json(response, 200, await service.audioLogin({ ...body, signal: operation.signal })); }
          finally { operation.close(); }
          return;
        },
        remote_pair: async () => {
          json(response, 200, { ok: true, result: await service.remote.pair() });
          return;
        },
        remote_enable: async () => {
          json(response, 200, { ok: true, result: await service.remote.enable() });
          return;
        },
        remote_disable: async () => {
          json(response, 200, { ok: true, result: await service.remote.disable() });
          return;
        },
        remote_approve: async (requestId, permissions) => {
          json(response, 200, { ok: true, result: await service.remote.approve(requestId, permissions) });
          return;
        },
        remote_revoke: async (controllerId) => {
          json(response, 200, { ok: true, result: await service.remote.revoke(controllerId) });
          return;
        },
        browser_command: async (command) => {
          const requestId = request.headers[browserRequestHeader];
          // DEFENSE: Only an admitted browser marker can correlate this response.
          const browserRequest = typeof requestId === 'string' && /^[0-9a-f]{32}$/.test(requestId) ? requestId : undefined;
          const launching = command.op === 'start_workflow' || command.op === 'start_ticket_workflow';
          const submitted = launching ? { ...command, browser_launch_id: browserRequest } : command;
          if (launching && browserRequest !== undefined) {
            // The authenticated HTTP envelope arrived. Only the later
            // committed instance can confirm the workflow actually started.
            const notice = { type: 'workflow_request_received', launch_id: browserRequest,
              namespace: service.journal.namespace };
            broadcastNotice(notice);
          }
          const result = await service.browserCommand(submitted, browserRequest, browserSequence(request), browserHistories(request));
          browserJson(request, response, httpReplyStatus(boundary('http.reply_status', { reply: result.reply })), result);
          return;
        },
        browser_observation: async (body) => {
          json(response, 200, await service.browserObservation(body));
          return;
        },
        command: async (body) => {
          // Public commands are resolved by the service's native command boundary.
          const result = await service.command(body);
          json(response, httpReplyStatus(boundary('http.reply_status', { reply: result.reply })), { sequence: result.sequence, ...result.reply });
          return;
        },
        assess: async (body) => {
          const operation = requestSignal(request, response);
          try {
            const result = await service.assess(body, { signal: operation.signal });
            if (!operation.signal.aborted) json(response, 200, result);
          } catch (error) {
            // DEFENSE: Superseded observations are cancelled by the browser while in the service queue.
            if (error !== operation.signal.reason) throw error;
          } finally { operation.close(); }
          return;
        },
        connection_command: async (body) => {
          const result = await service.command(connectionCommand(Number(connectionId), body));
          json(response, httpReplyStatus(boundary('http.reply_status', { reply: result.reply })), { sequence: result.sequence, ...result.reply });
          return;
        },
      });
      if (next === null) return;
      plan = next;
    }
  }

  service.on('notice', event => {
    broadcastNotice(event);
    // DEFENSE: A fatal journal/Worker failure requires server shutdown; report filesystem/listener cleanup errors rather than dropping them.
    if (event.type === 'fatal') setImmediate(() => close().catch(error => {
      service.notify({ type: 'diagnostic', message: `Server shutdown failed: ${error.message}` });
    }));
  });
  const heartbeat = setInterval(() => {
    for (const client of [...clients, ...audioClients]) writeSseFrame(client, ': keepalive\n\n');
  }, 15_000);
  heartbeat.unref();

  async function close(handoffResponse) {
    closing ??= (async () => {
      clearInterval(heartbeat);
      for (const client of [...clients, ...audioClients]) client.end();
      // DEFENSE: Startup can fail before listen succeeds; ERR_SERVER_NOT_RUNNING then means there is no listener to close.
      const stopped = new Promise((resolve, reject) => server.close(error => error && error.code !== 'ERR_SERVER_NOT_RUNNING' ? reject(error) : resolve()));
      // DEFENSE: Bun's close() detaches its native server before closeAllConnections
      // can reach active keep-alive sockets, which could still target this stopping
      // service after a listener restarts on the same port.
      for (const socket of sockets) if (socket !== handoffResponse?.socket) socket.destroy();
      await service.close();
      try {
        const saved = JSON.parse(await readFile(filename, 'utf8'));
        // DEFENSE: Another server can start after service.close releases the journal lock; do not unlink its new discovery record.
        if (saved.token === token && (saved.release?.id ?? null) === (release?.id ?? null)) await unlink(filename);
      // DEFENSE: Failed startup may not have written server.json, or external cleanup may already have removed it.
      } catch (error) { if (error.code !== 'ENOENT') throw error; }
      // The handoff is acknowledged only after the journal ownership lock is released.
      if (handoffResponse) json(handoffResponse, 200, { ok: true });
      await stopped;
    })();
    return closing;
  }

  try {
    await new Promise((resolve, reject) => {
      server.once('error', reject);
      server.listen(options.listenPort ?? options.config.port, options.listenHost ?? options.config.host,
        () => { server.off('error', reject); resolve(); });
    });
    const endpoint = server.address();
    address = `http://${endpoint.family === 'IPv6' ? `[${endpoint.address}]` : endpoint.address}:${endpoint.port}`;
    const instance = { format: 'selvedge-local-server-1', address, token,
      ...(release ? { pid: process.pid, release: { id: release.id } } : {}) };
    await writeAtomic(filename, instance);
    if (release) await release.publish(instance);
    service.activate();
    ready = true;
    return { service, server, address, token, close, url: `${address}/` };
  // DEFENSE: Listen/write failures after Service.open must stop the acquired service and listener.
  } catch (error) { await close(); throw error; }
}

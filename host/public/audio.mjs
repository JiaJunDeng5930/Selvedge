import { stringifyJson } from './json-tokens.mjs';
// Physical audio resources are keyed by the extracted operation ticket. No task or
// draft policy, account credentials, or final-history writes live in this adapter.
const voiceEvents = new Map([
  ['input_transcript.added', 'speech_started'],
  ['output_transcript.added', 'audio_started'],
  ['input_audio_buffer.speech_started', 'speech_started'],
  ['input_audio_buffer.speech_stopped', 'speech_stopped'],
  ['output_audio_buffer.started', 'audio_started'],
  ['output_audio_buffer.stopped', 'audio_stopped'],
  ['output_audio_buffer.cleared', 'audio_stopped'],
  ['response.done', 'response_done'],
]);

export class AudioRuntime {
  constructor({ emit, request, createTask, field, browserId, limits, mediaDevices = globalThis.navigator?.mediaDevices,
    MediaRecorder = globalThis.MediaRecorder, RTCPeerConnection = globalThis.RTCPeerConnection,
    Audio = globalThis.Audio, EventSource = globalThis.EventSource, fetch = globalThis.fetch.bind(globalThis) }) {
    Object.assign(this, { emit, request, createTask, field, browserId, limits, mediaDevices, MediaRecorder,
      RTCPeerConnection, Audio, EventSource, fetch });
    this.resources = new Map();
    this.capabilityRequest = 0;
    this.disposed = false;
  }
  url(path) {
    return `${path}${path.includes('?') ? '&' : '?'}browser_id=${encodeURIComponent(this.browserId)}`;
  }
  current(entry) { return !this.disposed && this.resources.get(entry.ticket) === entry && !entry.controller.signal.aborted; }
  observe(type, values = {}) { if (!this.disposed) this.emit(type, values); }
  async capabilities() {
    const observation = ++this.capabilityRequest;
    this.observe('MicrophoneAvailable', { available: typeof this.mediaDevices?.getUserMedia === 'function' });
    try {
      const body = await this.request('/api/audio/capabilities');
      if (observation === this.capabilityRequest) this.observe('Capabilities', { connections: body.connections });
    } catch (error) {
      // DEFENSE: The authenticated capabilities request may fail after account removal or a network disconnect.
      if (observation === this.capabilityRequest) this.observe('CapabilitiesFailed', { reason: error.message });
    }
  }
  accountChanged(error) {
    // DEFENSE: A rejected OAuth callback reports its error here; a capabilities refresh would clear that failure notice.
    if (error) this.observe('CapabilitiesFailed', { reason: error });
    else this.observe('Refresh');
  }
  entry(ticket) {
    const entry = { ticket, controller: new AbortController(), chunks: [], bytes: 0, inputMuted: false, outputMuted: false };
    this.resources.set(ticket, entry);
    return entry;
  }
  fail(entry, error) {
    if (!this.current(entry) || entry.finishing) return;
    this.observe('Failed', { ticket: entry.ticket, reason: error.message ?? String(error) });
    this.release(entry.ticket);
  }
  microphone() {
    // DEFENSE: Browsers omit mediaDevices when a remote Selvedge page is served over an insecure HTTP origin.
    if (!this.mediaDevices?.getUserMedia) throw new Error('当前地址无法使用麦克风。请使用部署方提供的 HTTPS 地址，或通过 SSH 转发在本机打开。');
    return this.mediaDevices.getUserMedia({ audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true } }).catch(error => {
      // DEFENSE: The browser can reject an explicit microphone request before returning a stream.
      if (error.name === 'NotAllowedError') throw new Error('麦克风权限未开启。请在浏览器的网站设置中允许使用麦克风后重试。');
      if (error.name === 'NotFoundError') throw new Error('没有找到麦克风。请连接麦克风后重试。');
      if (error.name === 'NotReadableError') throw new Error('无法读取麦克风。请检查系统权限和麦克风是否可用。');
      throw error;
    });
  }
  async record(effect) {
    const entry = this.entry(effect.ticket);
    try {
      const field = this.field(effect.owner);
      // DEFENSE: Navigation can remove the originating composer before the recording effect begins.
      if (!field) throw new Error('The recording editor is no longer open');
      const start = BigInt(new TextEncoder().encode(field.value.slice(0, field.selectionStart ?? field.value.length)).length);
      const end = BigInt(new TextEncoder().encode(field.value.slice(0, field.selectionEnd ?? field.value.length)).length);
      entry.stream = await this.microphone();
      if (!this.current(entry)) { this.stopTracks(entry); return; }
      entry.recorder = new this.MediaRecorder(entry.stream);
      entry.stopped = new Promise((resolve, reject) => {
        entry.recorder.ondataavailable = event => {
          if (!this.current(entry) || !event.data.size) return;
          entry.bytes += event.data.size;
          // DEFENSE: Long recordings can exceed the host's accepted upload size while buffered in the browser.
          if (entry.bytes > this.limits.asr_max_bytes) { this.fail(entry, new Error(`Recording exceeds ${this.limits.asr_max_bytes} bytes`)); return; }
          entry.chunks.push(event.data);
        };
        entry.recorder.onstop = () => resolve();
        entry.recorder.onerror = event => reject(event.error ?? new Error('Microphone recording failed'));
      });
      // The stop promise can reject before the user chooses Finish.
      entry.stopped.catch(error => this.fail(entry, error));
      entry.recorder.start(1000);
      this.observe('Captured', { ticket: entry.ticket, start, end });
    } catch (error) {
      // DEFENSE: Microphone permission, a missing device, or unsupported recording can reject an explicit recording request.
      this.fail(entry, error);
    }
  }
  async transcribe(effect) {
    const entry = this.resources.get(effect.ticket);
    if (!entry || !this.current(entry)) return;
    try {
      if (entry.recorder.state !== 'inactive') entry.recorder.stop();
      await entry.stopped;
      this.stopTracks(entry);
      if (!this.current(entry)) return;
      const mime = entry.recorder.mimeType || entry.chunks[0]?.type;
      // DEFENSE: An empty recording or a recorder without an actual media type cannot be sent as a valid audio file.
      if (!entry.bytes || !mime) throw new Error('The recording contains no audio');
      const audio = new Blob(entry.chunks, { type: mime });
      entry.chunks = [];
      const body = await this.request(`/api/audio/transcribe?connection=${encodeURIComponent(effect.connection)}`, {
        method: 'POST', headers: { 'content-type': mime }, body: audio,
        signal: AbortSignal.any([entry.controller.signal, AbortSignal.timeout(this.limits.request_timeout_ms)]),
      });
      if (!this.current(entry)) return;
      this.resources.delete(entry.ticket);
      this.observe('Transcribed', { ticket: entry.ticket, text: body.text });
    } catch (error) {
      // DEFENSE: Uploads can be rejected, lose the network connection, or be cancelled by a later model decision.
      if (error.name !== 'AbortError') this.fail(entry, error);
    }
  }
  async create(effect) {
    const entry = this.entry(effect.ticket);
    try {
      entry.stream = await this.microphone();
      if (!this.current(entry)) { this.stopTracks(entry); return; }
      for (const track of entry.stream.getAudioTracks()) track.enabled = false;
      const task = await this.createTask(effect.command, entry.controller.signal);
      if (!this.current(entry)) return;
      this.observe('TaskCreated', { ticket: effect.ticket, task: BigInt(task) });
    } catch (error) {
      // DEFENSE: Task creation uses the ordinary command boundary and can reject the selected model or workspace.
      if (error.name !== 'AbortError') this.fail(entry, error);
    }
  }
  async connect(effect) {
    const entry = this.resources.get(effect.ticket) ?? this.entry(effect.ticket);
    entry.task = effect.task;
    entry.timer = setTimeout(() => this.fail(entry, new Error('语音连接超时，请重新开始语音通话。')),
      this.limits.connect_timeout_ms);
    try {
      entry.stream ??= await this.microphone();
      if (!this.current(entry)) { this.stopTracks(entry); return; }
      for (const track of entry.stream.getAudioTracks()) track.enabled = false;
      entry.peer = new this.RTCPeerConnection();
      entry.output = new this.Audio();
      entry.output.autoplay = true;
      entry.output.playsInline = true;
      entry.peer.ontrack = event => {
        if (!this.current(entry) || entry.finishing) return;
        entry.output.srcObject = event.streams[0] ?? new MediaStream([event.track]);
        entry.output.play().catch(error => this.fail(entry, error));
      };
      entry.peer.onconnectionstatechange = () => {
        if (!this.current(entry)) return;
        if (entry.peer.connectionState === 'failed' || entry.peer.connectionState === 'closed') this.fail(entry, new Error('Voice media connection ended'));
        else this.ready(entry);
      };
      for (const track of entry.stream.getTracks()) entry.peer.addTrack(track, entry.stream);
      entry.channel = entry.peer.createDataChannel('oai-events');
      entry.channel.onopen = () => this.ready(entry);
      entry.channel.onmessage = event => {
        if (!this.current(entry)) return;
        let message;
        try { message = JSON.parse(event.data); }
        catch (error) {
          // DEFENSE: A malformed upstream data-channel event cannot participate in the session readiness protocol.
          this.fail(entry, error); return;
        }
        if (['session.started', 'session.created', 'session.updated'].includes(message.type)) {
          entry.sessionReady = true;
          this.ready(entry);
        } else if (message.type === 'error') this.fail(entry, new Error(message.error?.message ?? message.message ?? 'Voice service error'));
        else {
          const observed = message.type === 'turn.done'
            ? message.turn?.role === 'user' ? 'speech_stopped' : 'audio_stopped'
            : voiceEvents.get(message.type);
          if (entry.ready && observed && (message.type !== 'response.done' || message.response?.status !== 'completed'))
            this.observe('VoiceObserved', { ticket: entry.ticket, observed });
        }
      };
      entry.channel.onerror = () => this.fail(entry, new Error('Voice data channel failed'));
      entry.channel.onclose = () => this.fail(entry, new Error('Voice data channel ended'));
      await entry.peer.setLocalDescription(await entry.peer.createOffer());
      await this.iceGathered(entry);
      if (!this.current(entry)) return;
      const body = await this.request('/api/audio/sessions', { method: 'POST',
        headers: { 'content-type': 'application/json' }, signal: entry.controller.signal,
        body: stringifyJson({ connection: effect.connection, task_id: effect.task,
          browser_id: this.browserId, sdp: entry.peer.localDescription.sdp }),
      });
      entry.session = body.id;
      if (!this.current(entry)) { this.stopSession(entry); return; }
      await entry.peer.setRemoteDescription({ type: 'answer', sdp: body.sdp });
      if (!this.current(entry)) return;
      entry.events = new this.EventSource(this.url(`/api/audio/sessions/${encodeURIComponent(body.id)}/events`), { withCredentials: true });
      entry.events.onmessage = event => {
        if (!this.current(entry)) return;
        let message;
        try { message = JSON.parse(event.data); }
        catch (error) {
          // DEFENSE: Invalid JSON on the host event stream cannot be interpreted as a voice observation.
          this.fail(entry, error); return;
        }
        if (message.type === 'ready') { entry.controlReady = true; this.ready(entry); }
        else if (message.type === 'account_changed') this.accountChanged(message.error);
        else if (message.type === 'error') {
          this.fail(entry, new Error(message.message ?? 'Voice control connection failed'));
        }
        else if (message.type === 'stopped') {
          if (entry.finishing) return;
          this.observe('Ended', { ticket: entry.ticket, reason: message.reason ?? '' });
          this.release(entry.ticket);
        } else if (message.type === 'work') {
          this.observe('WorkNotice', { ticket: entry.ticket, text: message.text });
        } else if (message.type === 'transcript') {
          entry.live ??= new Map();
          const key = message.role;
          if (message.final) {
            // A final may follow deltas from the next utterance; the host supplies the remaining partial snapshot.
            if (message.remaining) entry.live.set(key, message.remaining);
            else entry.live.delete(key);
          } else entry.live.set(key, (entry.live.get(key) ?? '') + message.text);
          this.observe('LiveText', { ticket: entry.ticket, text: [...entry.live.values()].join('\n') });
        }
      };
      entry.events.onerror = () => this.fail(entry, new Error('Voice control connection ended'));
      this.ready(entry);
    } catch (error) {
      // DEFENSE: Microphone permission, SDP negotiation, the local endpoint or upstream authentication can fail during startup.
      if (error.name !== 'AbortError') this.fail(entry, error);
    }
  }
  ready(entry) {
    if (!this.current(entry) || entry.ready || !entry.controlReady || !entry.sessionReady ||
      entry.peer.connectionState !== 'connected' || entry.channel.readyState !== 'open') return;
    entry.ready = true;
    clearTimeout(entry.timer);
    entry.durationTimer = setTimeout(() => {
      if (!this.current(entry)) return;
      this.observe('Ended', { ticket: entry.ticket, reason: 'Voice session duration limit reached' });
      this.release(entry.ticket);
    }, this.limits.session_max_ms);
    for (const track of entry.stream.getAudioTracks()) track.enabled = !entry.inputMuted;
    this.observe('VoiceReady', { ticket: entry.ticket });
    this.readingSelection();
  }
  readingSelection() {
    const entry = [...this.resources.values()].find(value => value.ready && !value.finishing);
    if (!entry) return;
    const selection = document.getSelection();
    if (!selection?.rangeCount || selection.isCollapsed) return;
    const range = selection.getRangeAt(0);
    const element = node => node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
    const first = element(range.startContainer)?.closest('[data-reading-anchor]');
    const last = element(range.endContainer)?.closest('[data-reading-anchor]');
    const root = first?.closest('[data-reading-root]');
    if (!last || !root?.contains(last) || root.dataset.taskId !== String(entry.task)) return;
    const selected = range.toString();
    if (!selected.trim()) return;
    const leading = range.cloneRange(), trailing = range.cloneRange();
    leading.collapse(true);
    leading.setStart(first, 0);
    trailing.collapse(false);
    trailing.setEnd(last, last.childNodes.length);
    const prefix = leading.toString();
    const suffix = trailing.toString();
    const offset = new TextEncoder().encode(prefix).length;
    const pointer = { task_id: entry.task, anchor: first.dataset.readingIdentity, offset,
      end_anchor: last.dataset.readingIdentity,
      before: Array.from(prefix.slice(-1601)).slice(-600).join(''),
      selection: selected, after: Array.from(suffix.slice(0, 1601)).slice(0, 600).join('') };
    clearTimeout(entry.pointTimer);
    entry.pointTimer = setTimeout(() => {
      entry.nextPoint = pointer;
      void this.sendSelection(entry);
    }, 70);
  }
  async sendSelection(entry) {
    if (entry.sendingPoint) return;
    entry.sendingPoint = true;
    try {
      while (this.current(entry) && entry.session && entry.nextPoint) {
        const body = stringifyJson(entry.nextPoint);
        entry.nextPoint = null;
        await this.request(this.url(`/api/audio/sessions/${encodeURIComponent(entry.session)}/reading`), {
          method: 'POST', headers: { 'content-type': 'application/json' }, body, signal: entry.controller.signal,
        });
      }
    } catch (error) {
      // DEFENSE: A failed selection delivery must not close a healthy audio connection.
      if (this.current(entry) && !entry.finishing) this.observe('WorkNotice',
        { ticket: entry.ticket, text: `未能共享选区 · ${error.message}` });
    } finally { entry.sendingPoint = false; }
  }
  iceGathered(entry) {
    if (entry.peer.iceGatheringState === 'complete') return Promise.resolve();
    return new Promise((resolve, reject) => {
      const changed = () => {
        if (entry.peer.iceGatheringState === 'complete') { cleanup(); resolve(); }
      };
      const aborted = () => { cleanup(); reject(new DOMException('Voice cancelled', 'AbortError')); };
      const cleanup = () => {
        entry.peer.removeEventListener('icegatheringstatechange', changed);
        entry.controller.signal.removeEventListener('abort', aborted);
      };
      entry.peer.addEventListener('icegatheringstatechange', changed);
      entry.controller.signal.addEventListener('abort', aborted, { once: true });
    });
  }
  muteInput(effect) {
    const entry = this.resources.get(effect.ticket);
    if (!entry || !this.current(entry)) return;
    entry.inputMuted = effect.muted;
    for (const track of entry.stream?.getAudioTracks() ?? []) track.enabled = entry.ready && !effect.muted;
  }
  muteOutput(effect) {
    const entry = this.resources.get(effect.ticket);
    if (!entry || !this.current(entry)) return;
    entry.outputMuted = effect.muted;
    if (entry.output) entry.output.muted = effect.muted;
  }
  stopTracks(entry) { for (const track of entry.stream?.getTracks() ?? []) track.stop(); }
  async finishVoice(ticket) {
    const entry = this.resources.get(ticket);
    // DEFENSE: A provider disconnect can release the call before the browser receives its observation.
    if (!entry?.session) {
      this.observe('VoiceSettled', { ticket, transcripts: null });
      return;
    }
    entry.finishing = true;
    clearTimeout(entry.durationTimer);
    clearTimeout(entry.pointTimer);
    this.stopTracks(entry);
    entry.output?.pause();
    if (entry.output) entry.output.srcObject = null;
    const id = entry.session;
    entry.session = null;
    let transcripts = null;
    try {
      // Keep the event stream open until the stop endpoint drains and acknowledges the final transcripts.
      const receipt = await this.request(this.url(`/api/audio/sessions/${encodeURIComponent(id)}/stop`), {
        method: 'POST', signal: AbortSignal.any([
          entry.controller.signal, AbortSignal.timeout(Number(this.limits.connect_timeout_ms)),
        ]),
      });
      transcripts = receipt.transcripts;
    } catch {
      // DEFENSE: A disconnect or a timeout can leave the transcript outcome unknown.
    }
    if (this.current(entry)) this.observe('VoiceSettled', { ticket, transcripts });
  }
  stopSession(entry, keepalive = false) {
    if (!entry.session) return;
    const id = entry.session;
    entry.session = null;
    // DEFENSE: Hang-up and page release can race with a network disconnect; local media is already released even when the stop request fails.
    void this.fetch(this.url(`/api/audio/sessions/${encodeURIComponent(id)}/stop`), {
      method: 'POST', credentials: 'same-origin', keepalive,
    }).catch(() => {});
  }
  release(ticket, keepalive = false) {
    const entry = this.resources.get(ticket);
    if (!entry) return;
    this.resources.delete(ticket);
    entry.controller.abort();
    clearTimeout(entry.timer);
    clearTimeout(entry.durationTimer);
    clearTimeout(entry.pointTimer);
    entry.events?.close();
    if (entry.recorder?.state === 'recording') entry.recorder.stop();
    this.stopTracks(entry);
    entry.channel?.close();
    entry.peer?.close();
    if (entry.output) { entry.output.pause(); entry.output.srcObject = null; }
    entry.chunks = [];
    this.stopSession(entry, keepalive);
  }
  dispose() {
    this.disposed = true;
    for (const ticket of [...this.resources.keys()]) this.release(ticket, true);
  }
  async execute(tag, effect) {
    switch (tag) {
      case 'LoadCapabilities': return this.capabilities();
      case 'Record': return this.record(effect);
      case 'Transcribe': return this.transcribe(effect);
      case 'CreateTask': return this.create(effect);
      case 'ConnectVoice': return this.connect(effect);
      case 'FinishVoice': return this.finishVoice(effect.ticket);
      case 'SetInputMute': return this.muteInput(effect);
      case 'SetOutputMute': return this.muteOutput(effect);
      case 'Release': return this.release(effect.ticket);
    }
  }
}

import { decodeRemoteTransportAction, type RemoteConnectorSessionAction, type JsonValue,
} from '../host/generated/model-schema.ts';

export interface TransportIO {
  connect(generation: number): void;
  sendHello(): void;
  retry(generation: number, deadline: number): void;
  heartbeat(generation: number, deadline: number): void;
  ping(): void;
  retire(): void;
  authenticationFailed(): void;
}
export function interpretTransport(actions: unknown[], io: TransportIO): void {
  for (const raw of actions) {
    const action = decodeRemoteTransportAction(raw);
    switch (action.kind) {
      case 'connect': io.connect(action.generation); continue;
      case 'send_hello': io.sendHello(); continue;
      case 'retry': io.retry(action.generation, action.deadline); continue;
      case 'heartbeat': io.heartbeat(action.generation, action.deadline); continue;
      case 'ping': io.ping(); continue;
      case 'retire': io.retire(); continue;
      case 'auth_failed': io.authenticationFailed(); continue;
    }
    const exhaustive: never = action;
    throw new TypeError(`Unknown remote transport action: ${String(exhaustive)}`);
  }
}
type SessionAction = RemoteConnectorSessionAction;
type FrameAction = Extract<SessionAction, {kind: 'ignore' | 'disconnect' | 'ready' | 'controller_open' | 'controller_close' | 'request' | 'pair_request' | 'pong'}>;
type CaptureAction = Extract<SessionAction, {kind: 'ignore' | 'snapshot' | 'unsubscribed'}>;
type DeliveryAction = Extract<SessionAction, {kind: 'ignore' | 'deliver'}>;
type QueueAction = Extract<SessionAction, {kind: 'ignore' | 'disconnect' | 'enqueue'}>;
export interface ConnectorFrameIO {
  disconnect(): void; ready(): void;
  opened(value: Extract<SessionAction, {kind: 'controller_open'}>): void;
  closed(connectionId: string): void;
  request(value: Extract<SessionAction, {kind: 'request'}>): void;
  pairRequest(value: JsonValue): void; pong(): void;
}
/** A relay-frame observation is interpreted once, after its session state is installed. */
export function interpretConnectorFrame(action: FrameAction, io: ConnectorFrameIO): void {
  switch (action.kind) {
    case 'ignore': return;
    case 'disconnect': io.disconnect(); return;
    case 'ready': io.ready(); return;
    case 'controller_open': io.opened(action); return;
    case 'controller_close': io.closed(action.connection_id); return;
    case 'request': io.request(action); return;
    case 'pair_request': io.pairRequest(action.request); return;
    case 'pong': io.pong(); return;
  }
  const exhaustive: never = action;
  throw new TypeError(`Unknown connector action: ${String(exhaustive)}`);
}
export function interpretConnectorCapture(action: CaptureAction,
  io: {snapshot(): void | Promise<void>; unsubscribed(): void}): void | Promise<void> {
  switch (action.kind) {
    case 'ignore': return;
    case 'snapshot': return io.snapshot();
    case 'unsubscribed': io.unsubscribed(); return;
  }
  const exhaustive: never = action;
  throw new TypeError(`Unknown connector action: ${String(exhaustive)}`);
}
export function interpretConnectorDelivery(action: DeliveryAction, deliver: () => void): void {
  switch (action.kind) {
    case 'ignore': return;
    case 'deliver': deliver(); return;
  }
  const exhaustive: never = action;
  throw new TypeError(`Unknown connector action: ${String(exhaustive)}`);
}
export interface RemoteOperationQueue {
  active: boolean;
  tail: Promise<void>;
}
export interface RemoteQueueIO {
  current(): boolean;
  enqueue(bytes: number): QueueAction;
  dequeue(bytes: number): void;
  disconnect(reason: string): void;
}
export function enqueueRemoteOperation(connection: RemoteOperationQueue, bytes: number,
  operation: () => Promise<void>, io: RemoteQueueIO): void {
  // DEFENSE: A controller can close while an earlier request or notice is still queued.
  if (!connection.active || !io.current()) return;
  const action = io.enqueue(bytes);
  switch (action.kind) {
    case 'ignore': return;
    case 'disconnect': io.disconnect('request_queue_full'); return;
    case 'enqueue': break;
    default: { const exhaustive: never = action; throw new TypeError(String(exhaustive)); }
  }
  connection.tail = connection.tail.then(async () => {
    if (connection.active && io.current()) await operation();
  // DEFENSE: A queued native command can fail after its kernel or journal stops; retire transport without replaying it.
  }).catch(() => { io.disconnect('request_processing_failed'); }).finally(() => { io.dequeue(bytes); });
}

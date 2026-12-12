import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';

export const root = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const buildDirectory = path.join(root, '.build');
export const targets = {
  schema: { module: 'Adapters.ModelSchema', model: 'SchemaModel', entry: ['call'], global: '__selvedgeSchema', exported: 'call' },
  kernel: { module: 'Kernel.Packet', model: 'KernelModel', entry: ['initial', 'journal_publication', 'world_observation', 'world_outline', 'tool_catalog_json',
    'task_registry_restore', 'project_registry_restore', 'card_registry_restore', 'workflow_registry_restore',
    'work_registry_restore', 'workflow_definition_registry_restore', 'work_ownership_restore', 'compaction_registry_restore',
    'task_fork_affected',
    'title_registry_restore',
    'task_publication', 'task_publication_includes_context',
    'task_publication_appended', 'task_context_publication', 'task_tools_publication',
    'task_history_since', 'empty_history', 'extend_history', 'history_length',
    'history_parent', 'inherited_history_length', 'task_for_history',
    'browser_history_read', 'history_preview_messages', 'complete_history_publication',
    'empty_history_references', 'append_history_references', 'history_references_valid', 'task_publication_references',
    'workflow_instance_at', 'work_publication_at', 'workflow_definition_at',
    'card_publication_at', 'project_publication_at', 'compaction_publication_at',
    'assess', 'remote_reconciliation_needed'],
  global: '__selvedgeKernel' },
  host: { module: 'Adapters.Api', model: 'HostModel', entry: ['call', 'dispatch_initial', 'dispatch_step', 'rpc_initial', 'rpc_step', 'audio_session_initial', 'audio_session_step', 'audio_transport_initial', 'audio_transport_step', 'remote_transport_initial', 'remote_transport_step', 'connector_initial', 'connector_step', 'pairing_initial', 'pairing_step', 'local_resource_initial', 'local_resource_step', 'cloud_resource_initial', 'cloud_resource_step', 'browser_live_stream_initial', 'browser_live_stream_step', 'provider_stream_initial', 'provider_stream_step'], global: '__selvedgeHost', exported: 'call' },
  browser: { module: 'Browser.Runtime', model: 'BrowserModel', entry: ['call', 'native_document', 'materialize_native_roots'], global: '__selvedgeBrowser', exported: 'browserCall' },
  interaction: { module: 'Browser.Application', model: 'InteractionModel', entry: ['call', 'prepare', 'rebase', 'task_index_depth', 'prepared_call', 'native_document', 'native_region', 'native_stream', 'materialize_native_roots'], global: '__selvedgeInteraction', exported: 'interactionCall' }
};
export const jsonEntries = {
  selvedge_parse_json: 'Foundation.TextJson.parse_json',
  selvedge_render_json: 'Foundation.TextJson.render_json',
  selvedge_input_nesting: 'Foundation.TextJson.input_nesting',
  selvedge_input_nesting_error: 'Foundation.TextJson.input_nesting_error',
  selvedge_consume_input_nesting: 'Foundation.TextJson.consume_input_nesting'
};

export async function run(command, args) {
  const output = await new Promise((resolve, reject) => {
    const child = spawn(command, args, { cwd: root, stdio: ['ignore', 'pipe', 'pipe'] });
    const chunks = [];
    child.stdout.on('data', chunk => chunks.push(chunk));
    child.stderr.on('data', chunk => chunks.push(chunk));
    child.on('error', reject);
    child.on('close', code => resolve({ code, text: Buffer.concat(chunks).toString() }));
  });
  if (output.code !== 0) {
    await mkdir(path.join(buildDirectory, 'logs'), { recursive: true });
    const filename = path.join(buildDirectory, 'logs', `${path.basename(command)}-${Date.now()}.log`);
    await writeFile(filename, output.text);
    throw new Error(`${command} failed (${output.code}); full output: ${filename}\n${output.text.slice(-5000)}`);
  }
  return output.text;
}

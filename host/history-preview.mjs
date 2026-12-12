import { boundary } from './public/model-boundary.mjs';
import { observeMarkdownSearchBlocks } from './public/markdown-fence-observation.mjs';

export async function browserHistoryReply(command, reply, readMessages) {
  if (command.op !== 'search_history' || !reply.ok) return reply;
  if (reply.result.hits.every(hit => hit.kind === 'title')) return reply;
  // The journal reads each hit at its original message index in the world that supplied the search result.
  const messages = await readMessages(reply.result.hits);
  const hits = reply.result.hits.map((hit, index) => {
    if (hit.kind === 'title') return hit;
    const text = boundary('browser.history_text', { message: messages[index] });
    const blocks = observeMarkdownSearchBlocks(text);
    return { ...hit, preview: boundary('browser.history_preview', { query: command.query, blocks }) };
  });
  return { ...reply, result: { ...reply.result, hits } };
}

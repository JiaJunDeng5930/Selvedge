import { PacedText } from './markdown.mjs';
import { createMarkdownFenceParser } from './markdown-fence-observation.mjs';

/** Observe the pinned Markdown parser; eligibility and DSL meaning belong to the extracted model. */
export class MarkdownFenceObserver {
  constructor(options = {}) {
    this.options = options;
    this.disposed = false;
    this.epoch = null;
    this.revision = 0n;
    this.text = '';
    this.ending = 'open';
    this.generation = 0;
    this.buffer = null;
  }
  reset(epoch) {
    this.buffer?.dispose();
    this.epoch = epoch;
    this.text = '';
    this.ending = 'open';
    const generation = ++this.generation;
    const reported = new Map();
    let previousEnding;
    const parser = createMarkdownFenceParser((fences, prefix, firstChanged, finished) => {
      if (this.disposed || generation !== this.generation) return;
      const ending = this.ending;
      // PacedText ends a completed document in the same tick as its last write.
      // Report that batch once, after parser_end has flushed any closing delimiter.
      if (!finished && ending !== 'open' && prefix === this.text) return;
      const all = previousEnding !== ending || finished;
      previousEnding = ending;
      for (let index = all ? 0 : firstChanged; index < fences.length; index++) {
        const fence = fences[index];
        const previous = reported.get(fence.ordinal);
        if (!all && previous && previous.info === fence.info && previous.code === fence.code &&
            previous.closed === fence.closed) continue;
        reported.set(fence.ordinal, { info: fence.info, code: fence.code, closed: fence.closed });
        this.options.onFence?.({
          ordinal: fence.ordinal, kind: fence.kind, info: fence.info,
          infoComplete: true, code: fence.code, closed: fence.closed,
          inputPrefix: prefix, inputRevision: this.revision, epoch: this.epoch,
          ending: this.ending,
        });
      }
      this.options.onChange?.();
    });
    this.buffer = new PacedText(chunk => {
      parser.write(chunk);
    }, () => parser.finish(), { ...this.options, smooth: false });
  }
  sync({ text, epoch, revision, ending }) {
    if (this.disposed) return;
    if (!this.buffer || epoch !== this.epoch || !text.startsWith(this.text)
        || this.ending !== 'open' && text !== this.text) this.reset(epoch);
    const suffix = text.slice(this.text.length);
    const terminal = this.ending === 'open' && ending !== 'open';
    this.text = text;
    this.revision = revision;
    this.ending = ending;
    if (suffix) this.buffer.append(suffix);
    if (terminal) this.buffer.finish();
  }
  isCaughtUp() {
    return !this.disposed && this.buffer?.isCaughtUp(this.text.length) &&
      (this.ending === 'open' || this.buffer.finished === true);
  }
  async whenCaughtUp(length = this.text.length) {
    if (this.disposed || !this.buffer) return false;
    const buffer = this.buffer;
    if (!await buffer.whenCaughtUp(length)) return false;
    // End-of-input may flush a final fence delimiter held by the Markdown parser.
    if (this.ending !== 'open' && !await buffer.whenFinished()) return false;
    return !this.disposed && buffer === this.buffer;
  }
  dispose() {
    if (this.disposed) return;
    this.disposed = true;
    this.generation++;
    this.buffer?.dispose();
    this.buffer = null;
  }
}

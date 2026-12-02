// Search chooses the message and supplies its normalized query. This walk only
// observes where that text is painted in the message's Markdown surface.
const excluded = '[hidden],[inert],[aria-hidden="true"],.interactive-markdown-target,.code-toolbar,code[data-language="selvedge-ui"]';
const textBlock = 'p,h1,h2,h3,h4,h5,h6,li,blockquote,pre,td,th,.math-source';
const foldAscii = text => text.replace(/[A-Z]/g, letter => letter.toLowerCase());

function boundary(parts, offset, end) {
  for (const part of parts) {
    if (offset < part.length || end && offset === part.length) return [part.node, part.start + offset];
    offset -= part.length;
  }
}

const visibleRect = rect => rect.width > 0 && rect.height > 0;

export function firstRangeRect(range) {
  return Array.from(range.getClientRects()).find(visibleRect);
}

export function historyMatchTop(range, message, height, clearance) {
  const messageTop = message.getBoundingClientRect().top;
  if (!range) return messageTop - clearance;
  const rects = Array.from(range.getClientRects()).filter(visibleRect);
  // DEFENSE: Formatting can replace a match's text nodes and remove their native rectangles.
  if (!rects.length) return messageTop - clearance;
  const first = rects[0];
  const bottom = rects.reduce((bottom, rect) => Math.max(bottom, rect.bottom), first.bottom);
  const available = height - 2 * clearance;
  if (bottom - messageTop <= available) return messageTop - clearance;
  const block = range.startContainer.parentElement.closest(textBlock);
  if (block && message.contains(block)) {
    const blockTop = block.getBoundingClientRect().top;
    if (bottom - blockTop <= available) return blockTop - clearance;
  }
  return first.top - Math.min(1, clearance);
}

function visibleTabStop(node, viewport) {
  if (!node || node.tabIndex < 0 || node.matches(':disabled,[aria-disabled="true"]') ||
      node.closest('[hidden],[inert],[aria-hidden="true"],details:not([open]) > :not(summary)')) return false;
  const rect = node.getBoundingClientRect();
  return rect.width > 0 && rect.height > 0 && rect.top >= viewport.top - 1 &&
    rect.bottom <= viewport.bottom + 1 && rect.left >= viewport.left - 1 &&
    rect.right <= viewport.right + 1 && getComputedStyle(node).visibility === 'visible';
}

export function nextHistoryFocus(reader, message, range) {
  // Keep the first keyboard move in the visible passage or at its reading controls.
  const origin = range?.startContainer ?? message;
  const bounds = reader.getBoundingClientRect();
  const nearby = Array.from(message.querySelectorAll('a[href],button,input,textarea,select,summary,[tabindex]')).find(node =>
    (node.contains(origin) || origin.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_FOLLOWING) &&
    visibleTabStop(node, bounds));
  if (nearby) return nearby;

  const view = reader.closest('[data-view]');
  const viewport = { top: 0, left: 0, right: innerWidth, bottom: innerHeight };
  return [
    reader.parentElement.querySelector('[data-page-region="latest-action"] > button'),
    view.querySelector('[data-composer-dock] > textarea'),
    view.querySelector('[data-semantic-key="return-to-search"]'),
  ].find(node => visibleTabStop(node, viewport));
}

export function* findHistoryRange(body, query) {
  if (!query) return null;
  const document = body.ownerDocument;
  const walker = document.createTreeWalker(body, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
    acceptNode: node => node.nodeType === Node.ELEMENT_NODE && node.matches(excluded)
      ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT,
  });
  let block, tail = '', previous = [];
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (node.nodeType !== Node.TEXT_NODE) {
      if (node.tagName === 'BR') { tail = ''; previous = []; }
      yield;
      continue;
    }
    const containingBlock = node.parentElement.closest(textBlock) ?? body;
    if (block !== containingBlock) { block = containingBlock; tail = ''; previous = []; }
    for (let start = 0; start < node.length; start += 4096) {
      const current = foldAscii(node.substringData(start, 4096));
      const text = tail + current;
      const parts = [...previous, { node, start, length: current.length }];
      for (let match = text.indexOf(query); match >= 0; match = text.indexOf(query, match + 1)) {
        const range = document.createRange();
        range.setStart(...boundary(parts, match, false));
        range.setEnd(...boundary(parts, match + query.length, true));
        const owner = range.startContainer.parentElement;
        if (getComputedStyle(owner).visibility === 'visible' && firstRangeRect(range)) return range;
        yield;
      }
      // Only a possible cross-node prefix is needed on the next turn.
      let skip = Math.max(0, text.length - query.length + 1);
      tail = text.slice(skip);
      previous = [];
      for (const part of parts) {
        if (skip >= part.length) skip -= part.length;
        else {
          previous.push({ node: part.node, start: part.start + skip, length: part.length - skip });
          skip = 0;
        }
      }
      yield;
    }
  }
  return null;
}

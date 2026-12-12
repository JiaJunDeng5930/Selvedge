// The extracted model marks the native targets whose layout should keep them exposed.
// Scrolling alone does not change this signature or move keyboard focus.
export function revealInScrollport(node) {
  node.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'instant' });
}
export function revealAndFocus(node) {
  revealInScrollport(node);
  node.focus({ preventScroll: true });
}

export function exposeSearchResultTitle(target) {
  const results = target.closest('[data-page-region="history-results"]');
  const main = results?.parentElement;
  const summary = main?.querySelector(':scope > [data-semantic-key="history-query-summary"]');
  const title = target.closest('[data-semantic-key="result"]')?.firstElementChild;
  if (!title || !summary?.getClientRects().length) return;
  const header = summary.getBoundingClientRect();
  const heading = title.getBoundingClientRect();
  if (heading.top >= header.bottom || heading.bottom <= header.top) return;
  const overlap = Math.ceil(header.bottom - heading.top);
  const viewport = main.getBoundingClientRect();
  const hit = target.firstElementChild?.getBoundingClientRect() ?? target.getBoundingClientRect();
  // A long preview can extend below the viewport. Keep its leading text visible
  // while uncovering the title, so the focused result stays identifiable.
  if (hit.bottom + overlap <= viewport.bottom + 1) main.scrollTop -= overlap;
}

export function focusSearchReplacement(control, results, replacedPage) {
  // Moving a reused pager button to the new page can blur it even though
  // the button still has a layout box.
  if (!control || !results || (!replacedPage && control.getClientRects().length)) return;
  const document = control.ownerDocument;
  if (document.activeElement !== control && document.activeElement !== document.body) return;
  // Retry is replaced by progress before the next page exists. Keep focus
  // on that status so the next render can respect any intervening user move.
  const target = results.querySelector('[data-semantic-key="history-searching"], [data-semantic-key="history/retry-page"]')
    ?? results.querySelector('[data-semantic-key="result"] button[data-semantic-key="open"]')
    ?? results.querySelector('[role="status"]');
  if (!target) return;
  revealAndFocus(target);
  exposeSearchResultTitle(target);
}

function alignDrawerList(node) {
  if (!node.matches('[data-task-tree-row]')) return;
  const drawer = node.closest('dialog[data-semantic-key="task-navigation"]');
  const list = drawer && node.closest('[data-workspace-navigation="collection"]');
  if (!list || list.scrollTop <= 0) return;
  const top = list.getBoundingClientRect().top + list.clientTop;
  const previous = [...list.querySelectorAll('[data-task-tree-row], [data-navigation-owner]')].find(row => {
    if (row === node) return false;
    const bounds = row.getBoundingClientRect();
    return bounds.top < top - 1 && bounds.bottom > top + 1;
  });
  if (!previous) return;
  const offset = Math.ceil(previous.getBoundingClientRect().bottom - top);
  const available = list.scrollHeight - list.clientHeight - list.scrollTop;
  // At the end of the list the selected row can already be at the bottom edge.
  // Give the scrollport room to move the preceding clipped row out of view.
  if (offset > available) {
    const padding = parseFloat(getComputedStyle(list).paddingBottom);
    list.style.setProperty('--task-drawer-scroll-tail', `${padding + offset - available}px`);
  }
  list.scrollTop += offset;
}

export function createLayoutRevealer(root, activeModal) {
  let previous = new Map();
  const coordinate = value => Math.round(value * 100) / 100;
  return function revealLayoutTargets() {
    const current = new Map();
    const modal = activeModal();
    for (const node of root.querySelectorAll('[data-reveal-on-layout="true"]')) {
      if (modal && !modal.contains(node)) {
        // A foreground native dialog makes the background inert without adding an inert attribute.
        if (previous.has(node)) current.set(node, previous.get(node));
        continue;
      }
      if (!node.getClientRects().length || node.closest('[aria-hidden="true"],[inert]')
        || getComputedStyle(node).visibility === 'hidden') continue;
      const box = node.getBoundingClientRect();
      const ports = [];
      const geometry = [box.width, box.height];
      let scrollLeft = 0;
      let scrollTop = 0;
      for (let parent = node.parentElement; parent; parent = parent.parentElement) {
        scrollLeft += parent.scrollLeft;
        scrollTop += parent.scrollTop;
        const style = getComputedStyle(parent);
        if (![style.overflowX, style.overflowY].some(value => /^(auto|scroll|overlay)$/.test(value))) continue;
        const bounds = parent.getBoundingClientRect();
        ports.push(parent);
        geometry.push(parent.clientWidth, parent.clientHeight,
          coordinate(box.left - bounds.left + scrollLeft),
          coordinate(box.top - bounds.top + scrollTop));
      }
      if (!ports.length) geometry.push(document.documentElement.clientWidth, document.documentElement.clientHeight);
      const signature = JSON.stringify(geometry);
      const before = previous.get(node);
      if (!before || before.signature !== signature || before.ports.length !== ports.length
        || ports.some((port, index) => port !== before.ports[index])) {
        revealInScrollport(node);
        alignDrawerList(node);
      }
      current.set(node, { signature, ports });
    }
    previous = current;
  };
}

// The model places the same repair beside its field and in the fixed actions.
// Use the inline placement only while both the field and its repair fit.
export function createEditorRepairPlacement(activeModal) {
  const placement = 'data-editor-repair-inline';
  let current;
  function dispose() {
    if (!current) return;
    current.observer.disconnect();
    current.dialog.removeAttribute(placement);
    current = undefined;
  }
  function refresh() {
    const dialog = activeModal();
    const body = dialog?.querySelector(':scope > form[data-semantic-key="editor"] > [data-surface-role="dialog-body"]');
    const inline = body?.querySelector('[data-semantic-key="property-repair"]');
    // The editor publishes the field immediately before its repair.
    const field = inline?.previousElementSibling;
    const footer = body?.nextElementSibling?.querySelector('[data-semantic-key="editor-commit-reason"]');
    if (current?.dialog === dialog && current?.inline === inline && current?.field === field && current?.footer === footer)
      return;
    dispose();
    if (!field || !footer) return;

    const visible = new Set();
    const observer = new IntersectionObserver(entries => {
      // DEFENSE: A queued receipt from a dismissed or replaced repair cannot
      // change the placement in the current editor.
      if (current?.observer !== observer) return;
      for (const entry of entries) {
        if (entry.isIntersecting && entry.intersectionRatio === 1) visible.add(entry.target);
        else visible.delete(entry.target);
      }
      dialog.toggleAttribute(placement, visible.has(field) && visible.has(inline));
    }, { root: body, threshold: 1 });
    current = { dialog, inline, field, footer, observer };
    observer.observe(field);
    observer.observe(inline);
  }
  return { refresh, dispose };
}

const dateFormat = new Intl.DateTimeFormat('zh-CN', {
  month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
});
const chineseWords = new Intl.Segmenter('zh', { granularity: 'word' });
const nodeNameSelector = '[data-semantic-key="workflow-node-name"] > summary';
const previewNameSelector = '[data-semantic-key="workflow-preview-name"]';
const overflowSelector = '[data-workflow-overflow]';
const formControlSelector = 'button,a,input,select,textarea';
const panThreshold = 6;

function cardNameTarget(target, nameSelector) {
  const card = target.closest('[data-semantic-key="workflow-node"]');
  return card?.querySelector(`:scope > ${nameSelector}${overflowSelector}`);
}

function wrapWorkflowName(target) {
  const text = target.textContent;
  if (target.childElementCount || !/\p{Script=Han}/u.test(text)) return;
  // Preserve the product term and parenthetical phrases when ICU separates them.
  const words = text.split(/(工作流|（[^（）]+）|\([^()]+\))/u).flatMap((part, index) =>
    index % 2 ? [part] : Array.from(chineseWords.segment(part), entry => entry.segment));
  if (words.length < 2) return;
  const content = target.ownerDocument.createDocumentFragment();
  for (const word of words) {
    if (content.firstChild) content.append(target.ownerDocument.createElement('wbr'));
    content.append(word);
  }
  target.replaceChildren(content);
}

function limitNodeNameLines(summary) {
  const card = summary.parentElement.parentElement;
  const role = card.querySelector('[data-semantic-key^="workflow-node-kind/"]');
  const { paddingBlockStart, paddingBlockEnd, rowGap } = getComputedStyle(card);
  const style = getComputedStyle(summary);
  // Clamp to whole lines inside the node after reserving space for its role.
  const room = card.clientHeight - role.offsetHeight - parseFloat(paddingBlockStart) -
    parseFloat(paddingBlockEnd) - parseFloat(rowGap);
  const limit = Number(style.getPropertyValue('--workflow-name-line-limit'));
  const lines = Math.max(1, Math.min(limit, Math.floor(room / parseFloat(style.lineHeight))));
  summary.style.setProperty('--workflow-name-lines', String(lines));
}

export function showWorkflowTimes(surface) {
  for (const time of surface.querySelectorAll('time[data-epoch-seconds]:not([datetime])')) {
    const date = new Date(Number(time.dataset.epochSeconds) * 1000);
    time.dateTime = date.toISOString();
    time.textContent = dateFormat.format(date);
  }
}

// The scene supplies workflow groups and target identities. All coordinates
// here belong to the browser viewport and never change a workflow definition.
export function installWorkflowViewport(surface) {
  const views = new WeakMap();
  const viewportSelector = '[data-workflow-canvas]';
  const scrollableFrame = '[data-workflow-frame="overview"], [data-workflow-reading]';
  const inset = 16;
  const shortLandscape = matchMedia('(orientation: landscape) and (max-height: 480px)');
  const defaultThumbnailZoom = 0.85;
  const minThumbnailZoom = 0.5;
  const maxThumbnailZoom = 1.45;
  const clamp = scale => Math.max(0.06, Math.min(2.5, scale));
  let labels = new Set();
  let observedViewport;
  let expandedPreview;
  let expandedNode;
  const labelObserver = new ResizeObserver(entries => {
    for (const { target } of entries) {
      const name = target.closest('[data-semantic-key="workflow-preview-name"]');
      if (!name && target.clientWidth > 0) limitNodeNameLines(target);
      const tolerance = name ? 0 : 1;
      const overflow = target.scrollHeight - target.clientHeight > tolerance ||
        target.scrollWidth - target.clientWidth > tolerance;
      if (name) {
        name.toggleAttribute('data-workflow-overflow', overflow);
        name.tabIndex = overflow ? 0 : -1;
        if (overflow) name.setAttribute('aria-expanded', String(expandedPreview?.source === name));
        else {
          if (expandedPreview?.source === name) closePreview();
          name.removeAttribute('aria-expanded');
        }
      } else if (!target.parentElement.open) {
        target.toggleAttribute('data-workflow-overflow', overflow);
        target.tabIndex = overflow ? 0 : -1;
        if (overflow) target.removeAttribute('aria-disabled');
        else target.setAttribute('aria-disabled', 'true');
      }
    }
  });
  function closePreview(returnFocus = false) {
    if (!expandedPreview) return;
    const { viewport, source, previousScroll, revealedScroll } = expandedPreview;
    const restoreScroll = returnFocus && Math.abs(viewport.scrollTop - revealedScroll) <= 1;
    expandedPreview = undefined;
    source.setAttribute('aria-expanded', 'false');
    if (restoreScroll) viewport.scrollTop = previousScroll;
    if (returnFocus) source.focus({ preventScroll: restoreScroll });
  }
  function showName(panel, text) {
    const name = panel.querySelector('[data-workflow-full-name]');
    if (name.textContent !== text) {
      name.textContent = text;
      wrapWorkflowName(name);
    }
    return panel;
  }
  function showPreviewName(source) {
    const panel = source.closest('[data-workflow-tile]').querySelector('[data-workflow-preview-detail]');
    return showName(panel, source.querySelector('[data-workflow-preview-text]').textContent);
  }
  function closeNodeName(returnFocus = false) {
    if (!expandedNode) return;
    const { source, disclosure } = expandedNode;
    if (returnFocus) source.focus({ preventScroll: true });
    expandedNode = undefined;
    disclosure.open = false;
  }
  const viewportObserver = new ResizeObserver(entries => {
    for (const { target } of entries) {
      const workspace = target.closest('[data-workflow-workspace]');
      const current = view(target);
      const overview = current.frame === 'overview';
      if (workspace && current.fitted && (overview || !current.reading)) fit(workspace, overview);
    }
  });

  function view(viewport) {
    let current = views.get(viewport);
    if (!current) {
      current = { x: inset, y: inset, scale: 1, target: '', drag: null, frame: null, fitted: false,
        reading: parseFloat(getComputedStyle(document.documentElement).fontSize) >= 24, readingActions: false,
        thumbnailZoom: defaultThumbnailZoom };
      views.set(viewport, current);
    }
    return current;
  }

  function place(viewport, current) {
    viewport.style.setProperty('--workflow-x', `${current.x}px`);
    viewport.style.setProperty('--workflow-y', `${current.y}px`);
    viewport.style.setProperty('--workflow-scale', current.scale);
  }

  function showZoomLimits(workspace, current) {
    const overview = current.frame === 'overview';
    const limits = overview
      ? { in: current.thumbnailZoom >= maxThumbnailZoom, out: current.thumbnailZoom <= minThumbnailZoom }
      : { in: current.scale >= 2.5, out: current.scale <= 0.06 };
    for (const [direction, limit] of Object.entries(limits)) {
      const button = workspace.querySelector(`[data-workflow-zoom="${direction}"]`);
      button.disabled = limit;
      button.title = limit ? (direction === 'in' ? '已达放大上限' : '已达缩小下限') : button.getAttribute('aria-label');
    }
  }

  function zoom(viewport, current, multiplier, x, y) {
    const next = clamp(current.scale * multiplier);
    const ratio = next / current.scale;
    current.x = x - (x - current.x) * ratio;
    current.y = y - (y - current.y) * ratio;
    current.scale = next;
    current.fitted = false;
    place(viewport, current);
    showZoomLimits(viewport.closest('[data-workflow-workspace]'), current);
  }

  function fit(workspace, all = false) {
    const viewport = workspace.querySelector(viewportSelector);
    const picker = workspace.querySelector('[data-workflow-target]');
    const current = view(viewport);
    if (all) closeNodeName();
    current.frame = all ? 'overview' : 'selected';
    current.fitted = true;
    workspace.dataset.workflowFrame = current.frame;
    workspace.toggleAttribute('data-workflow-reading', !all && current.reading);
    showReadingActions(workspace, current);
    workspace.toggleAttribute('data-workflow-focused-canvas', !all && !current.reading &&
      !current.showActions && parseFloat(getComputedStyle(document.documentElement).fontSize) >= 24);
    if (!all && current.reading) {
      closePreview();
      viewport.scrollTop = 0;
      return;
    }
    const zoomRatio = current.thumbnailZoom / defaultThumbnailZoom;
    const compact = viewport.clientWidth <= 450;
    const tablet = viewport.clientWidth >= 550 && viewport.clientWidth <= 820;
    if (all) viewport.style.setProperty('--workflow-thumbnail-column', `${19.5 * zoomRatio}rem`);
    for (const tile of viewport.querySelectorAll('[data-workflow-tile]')) {
      const graph = tile.querySelector('[data-workflow-preview-body]').firstElementChild;
      if (all) {
        // Use the contents' extent: a positioned chart can be wider than the section's layout box.
        const widthLimit = (tile.clientWidth - inset) / graph.scrollWidth;
        const height = (compact ? 270 : 200) * zoomRatio;
        const thumbnailScale = compact ? 1.05 * zoomRatio : current.thumbnailZoom;
        let scale = Math.min(thumbnailScale, widthLimit, height / graph.scrollHeight);
        if (tablet) {
          const limit = Math.min(1.95, widthLimit, 360 / graph.scrollHeight);
          const base = Math.min(1.23, limit);
          const enlargement = (current.thumbnailZoom - defaultThumbnailZoom) / (maxThumbnailZoom - defaultThumbnailZoom);
          scale = enlargement < 0 ? base * zoomRatio : base + (limit - base) * enlargement;
        }
        tile.style.setProperty('--workflow-thumbnail-scale', scale);
        tile.style.setProperty('--workflow-thumbnail-left', `${(tile.clientWidth - scale * graph.scrollWidth) / 2}px`);
        tile.style.setProperty('--workflow-thumbnail-height', `${Math.ceil(scale * graph.scrollHeight) + 8}px`);
      }
    }
    if (all) {
      showZoomLimits(workspace, current);
      return;
    }
    closePreview();
    viewport.scrollTo({ top: 0, left: 0 });
    const group = viewport.querySelector(`[data-semantic-key="${CSS.escape(picker.value)}"]`);
    // DEFENSE: A world update can remove the selected workflow before its native change event is handled.
    if (!group) return;
    const width = viewport.clientWidth;
    const height = Math.min(viewport.clientHeight, innerHeight - viewport.getBoundingClientRect().top);
    const contentWidth = group.scrollWidth;
    const contentHeight = group.scrollHeight;
    const clearance = shortLandscape.matches || width <= 360 ? inset / 2 : inset;
    const normalScale = width >= 900 ? 1.4 : 1;
    current.scale = clamp(Math.min(normalScale,
      (width - 2 * clearance) / contentWidth, (height - 2 * clearance) / contentHeight));
    current.x = Math.max(clearance, (width - contentWidth * current.scale) / 2) - group.offsetLeft * current.scale;
    current.y = Math.max(clearance, (height - contentHeight * current.scale) / 2) - group.offsetTop * current.scale;
    place(viewport, current);
    showZoomLimits(workspace, current);
  }
  function showReadingActions(workspace, current) {
    workspace.toggleAttribute('data-workflow-reading-actions', current.readingActions);
    workspace.querySelector('[data-workflow-zoom="reading-actions"]')
      ?.setAttribute('aria-expanded', String(current.readingActions));
  }
  function select(workspace, target) {
    const viewport = workspace.querySelector(viewportSelector);
    const current = view(viewport);
    current.target = target;
    const picker = workspace.querySelector('[data-workflow-target]');
    const selection = picker.closest('[data-workflow-selection]');
    const label = selection.querySelector('[data-workflow-selected-name] > [data-single-line-content]');
    label.textContent = picker.selectedOptions[0].textContent;
    selection.removeAttribute('title');
    for (const group of workspace.querySelectorAll('[data-workflow-actions] [data-semantic-key^="workflow/"]')) {
      const hidden = group.dataset.semanticKey !== target;
      if (group.hidden !== hidden) group.hidden = hidden;
    }
    for (const tile of viewport.querySelectorAll('[data-workflow-tile]'))
      tile.toggleAttribute('data-workflow-selected', tile.dataset.workflowTile === target);
  }

  function open(workspace, target) {
    closeNodeName();
    workspace.querySelector('[data-workflow-target]').value = target;
    select(workspace, target);
    fit(workspace);
  }

  function zoomFromCenter(viewport, direction) {
    zoom(viewport, view(viewport), direction === 'in' ? 1.25 : 0.8, viewport.clientWidth / 2, viewport.clientHeight / 2);
  }

  surface.addEventListener('pointerover', event => {
    const selection = event.target.closest('[data-workflow-selection]');
    if (!selection) return;
    const label = selection.querySelector('[data-workflow-selected-name]');
    if (matchMedia('(prefers-reduced-motion: reduce)').matches && label.scrollWidth > label.clientWidth) {
      selection.title = label.textContent;
    }
  });
  surface.addEventListener('pointerout', event => {
    const selection = event.target.closest('[data-workflow-selection][title]');
    if (selection && !selection.contains(event.relatedTarget)) selection.removeAttribute('title');
  });

  surface.addEventListener('change', event => {
    if (event.target.matches('[data-workflow-editor-jump]')) {
      const [kind, index] = event.target.value.split('/');
      if (!kind) return;
      const section = kind === 'node' ? 'workflow-node-editor' : 'workflow-connection-editor';
      const form = event.target.closest('form');
      const destination = form.querySelectorAll(`[data-semantic-key="${section}"]`)[Number(index)];
      const field = destination?.querySelector('input,select,textarea');
      // A long selected option can increase the toolbar height until the prompt returns.
      event.target.value = '';
      // DEFENSE: A draft edit can remove the selected row before the native change arrives.
      if (field) {
        const anchor = event.target.closest('[data-workflow-editor-anchor]');
        const port = anchor.closest('[data-surface-role="dialog-body"]');
        port.removeAttribute('data-workflow-editor-jump-space');
        const position = port.scrollTop + destination.getBoundingClientRect().top -
          port.getBoundingClientRect().top - anchor.offsetHeight - 8;
        // The last row also needs enough space below it to reach the toolbar.
        const extra = Math.ceil(position - (port.scrollHeight - port.clientHeight));
        if (extra > 0) {
          port.style.setProperty('--workflow-editor-jump-space', `${extra}px`);
          port.setAttribute('data-workflow-editor-jump-space', '');
        }
        port.scrollTo({ top: position, behavior: 'instant' });
        field.focus({ preventScroll: true });
      }
      return;
    }
    if (!event.target.matches('[data-workflow-target]')) return;
    const workspace = event.target.closest('[data-workflow-workspace]');
    open(workspace, event.target.value);
  });
  surface.addEventListener('click', event => {
    const workspace = event.target.closest('[data-workflow-workspace]');
    if (!workspace) {
      closeNodeName();
      return;
    }
    if (event.target.closest('[data-workflow-close-name]')) {
      if (expandedNode) closeNodeName(true);
      else closePreview(true);
      return;
    }
    const control = event.target.closest(formControlSelector);
    const summary = event.target.closest(nodeNameSelector) ??
      (!control && cardNameTarget(event.target, nodeNameSelector));
    if (summary) {
      event.preventDefault();
      if (expandedNode?.source === summary) closeNodeName(true);
      else if (summary.hasAttribute('data-workflow-overflow')) {
        closeNodeName();
        const panel = showName(workspace.querySelector('[data-workflow-node-detail]'), summary.textContent);
        const disclosure = summary.parentElement;
        expandedNode = { source: summary, disclosure, panel };
        disclosure.open = true;
        panel.focus({ preventScroll: true });
      }
      return;
    }
    if (event.target.closest('[data-workflow-node-detail]')) return;
    closeNodeName();
    if (workspace.dataset.workflowFrame === 'overview') {
      if (event.target.closest('[data-workflow-preview-detail]')) return;
      const nodeName = event.target.closest(previewNameSelector + overflowSelector) ??
        (!control && cardNameTarget(event.target, previewNameSelector));
      if (nodeName) {
        if (expandedPreview?.source === nodeName) {
          closePreview(true);
          return;
        }
        closePreview();
        const detail = showPreviewName(nodeName);
        const viewport = nodeName.closest(viewportSelector);
        const previousScroll = viewport.scrollTop;
        nodeName.setAttribute('aria-expanded', 'true');
        detail.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'instant' });
        expandedPreview = { viewport, source: nodeName, previousScroll, revealedScroll: viewport.scrollTop };
        detail.focus({ preventScroll: true });
        return;
      }
      const target = event.target.closest('[data-workflow-open]');
      const preview = event.target.closest('[data-workflow-tile]');
      if (target || preview) {
        event.preventDefault();
        open(workspace, target?.dataset.workflowOpen ?? preview.dataset.workflowTile);
        workspace.querySelector('[data-workflow-target]').focus({ preventScroll: true });
        return;
      }
    }
    const button = event.target.closest('[data-workflow-zoom]');
    if (!button) return;
    const direction = button.dataset.workflowZoom;
    if (direction === 'reading-actions') {
      const current = view(workspace.querySelector(viewportSelector));
      current.readingActions = !current.readingActions;
      showReadingActions(workspace, current);
    } else if (direction === 'list' || direction === 'diagram') {
      closeNodeName();
      view(workspace.querySelector(viewportSelector)).reading = direction === 'list';
      fit(workspace);
      const next = direction === 'list' ? 'diagram' : 'list';
      workspace.querySelector(`[data-workflow-zoom="${next}"]`).focus({ preventScroll: true });
    } else if (direction === 'actions') {
      view(workspace.querySelector(viewportSelector)).showActions = true;
      fit(workspace);
      workspace.querySelector('[data-workflow-actions] [data-semantic-key="edit-workflow"]:not([hidden])')?.focus({ preventScroll: true });
    } else if (direction === 'fit' || direction === 'all') {
      view(workspace.querySelector(viewportSelector)).showActions = false;
      fit(workspace, direction === 'all');
    }
    else {
      const viewport = workspace.querySelector(viewportSelector);
      if (workspace.dataset.workflowFrame === 'overview') {
        const current = view(viewport);
        current.thumbnailZoom = Math.min(maxThumbnailZoom, Math.max(minThumbnailZoom,
          current.thumbnailZoom * (direction === 'in' ? 1.25 : 0.8)));
        fit(workspace, true);
      } else zoomFromCenter(viewport, direction);
    }
  });
  function wheelZoom(event) {
    const viewport = event.currentTarget;
    if (event.defaultPrevented || event.ctrlKey || event.metaKey || !event.deltaY ||
        viewport.closest(scrollableFrame)) return;
    event.preventDefault();
    const box = viewport.getBoundingClientRect();
    const units = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? viewport.clientHeight : 1;
    zoom(viewport, view(viewport), Math.exp(-event.deltaY * units / 400), event.clientX - box.left, event.clientY - box.top);
  }
  surface.addEventListener('pointerdown', event => {
    const viewport = event.target.closest(viewportSelector);
    if (!viewport || viewport.closest(scrollableFrame) ||
      event.button !== 0 || event.target.closest(formControlSelector)) return;
    const nameTarget = cardNameTarget(event.target, nodeNameSelector);
    if (!nameTarget && event.target.closest('details')) return;
    const current = view(viewport);
    if (current.drag) return;
    const capture = nameTarget ? event.target : viewport;
    current.drag = { id: event.pointerId, capture, x: event.clientX, y: event.clientY,
      originX: current.x, originY: current.y, moving: false };
    capture.setPointerCapture(event.pointerId);
  });
  surface.addEventListener('pointermove', event => {
    const viewport = event.target.closest(viewportSelector);
    const current = views.get(viewport);
    const drag = current?.drag;
    if (drag?.id !== event.pointerId) return;
    const dx = event.clientX - drag.x;
    const dy = event.clientY - drag.y;
    if (!drag.moving) {
      if (Math.hypot(dx, dy) < panThreshold) return;
      drag.moving = true;
      // Keep a tap on the node. Once panning starts, the viewport receives the release and click.
      if (drag.capture !== viewport) {
        drag.capture = viewport;
        viewport.setPointerCapture(event.pointerId);
      }
      viewport.setAttribute('data-panning', '');
    }
    current.x = drag.originX + dx;
    current.y = drag.originY + dy;
    current.fitted = false;
    place(viewport, current);
  });
  surface.addEventListener('lostpointercapture', event => {
    const viewport = event.target.closest(viewportSelector);
    const current = views.get(viewport);
    if (current?.drag?.id !== event.pointerId || current.drag.capture !== event.target) return;
    current.drag = null;
    viewport.removeAttribute('data-panning');
  });
  surface.addEventListener('keydown', event => {
    if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || event.ctrlKey ||
        event.metaKey || event.altKey || !event.target.closest('[data-workflow-workspace]')) return;
    if (event.key === 'Escape') {
      if (expandedPreview || expandedNode) {
        if (expandedNode) closeNodeName(true);
        else closePreview(true);
        event.preventDefault();
        return;
      }
    }
    const viewport = event.target;
    if (!viewport.matches(viewportSelector)) return;
    if (viewport.closest(scrollableFrame)) return;
    const direction = { ArrowLeft: [70, 0], ArrowRight: [-70, 0], ArrowUp: [0, 70], ArrowDown: [0, -70] }[event.key];
    if (direction) {
      const current = view(viewport);
      current.x += direction[0];
      current.y += direction[1];
      current.fitted = false;
      place(viewport, current);
    } else if (event.key === '+' || event.key === '=') zoomFromCenter(viewport, 'in');
    else if (event.key === '-') zoomFromCenter(viewport, 'out');
    else if (event.key === '0') fit(viewport.closest('[data-workflow-workspace]'));
    else return;
    event.preventDefault();
  });
  surface.addEventListener('focusin', event => {
    const viewport = event.target.closest(viewportSelector);
    if (!viewport || viewport.closest(scrollableFrame) ||
      event.target === viewport || event.target === expandedNode?.source ||
      !event.target.matches(':focus-visible')) return;
    const bounds = viewport.getBoundingClientRect();
    const target = event.target.getBoundingClientRect();
    const adjustment = (start, end, first, last) =>
      first < start + inset ? start + inset - first : last > end - inset ? end - inset - last : 0;
    const x = adjustment(bounds.left, bounds.right, target.left, target.right);
    const y = adjustment(bounds.top, bounds.bottom, target.top, target.bottom);
    if (!x && !y) return;
    const current = view(viewport);
    current.x += x;
    current.y += y;
    current.fitted = false;
    place(viewport, current);
  });

  return () => {
    const workspace = surface.querySelector('[data-workflow-workspace]');
    // A page publication reconciles the detail's children before restoring the physical view.
    if (expandedPreview) {
      if (expandedPreview.source.isConnected) showPreviewName(expandedPreview.source);
      else expandedPreview = undefined;
    }
    if (expandedNode) {
      const { source, panel } = expandedNode;
      if (source.isConnected && panel.isConnected) showName(panel, source.textContent);
      else closeNodeName();
    }
    const viewport = workspace?.querySelector(viewportSelector);
    if (viewport !== observedViewport) {
      if (observedViewport) {
        viewportObserver.unobserve(observedViewport);
        observedViewport.removeEventListener('wheel', wheelZoom);
      }
      if (viewport) {
        viewportObserver.observe(viewport);
        viewport.addEventListener('wheel', wheelZoom, { passive: false });
      }
      observedViewport = viewport;
    }
    const nextLabels = new Set(workspace?.querySelectorAll(
      `${nodeNameSelector}, [data-workflow-preview-text]`) ?? []);
    for (const label of labels) if (!nextLabels.has(label)) labelObserver.unobserve(label);
    for (const label of nextLabels) {
      wrapWorkflowName(label);
      if (!labels.has(label)) labelObserver.observe(label);
    }
    labels = nextLabels;
    if (!workspace) return;
    const picker = workspace.querySelector('[data-workflow-target]');
    const current = view(viewport);
    if (Array.from(picker.options).some(option => option.value === current.target)) {
      if (picker.value !== current.target) picker.value = current.target;
      select(workspace, current.target);
      workspace.dataset.workflowFrame = current.frame;
      if (current.fitted) fit(workspace, current.frame === 'overview');
    } else {
      select(workspace, picker.value);
      fit(workspace);
    }
  };
}

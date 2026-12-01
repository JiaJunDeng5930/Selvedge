import { chineseWordBreaks } from './chinese-word-breaks.mjs';

const dateFormat = new Intl.DateTimeFormat('zh-CN', {
  month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
});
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
  if (target.childElementCount) return;
  // Preserve the product term and parenthetical phrases when ICU separates them.
  const nodes = chineseWordBreaks(target.ownerDocument, target.textContent, /(工作流|（[^（）]+）|\([^()]+\))/u);
  if (nodes.length) target.replaceChildren(...nodes);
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
  const largeType = () => parseFloat(getComputedStyle(document.documentElement).fontSize) >= 24;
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
      if (workspace) layout(workspace, target, view(target));
    }
  });

  function view(viewport) {
    let current = views.get(viewport);
    if (!current) {
      current = {
        x: inset, y: inset, scale: 1, target: '', drag: null, frame: null, fitted: true,
        selectedFrame: largeType() ? 'reading' : 'diagram', readingActions: false, diagramActions: false,
        scroll: { overview: 0, reading: 0 }, thumbnailZoom: defaultThumbnailZoom,
      };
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

  function layoutOverview(viewport, current) {
    const zoomRatio = current.thumbnailZoom / defaultThumbnailZoom;
    const compact = viewport.clientWidth <= 450;
    const tablet = viewport.clientWidth >= 550 && viewport.clientWidth <= 820;
    viewport.style.setProperty('--workflow-thumbnail-column', `${19.5 * zoomRatio}rem`);
    for (const tile of viewport.querySelectorAll('[data-workflow-tile]')) {
      const graph = tile.querySelector('[data-workflow-preview-body]').firstElementChild;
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

  function fitDiagram(viewport, current) {
    const group = viewport.querySelector(`[data-semantic-key="${CSS.escape(current.target)}"]`);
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
  }

  function layout(workspace, viewport, current) {
    const overview = current.frame === 'overview';
    workspace.dataset.workflowFrame = overview ? 'overview' : 'selected';
    workspace.toggleAttribute('data-workflow-reading', current.frame === 'reading');
    showReadingActions(workspace, current);
    const focusedCanvas = current.frame === 'diagram' && largeType();
    workspace.toggleAttribute('data-workflow-focused-canvas', focusedCanvas);
    showDiagramActions(workspace, current, focusedCanvas && current.diagramActions);
    if (overview) layoutOverview(viewport, current);
    if (current.frame === 'diagram') {
      if (current.fitted) fitDiagram(viewport, current);
      place(viewport, current);
    }
    showZoomLimits(workspace, current);
  }

  function showFrame(workspace, viewport, current, frame) {
    const previous = current.frame;
    if (previous !== frame) {
      if (previous in current.scroll) current.scroll[previous] = viewport.scrollTop;
      closePreview();
      closeNodeName();
      current.frame = frame;
      if (frame !== 'overview') current.selectedFrame = frame;
    }
    layout(workspace, viewport, current);
    if (previous !== frame && frame in current.scroll) viewport.scrollTop = current.scroll[frame];
  }
  function showDiagramActions(workspace, current, expanded, returnFocus = false) {
    const button = workspace.querySelector('[data-workflow-zoom="actions"]');
    current.diagramActions = expanded;
    workspace.toggleAttribute('data-workflow-diagram-actions', expanded);
    button.setAttribute('aria-expanded', String(expanded));
    if (returnFocus) button.focus({ preventScroll: true });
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
    const viewport = workspace.querySelector(viewportSelector);
    const current = view(viewport);
    if (target !== current.target) {
      current.fitted = true;
      current.scroll.reading = 0;
      if (current.frame === 'reading') viewport.scrollTop = 0;
    }
    workspace.querySelector('[data-workflow-target]').value = target;
    select(workspace, target);
    showFrame(workspace, viewport, current, current.selectedFrame);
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
    const jumpToConnections = event.target.closest('[data-workflow-show-connections]');
    if (jumpToConnections) {
      const add = jumpToConnections.closest('form').querySelector('[data-semantic-key="add-connection"]');
      add.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'instant' });
      add.focus({ preventScroll: true });
      return;
    }
    const workspace = event.target.closest('[data-workflow-workspace]');
    const openActions = surface.querySelector('[data-workflow-diagram-actions]');
    if (openActions && !event.composedPath().some(node => node instanceof Element &&
      node.matches('[data-workflow-actions], [data-workflow-zoom="actions"], dialog'))) {
      showDiagramActions(openActions, view(openActions.querySelector(viewportSelector)), false);
    }
    if (!workspace) {
      closeNodeName();
      return;
    }
    const relationship = event.target.closest('[data-workflow-relationship-link]');
    if (relationship) {
      const list = relationship.closest('[data-semantic-key="workflow-relationships"]');
      const target = CSS.escape(relationship.dataset.workflowRelationshipLink);
      const destination = list.querySelector(`[data-workflow-relationship-node="${target}"]`);
      // DEFENSE: The relationship's workflow can be replaced by a new publication.
      if (destination) {
        destination.scrollIntoView({ block: 'start', inline: 'nearest', behavior: 'instant' });
        destination.focus({ preventScroll: true });
      }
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
    const viewport = workspace.querySelector(viewportSelector);
    const current = view(viewport);
    if (direction === 'reading-actions') {
      current.readingActions = !current.readingActions;
      showReadingActions(workspace, current);
    } else if (direction === 'list' || direction === 'diagram') {
      showFrame(workspace, viewport, current, direction === 'list' ? 'reading' : 'diagram');
      const next = direction === 'list' ? 'diagram' : 'list';
      workspace.querySelector(`[data-workflow-zoom="${next}"]`).focus({ preventScroll: true });
    } else if (direction === 'actions') {
      const expanded = !current.diagramActions;
      showDiagramActions(workspace, current, expanded, !expanded);
      if (expanded) workspace.querySelector(
        '[data-workflow-actions] [data-semantic-key^="workflow/"]:not([hidden]) > button:not([disabled])')
        ?.focus({ preventScroll: true });
    } else if (direction === 'fit') {
      current.fitted = true;
      showFrame(workspace, viewport, current, current.selectedFrame);
    } else if (direction === 'all') {
      showFrame(workspace, viewport, current, 'overview');
    } else if (current.frame === 'overview') {
      current.thumbnailZoom = Math.min(maxThumbnailZoom, Math.max(minThumbnailZoom,
        current.thumbnailZoom * (direction === 'in' ? 1.25 : 0.8)));
      layout(workspace, viewport, current);
    } else zoomFromCenter(viewport, direction);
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
    const workspace = event.target.closest('[data-workflow-workspace]');
    if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || event.ctrlKey ||
        event.metaKey || event.altKey || !workspace) return;
    if (event.key === 'Escape') {
      if (expandedPreview || expandedNode) {
        if (expandedNode) closeNodeName(true);
        else closePreview(true);
        event.preventDefault();
        return;
      }
      if (workspace.hasAttribute('data-workflow-diagram-actions')) {
        showDiagramActions(workspace, view(workspace.querySelector(viewportSelector)), false, true);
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
    else if (event.key === '0') {
      const current = view(viewport);
      current.fitted = true;
      layout(viewport.closest('[data-workflow-workspace]'), viewport, current);
    }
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
      layout(workspace, viewport, current);
    } else {
      open(workspace, picker.value);
    }
  };
}

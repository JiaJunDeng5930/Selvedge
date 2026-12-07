import { naturalKey, safeInteger } from './json-tokens.mjs';

export const browserSequenceHeader = 'x-selvedge-browser-sequence';
export const browserRequestHeader = 'x-selvedge-browser-request-id';
export const browserOutlineHeader = 'x-selvedge-browser-outline';
export const browserHistoryTasksHeader = 'x-selvedge-browser-history-tasks';

// Published identities are admitted as unsigned 32-bit integers. The browser
// and Journal install the same immutable index, with four bits per level.
const lastTaskLevel = 7;
const taskSlot = (id, level) => (id >>> (4 * level)) & 15;

function writeTaskSlot(slots, level, id, row, copy) {
  const position = taskSlot(id, level);
  const next = copy ? slots.slice() : slots;
  while (next.length <= position) next.push(null);
  next[position] = level === 0 ? row : writeTaskSlot(next[position] ?? [], level - 1, id, row, copy);
  return next;
}

function indexRows(rows, identity) {
  if (!Array.isArray(rows)) return rows;
  const slots = [];
  for (const row of rows) writeTaskSlot(slots, lastTaskLevel, safeInteger(identity(row)), row, false);
  return { slots };
}

function indexSharedCollections(program) {
  const board = program.board;
  const cardSave = program.card_save_facts;
  const boardCards = indexRows(board.cards, row => row.id);
  const cardFacts = indexRows(cardSave.cards, row => row[0]);
  const { projects: publishedProjects, ...facts } = cardSave;
  return {
    ...program,
    projects: indexRows(program.projects, row => row.id),
    workflow_instances: indexRows(program.workflow_instances, row => row.instance_id),
    workflows: indexRows(program.workflows, row => row.workflow_id),
    works: indexRows(program.works, row => row.work_id),
    compaction: { ...program.compaction, tasks: indexRows(program.compaction.tasks, row => row.task_id) },
    board: board.cards === boardCards ? board : { ...board, cards: boardCards },
    card_save_facts: publishedProjects === undefined && cardSave.cards === cardFacts
      ? cardSave : { ...facts, cards: cardFacts },
  };
}

export function indexProgram(program) {
  return { ...indexSharedCollections(program), tasks: indexRows(program.tasks, row => row.id) };
}

export function programTask(tasks, id) {
  let slot = tasks.slots;
  for (let level = lastTaskLevel; level >= 0 && slot != null; level--)
    slot = slot[taskSlot(id, level)];
  return slot ?? undefined;
}

export function replaceProgramTask(program, id, row) {
  return { ...program, tasks: { slots: writeTaskSlot(program.tasks.slots, lastTaskLevel, id, row, true) } };
}

function collectRows(rows) {
  const values = [];
  function collect(slots, level) {
    for (const slot of slots) {
      if (slot === null) continue;
      if (level === 0) values.push(slot);
      else collect(slot, level - 1);
    }
  }
  collect(rows.slots, lastTaskLevel);
  return values;
}

const publishedValues = new WeakMap();

function publishValue(source, project = collectRows) {
  let value = publishedValues.get(source);
  if (value === undefined) {
    value = project(source);
    publishedValues.set(source, value);
  }
  return value;
}

function publishProjects(index) {
  const projects = collectRows(index).sort(projectOrder);
  return { rows: projects, identities: projectIdentities(projects) };
}

export function workflowInstanceRows(program) {
  return publishValue(program.workflow_instances);
}

export function programObservation(program) {
  const projects = publishValue(program.projects, publishProjects);
  return {
    ...program, projects: projects.rows,
    workflow_instances: workflowInstanceRows(program),
    workflows: publishValue(program.workflows),
    works: publishValue(program.works),
    board: publishValue(program.board, board => ({ ...board, cards: publishValue(board.cards) })),
    card_save_facts: { ...program.card_save_facts, cards: publishValue(program.card_save_facts.cards),
      projects: projects.identities },
  };
}

export function browserSnapshotProgram(program) {
  return { ...programObservation(program), tasks: publishValue(program.tasks),
    compaction: { ...program.compaction, tasks: publishValue(program.compaction.tasks) } };
}

export function installBrowserHistory(task, history) {
  const { history: previous, history_pending, ...facts } = task;
  if (history === undefined) return { ...facts, history_pending: true };
  const pending = history.length !== safeInteger(task.cursor) || (history.length !== 0 && task.tools === undefined);
  return pending ? { ...facts, history, history_pending: true } : { ...facts, history };
}

export function browserOutline(program) {
  const snapshot = browserSnapshotProgram(program);
  return { ...snapshot, tasks: snapshot.tasks.map(task => {
    // The browser reads execution details from current settings and the
    // selected conversation's transcript. Retained provider context stays in
    // the complete program snapshot used by other clients.
    const { history, tools, context, ...outline } = task;
    return history.length ? { ...outline, history_pending: true } : { ...outline, history };
  }) };
}

export function retainBrowserHistory(program, previous) {
  return indexProgram({ ...program, tasks: program.tasks.map(task => {
    const prior = programTask(previous.tasks, safeInteger(task.id));
    const facts = prior?.tools === undefined ? task : { tools: prior.tools, ...task };
    return installBrowserHistory(facts, task.history ?? prior?.history);
  }) });
}

export function browserOutlineUpdate(update, tasks) {
  const rows = update.tasks.map(row => {
    const { context, ...value } = row.value;
    if (tasks.has(String(row.id)) || (!row.appended.length && value.tools === undefined))
      return { ...row, value };
    const { tools, ...outline } = value;
    return { ...row, value: outline, appended: [] };
  });
  return { ...update, tasks: rows };
}

function mergeRows({ slots }, updates, value) {
  for (const edit of updates)
    slots = writeTaskSlot(slots, lastTaskLevel, edit.id, edit.value === null ? null : value(edit.value), true);
  return { slots };
}

function projectOrder(left, right) {
  const leftOrder = BigInt(naturalKey(left.sort_order));
  const rightOrder = BigInt(naturalKey(right.sort_order));
  return leftOrder === rightOrder ? safeInteger(left.id) - safeInteger(right.id) : leftOrder > rightOrder ? -1 : 1;
}

function projectIdentities(projects) {
  return projects.map(project => project.id).sort((left, right) => safeInteger(left) - safeInteger(right));
}

/** Apply observations produced by the native publication functions. */
export function applyProgramUpdates(program, updates) {
  let slots = program.tasks.slots;
  if (!updates.length) return program;
  let shared = { ...program };
  for (const update of updates) {
    const { board, compaction, card_save_facts: cardSave, ...fields } = update.shared;
    Object.assign(shared, fields);
    if (board) shared.board = { ...shared.board, ...board };
    if (compaction) shared.compaction = { ...shared.compaction, ...compaction };
    if (update.compactionTasks?.length)
      shared.compaction = { ...shared.compaction, tasks: mergeRows(shared.compaction.tasks,
        update.compactionTasks, value => value) };
    if (cardSave) shared.card_save_facts = { ...shared.card_save_facts, ...cardSave };
    if (update.projects?.length) shared.projects = mergeRows(shared.projects, update.projects, value => value);
    if (update.cards?.length) {
      shared.board = { ...shared.board,
        cards: mergeRows(shared.board.cards, update.cards, value => value.card) };
      shared.card_save_facts = { ...shared.card_save_facts,
        cards: mergeRows(shared.card_save_facts.cards, update.cards, value => value.facts) };
    }
    if (update.works?.length) shared.works = mergeRows(shared.works, update.works, value => value);
    if (update.workflowDefinitions?.length) {
      shared.workflows = mergeRows(shared.workflows, update.workflowDefinitions, value => value);
    }
    if (update.workflowInstances?.length) {
      shared.workflow_instances = mergeRows(shared.workflow_instances, update.workflowInstances, value => value);
    }
    for (const row of update.tasks) {
      const id = safeInteger(row.id);
      const prior = programTask({ slots }, id);
      const previous = prior?.history;
      const prefix = previous ?? [];
      const data = { ...prior, ...row.value };
      const start = safeInteger(data.cursor) - row.appended.length;
      const history = prefix.length === start ? (row.appended.length ? prefix.concat(row.appended) : prefix) : previous;
      const observed = installBrowserHistory({ ...data, fork: { ...prior?.fork, ...data.fork } }, history);
      slots = writeTaskSlot(slots, lastTaskLevel, id, observed, true);
    }
    for (const row of update.references) {
      const id = safeInteger(row.id);
      slots = writeTaskSlot(slots, lastTaskLevel, id, { ...programTask({ slots }, id), ...row.value }, true);
    }
  }
  shared.tasks = slots === program.tasks.slots ? program.tasks : { slots };
  return shared;
}

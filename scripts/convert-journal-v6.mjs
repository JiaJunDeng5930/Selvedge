import path from 'node:path';
import { access } from 'node:fs/promises';
import { DatabaseSync } from 'node:sqlite';
import { Kernel } from '../host/kernel.mjs';
import { readState, remoteReceiptsSchema, stateEntitiesSchema, stateSchemaVersion, taskHistoryPrefixesSchema, withJournalOwnership } from '../host/journal.mjs';
import { persistenceSchema } from '../.build/kernel-model.mjs';
import { workDefinitions, workflowDefinitions, workOwners, compaction, remote, graphs } from '../.build/state-conversion.mjs';

const sourceSchema = '0fbe071cc9113fd119d2577078ec215e9acd5d1a12cc314a08f474d079d58a9a';
const compactionSection = 2;
const graphSection = 3;
const remoteSection = 4;
const ownerSection = 7;
const workflowSection = 11;
const workSection = 12;

function sourceSections(database) {
  const version = database.prepare('PRAGMA user_version').get().user_version;
  const metadata = database.prepare('SELECT schema FROM state WHERE id = 1').get();
  // DEFENSE: A different store or a store that completed conversion is not a v6 source.
  if (version !== 6 || metadata?.schema !== sourceSchema) throw new Error('The journal does not use the supported v6 source schema');
  const sections = database.prepare('SELECT id, data FROM state_sections ORDER BY id').all();
  // DEFENSE: Missing, extra or shifted sections are not this source format.
  if (sections.length !== 18 || sections.some(({ id }, index) => id !== index)) {
    throw new Error('The v6 state sections do not match the source schema');
  }
  return sections.map(({ data }) => Buffer.from(data).toString('latin1'));
}

function recordsFromSections(sections) {
  const works = workDefinitions(sections[workSection]);
  const workflows = workflowDefinitions(sections[workflowSection]);
  const owners = workOwners(sections[ownerSection]);
  const maintenance = compaction(sections[compactionSection]);
  const remoteState = remote(sections[remoteSection]);
  const graphState = graphs(sections[graphSection]);
  // DEFENSE: A claimed source format can still contain an invalid stored row.
  if (works === null || workflows === null || owners === null || maintenance === null ||
      remoteState === null || graphState === null)
    throw new Error('Invalid v6 Work, Workflow, compaction, Remote or Task Graph records');
  return { works, workflows, owners, maintenance, remoteState, graphState };
}

export async function convertJournal(filename) {
  await access(filename);
  return withJournalOwnership(filename, async () => {
    const database = new DatabaseSync(filename, { timeout: 1000 });
    try {
      database.exec('PRAGMA foreign_keys=ON; PRAGMA synchronous=FULL; BEGIN IMMEDIATE');
      const sections = sourceSections(database);
      const { works, workflows, owners, maintenance, remoteState, graphState } = recordsFromSections(sections);
      sections[graphSection] = graphState;
      database.exec('ALTER TABLE state_entities RENAME TO state_entities_v6');
      database.exec(stateEntitiesSchema);
      database.exec('INSERT INTO state_entities SELECT kind, id, data FROM state_entities_v6');
      const insert = database.prepare('INSERT INTO state_entities VALUES (?, ?, ?)');
      works.forEach((data, id) => insert.run(3, id, Buffer.from(data, 'latin1')));
      workflows.forEach((data, id) => insert.run(4, id, Buffer.from(data, 'latin1')));
      const taskExists = database.prepare('SELECT 1 FROM tasks WHERE id = ?');
      for (const { id, owner, data } of owners) {
        const taskId = Number(id);
        const workId = Number(owner);
        // DEFENSE: A previously edited journal may contain an invalid explicit owner reference.
        if (!Number.isSafeInteger(taskId) || taskId < 0 || !taskExists.get(taskId) ||
            !Number.isSafeInteger(workId) || workId < 0 || workId >= works.length) {
          throw new Error('Invalid v6 Work ownership');
        }
        insert.run(5, taskId, Buffer.from(data, 'latin1'));
      }
      for (const { id, data } of maintenance.entries) {
        const taskId = Number(id);
        // DEFENSE: A previously edited journal may contain a compaction record without its Task.
        if (!Number.isSafeInteger(taskId) || taskId < 0 || !taskExists.get(taskId))
          throw new Error('Invalid v6 compaction owner');
        insert.run(6, taskId, Buffer.from(data, 'latin1'));
      }
      database.exec(remoteReceiptsSchema);
      database.exec(taskHistoryPrefixesSchema);
      const insertReceipt = database.prepare('INSERT INTO remote_receipts (key, data) VALUES (?, ?)');
      for (const { key, data } of remoteState.receipts.toReversed())
        insertReceipt.run(Buffer.from(key, 'latin1'), Buffer.from(data, 'latin1'));
      database.exec('DROP TABLE state_entities_v6; DELETE FROM state_sections');
      const restoreSection = database.prepare('INSERT INTO state_sections VALUES (?, ?)');
      sections.filter((_, index) => index !== compactionSection && index !== remoteSection && index !== ownerSection &&
          index !== workflowSection && index !== workSection)
        .concat(remoteState.controls, maintenance.controls)
        .forEach((data, id) => restoreSection.run(id, Buffer.from(data, 'latin1')));
      database.prepare('UPDATE state SET schema = ? WHERE id = 1').run(persistenceSchema);
      database.exec(`PRAGMA user_version = ${stateSchemaVersion}`);
      const validator = new Kernel();
      try { await validator.validateState(readState(database)); }
      finally { await validator.close(); }
      database.exec('COMMIT');
      return { workDefinitions: works.length, workflowDefinitions: workflows.length, workOwners: owners.length };
    } finally {
      // DEFENSE: A bad source row or a failed validation cannot leave half-converted data.
      try { if (database.isTransaction) database.exec('ROLLBACK'); }
      finally { database.close(); }
    }
  });
}

if (import.meta.main) {
  const [option, home, ...extra] = process.argv.slice(2);
  if (option !== '--home' || !home || extra.length) throw new Error('Usage: bun scripts/convert-journal-v6.mjs --home <state-directory>');
  console.log(await convertJournal(path.resolve(home, 'journal.sqlite')));
}

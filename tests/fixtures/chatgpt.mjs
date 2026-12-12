import path from 'node:path';
import { readFile } from 'node:fs/promises';
import { writeAtomic } from '../../host/files.mjs';
import { home } from '../support.mjs';
import { startChatgptPeer } from './chatgpt-peer.mjs';

export async function chatgptFixture(t) {
  const directory = await home(t);
  const { close, ...peer } = await startChatgptPeer();
  t.after(close);
  return { directory, ...peer,
    async seedExpiredCredential() {
      const filename = path.join(directory, peer.profile.auth_file);
      const credential = JSON.parse(await readFile(filename, 'utf8'));
      await writeAtomic(filename, { ...credential, expires_at: new Date(0).toISOString() });
    },
  };
}

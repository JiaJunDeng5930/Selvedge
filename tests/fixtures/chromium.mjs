import { constants } from 'node:fs';
import { access } from 'node:fs/promises';
import { delimiter, resolve } from 'node:path';
import { chromium } from 'playwright-core';

export async function resolveChromiumExecutable() {
  const requested = process.env.SELVEDGE_CHROMIUM_EXECUTABLE_PATH;
  if (requested) {
    const executable = resolve(requested);
    await access(executable, constants.X_OK);
    return executable;
  }
  // Playwright's default headless launch on macOS uses its pinned Headless Shell.
  if (process.platform === 'darwin') return undefined;
  const directories = [...new Set([...(process.env.PATH ?? '').split(delimiter).filter(Boolean), '/usr/bin'])];
  for (const name of ['chromium', 'chromium-browser', 'google-chrome', 'google-chrome-stable']) {
    for (const directory of directories) {
      const executable = resolve(directory, name);
      try {
        await access(executable, constants.X_OK);
        return executable;
      } catch (error) {
        // DEFENSE: A PATH entry can be missing, inaccessible, or not a directory.
        if (!['ENOENT', 'EACCES', 'ENOTDIR'].includes(error.code)) throw error;
      }
    }
  }
  throw new Error('Browser acceptance requires Chromium. Install it or set SELVEDGE_CHROMIUM_EXECUTABLE_PATH.');
}

let launchFailure;

async function launchOptions() {
  return { executablePath: await resolveChromiumExecutable(), headless: true };
}

export async function startChromiumServer() {
  return chromium.launchServer({ ...await launchOptions(), host: '127.0.0.1' });
}

export async function launchChromium(endpoint = process.env.SELVEDGE_TEST_BROWSER_ENDPOINT) {
  if (endpoint) return chromium.connect(endpoint);
  // DEFENSE: Direct Bun runs can continue after a crashing executable fails the first test.
  if (launchFailure) throw launchFailure;
  try {
    return await chromium.launch(await launchOptions());
  } catch (error) {
    launchFailure = error;
    throw error;
  }
}

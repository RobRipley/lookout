import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';
import { parseIcpJson, candidText } from './publisher.mjs';
import { readTaskIds } from '../src/taskLookup.js';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const [id, identity] = process.argv.slice(2);
if (!id?.trim() || !identity || process.argv.length !== 4) {
  console.error('Usage: node scripts/find-task.mjs TASK-ID AUTHORIZED-ICP-IDENTITY');
  process.exit(2);
}
const lookup = id.trim().toLowerCase();
function query(method, ...args) {
  const result = execFileSync('icp', [
    'canister', 'call', 'backend', method, '(' + args.map(candidText).join(', ') + ')',
    '-e', 'ic', '--identity', identity, '--query', '--json'
  ], { cwd: root, encoding: 'utf8', maxBuffer: 8 * 1024 * 1024, stdio: ['ignore','pipe','pipe'] });
  return parseIcpJson(result, method);
}
async function find() {
  const matches = [];
  for (const board of query('listBoards')) {
    const { projectId, title, cards } = board.data;
    const ids = await readTaskIds({listTaskIds: (...args) => query('listTaskIds', ...args)}, projectId, () => false);
    const candidates = [...ids].filter(([source, permanent]) => [source, permanent].some(value => value.toLowerCase() === lookup));
    if (!candidates.length) continue;
    const archives = new Map();
    for (let offset = 0; ; offset += 5) {
      const page = query('listArchives', projectId, offset, 5);
      for (const row of page) archives.set(row.cardId, row);
      if (page.length < 5) break;
    }
    for (const [sourceId, taskId] of candidates) {
      const entry = archives.get(sourceId);
      const card = entry?.card ?? cards.find(card => card.id === sourceId);
      if (card) matches.push({ taskId, sourceId, projectId, board: title, archived: Boolean(entry), sourceRevision: entry?.sourceRevision ?? board.data.sourceRevision, boardPublishedAt: new Date(Number(board.publishedAt / 1000000n)).toISOString(), card });
    }
  }
  return matches;
}
try {
  const matches = await find();
  if (matches.length) console.log(JSON.stringify(matches, null, 2));
  else { console.error('No active or archived card matches this ID on the boards visible to this identity.'); process.exitCode = 1; }
} catch (error) {
  console.error('Lookout lookup failed:', String(error.stderr || error.message).trim().slice(0,1200));
  process.exitCode = 2;
}

import assert from 'node:assert/strict';
import test from 'node:test';
import { indexWorkspaceCards, readTaskIds } from '../src/taskLookup.js';

test('workspace lookup distinguishes duplicated source IDs and opens the archived snapshot once', () => {
  const board = projectId => ({ data: { projectId, title: projectId, cards: [{ id: 'SRC-1' }] } });
  const archivedCard = { id: 'SRC-1', title: 'Archived version' };
  const ids = new Map([['alpha', new Map([['SRC-1', 'P-A-GEN-1']])], ['beta', new Map([['SRC-1', 'P-B-GEN-1']])]]);
  const index = indexWorkspaceCards([board('alpha'), board('beta')], [{ projectId: 'alpha', cardId: archivedCard.id, card: archivedCard }], ids);
  assert.deepEqual(index.get('src-1').map(x => x.projectId), ['alpha', 'beta']);
  assert.equal(index.get('p-a-gen-1')[0].card, archivedCard);
  assert.equal(index.get('p-a-gen-1')[0].archived, true);
  assert.equal(index.get('p-b-gen-1')[0].archived, false);
});

test('ID lookup includes entries beyond the first full page', async () => {
  const entries = Array.from({ length: 501 }, (_, i) => ({ cardId: String(i), taskId: 'P-A-GEN-' + (i + 1) }));
  const actor = { listTaskIds: async (_project, offset, limit) => entries.slice(Number(offset), Number(offset + limit)) };
  const ids = await readTaskIds(actor, 'alpha', () => false);
  assert.equal(ids.size, 501);
  assert.equal(ids.get('500'), 'P-A-GEN-501');
});

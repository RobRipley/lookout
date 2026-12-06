export async function readTaskIds(actor, projectId, stale) {
  const ids = new Map();
  const limit = 500n;
  for (let offset = 0n; ; offset += limit) {
    const page = await actor.listTaskIds(projectId, offset, limit);
    if (stale()) return ids;
    for (const { cardId, taskId } of page) ids.set(cardId, taskId);
    if (page.length < Number(limit)) return ids;
  }
}

// An archived snapshot can outlive its source card. Prefer the snapshot shown in
// the archive view when both it and the current board contain the same card.
export function indexWorkspaceCards(boards, archives, idsByProject) {
  const index = new Map();
  const archived = new Map();
  for (const entry of archives) {
    if (!archived.has(entry.projectId)) archived.set(entry.projectId, new Map());
    archived.get(entry.projectId).set(entry.cardId, entry.card);
  }
  for (const { data } of boards) {
    const history = archived.get(data.projectId);
    const add = (card, isArchived) => {
      const taskId = idsByProject.get(data.projectId)?.get(card.id);
      const result = { projectId: data.projectId, boardTitle: data.title, card, taskId, archived: isArchived };
      for (const key of new Set([taskId, card.id].filter(Boolean).map(id => id.trim().toLowerCase()))) {
        if (!index.has(key)) index.set(key, []);
        index.get(key).push(result);
      }
    };
    for (const card of data.cards) if (!history?.has(card.id)) add(card, false);
    for (const card of history?.values() || []) add(card, true);
  }
  return index;
}

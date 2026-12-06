import React, { useEffect, useRef, useState } from 'react';
import { Check, Copy, Search, X } from 'lucide-react';

export function TaskIdentity({ id, sourceId }) {
  const [feedback, setFeedback] = useState('');
  const timeout = useRef(null);
  useEffect(() => () => clearTimeout(timeout.current), []);
  if (!id) return <span className="card-id">{sourceId}</span>;
  async function copy(event) {
    event.stopPropagation();
    clearTimeout(timeout.current);
    try {
      await navigator.clipboard.writeText(id);
      setFeedback('Copied');
    } catch {
      setFeedback('Select the ID to copy');
    }
    timeout.current = setTimeout(() => setFeedback(''), 2500);
  }
  return <span className="task-id-group">
    <button type="button" className="card-id task-id-copy" onClick={copy} title={`Copy ${id}`} aria-label={`Copy task ID ${id}`}>
      {id}{feedback === 'Copied' ? <Check size={12}/> : <Copy size={12}/>}
    </button>
    <span className="copy-feedback" role="status">{feedback}</span>
  </span>;
}

export function TaskSearch({ index, query, setQuery, open, globalOnly = false }) {
  const [focused, setFocused] = useState(false);
  const input = useRef(null);
  const firstResult = useRef(null);
  const matches = index.get(query.trim().toLowerCase()) || [];
  const expanded = focused && Boolean(query.trim()) && (matches.length > 0 || globalOnly);
  const openResult = match => {
    setFocused(false);
    open(match, input.current);
  };
  return <div className="search task-search" role="search" onBlur={e => {
    if (!e.currentTarget.contains(e.relatedTarget)) setFocused(false);
  }} onKeyDown={e => {
    if (e.key === 'Escape' && expanded) {
      e.stopPropagation(); input.current?.focus(); setFocused(false);
    }
  }}>
    <Search size={18}/><input ref={input} aria-label={globalOnly ? 'Find task by ID across boards' : 'Search tasks or find an ID across boards'}
      value={query} onFocus={() => setFocused(true)} onChange={e => { setQuery(e.target.value); setFocused(true); }}
      onKeyDown={e => {
        if (e.key === 'Enter' && matches.length === 1) { e.preventDefault(); openResult(matches[0]); }
        else if ((e.key === 'Enter' || e.key === 'ArrowDown') && matches.length) { e.preventDefault(); firstResult.current?.focus(); }
      }} placeholder={globalOnly ? 'Find task by ID…' : 'Search tasks or paste an ID…'}/>
    {query && <button aria-label="Clear search" onClick={() => { setQuery(''); input.current?.focus(); }}><X size={15}/></button>}
    {expanded && <div className="task-matches"><div className="task-matches-heading">{matches.length ? 'Matching IDs across boards' : 'No matching task ID'}</div>
      {matches.map((match, i) => <button type="button" key={JSON.stringify([match.projectId, match.card.id])} ref={i === 0 ? firstResult : undefined}
        onClick={() => openResult(match)}><strong>{match.taskId || match.card.id}</strong> {match.card.title}
        <small>{match.boardTitle}{match.archived && ' · Archived'}</small></button>)}
    </div>}
  </div>;
}

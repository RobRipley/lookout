import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Copy, RefreshCw } from 'lucide-react';
import { formatUnits, parseUnits } from './treasuryUnits.mjs';

const tcycles = amount => formatUnits(amount, 12);
const icp = amount => formatUnits(amount, 8);
const timestamp = ns => new Date(Number(ns / 1_000_000n)).toLocaleString();

function CanisterRule({ name, canisterId, rule, sample, last, canSpend, busy, submit }) {
  const [threshold, setThreshold] = useState(rule ? rule.threshold : '');
  const [amount, setAmount] = useState(rule ? rule.amount : '');
  const [enabled, setEnabled] = useState(rule?.enabled ?? false);
  const min = parseUnits(threshold, 12);
  const refill = parseUnits(amount, 12);
  const valid = min > 0n && min <= 100_000_000_000_000n && refill > 0n && refill <= 10_000_000_000_000n;
  const changed = !rule || min !== parseUnits(rule.threshold, 12) || refill !== parseUnits(rule.amount, 12) || enabled !== rule.enabled;

  return <section className="treasury-panel">
    <h3>{name}</h3>
    <code>{canisterId}</code>
    <p className="treasury-value">{sample ? `${sample.balance} T cycles` : 'Balance unavailable'}</p>
    {sample && <p className="muted">Idle burn {sample.dailyIdleBurn} T cycles/day · Checked {sample.at}</p>}
    {last && <p role="status">Last top-up · {last.state}{last.block !== undefined ? ` · block ${last.block}` : ''}</p>}
    {canSpend ? <form className="treasury-form" onSubmit={event => {
      event.preventDefault();
      if (valid && changed) submit({ enabled, threshold: min, amount: refill });
    }}>
      <label>Top up at or below (T cycles)<input inputMode="decimal" value={threshold} onChange={e => setThreshold(e.target.value)} /></label>
      <label>Add per top-up (T cycles)<input inputMode="decimal" value={amount} onChange={e => setAmount(e.target.value)} /></label>
      <label className="treasury-check"><input type="checkbox" checked={enabled} onChange={e => setEnabled(e.target.checked)} /> Enable automatic top-ups</label>
      <div className="treasury-actions">
        <button type="submit" className="outline" disabled={busy || !valid || !changed}>Save rule</button>
        {rule?.enabled && <button type="button" className="outline" disabled={busy} onClick={() => {
          setEnabled(false);
          submit({ enabled: false, threshold: parseUnits(rule.threshold, 12), amount: parseUnits(rule.amount, 12) });
        }}>Pause top-ups</button>}
      </div>
    </form> : <p>{rule?.enabled ? `Auto top-up · Add ${rule.amount} T at or below ${rule.threshold} T` : 'Automatic top-ups off'}</p>}
  </section>;
}

export function TreasuryPage({ actor, principal }) {
  const [overview, setOverview] = useState(null);
  const [balances, setBalances] = useState(null);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState('');
  const [amount, setAmount] = useState('');
  const [confirming, setConfirming] = useState(false);
  const [copyStatus, setCopyStatus] = useState('');
  const accountAddress = useRef(null);
  const load = useCallback(async () => {
    const next = await actor.treasuryOverview();
    setOverview(next);
    setBalances(await actor.treasuryBalances());
  }, [actor]);
  const run = useCallback(async action => {
    setPending(true);
    setError('');
    try {
      if (action) await action();
      await load();
    } catch {
      setError('Lookout could not complete this request. Refresh to check the current state before trying again.');
    } finally {
      setPending(false);
    }
  }, [load]);
  useEffect(() => { void run(); }, [run]);

  const units = parseUnits(amount, 8);
  const [conversion] = overview?.conversion ?? [];
  const [icpBalance] = balances?.icp ?? [];
  const [fee] = balances?.icpFee ?? [];
  const [cyclesBalance] = balances?.tcycles ?? [];
  const [withdrawalFee] = balances?.withdrawalFee ?? [];
  const unsettled = conversion && !conversion.minted.length;
  const canConvert = units > 0n && units <= 100_000_000_000n &&
    icpBalance !== undefined && fee !== undefined && units + fee <= icpBalance;

  return <section className="treasury-page" aria-label="Cycle manager">
    <header className="board-header">
      <div><h1>Cycle manager</h1><p className="muted">Monitor and fund the Lookout canisters.</p></div>
      <button className="outline" disabled={pending} onClick={() => run(overview?.canSpend ? () => actor.refreshCycleBalances() : undefined)}>
        <RefreshCw size={16} /> Refresh
      </button>
    </header>
    {error && <p className="error" role="alert">{error}</p>}
    {!overview && !error && <p role="status">Loading treasury…</p>}
    {overview && <>
      <section className="treasury-panel">
        <h2>Treasury wallet</h2>
        <div className="treasury-grid">
          <div><div className="muted">ICP</div><p className="treasury-value">{icpBalance === undefined ? 'Unavailable' : icp(icpBalance)}</p></div>
          <div><div className="muted">TCYCLES</div><p className="treasury-value">{cyclesBalance === undefined ? 'Unavailable' : tcycles(cyclesBalance)}</p></div>
        </div>
        <div className="treasury-actions">
          <code ref={accountAddress}>{overview.account.toText()}</code>
          <button type="button" className="outline" disabled={copyStatus === 'pending'} onClick={async () => {
            setCopyStatus('pending');
            try {
              await navigator.clipboard.writeText(overview.account.toText());
              setCopyStatus('copied');
            } catch {
              const selection = window.getSelection();
              if (selection && accountAddress.current) {
                const range = document.createRange();
                range.selectNodeContents(accountAddress.current);
                selection.removeAllRanges();
                selection.addRange(range);
              }
              setCopyStatus('failed');
            }
          }}><Copy size={15} /> {copyStatus === 'pending' ? 'Copying…' : 'Copy account'}</button>
        </div>
        <div className={copyStatus ? 'treasury-copy-status' : undefined} role="status">
          {copyStatus === 'copied' && 'Account address copied.'}
          {copyStatus === 'failed' && 'Could not copy automatically. Copy the address above manually.'}
        </div>
        <p className="muted">Send ICP or TCYCLES to this principal’s default account.</p>
        {overview.canSpend && <div className="treasury-conversion">
          {overview.conversionStatus && <p role="status">{overview.conversionStatus}{conversion?.minted.length ? ` Minted ${tcycles(conversion.minted[0])} TCYCLES before the deposit fee.` : ''}</p>}
          {unsettled ? <button className="outline" disabled={pending} onClick={() => run(() => actor.convertTreasuryIcp([]))}>Check pending conversion</button> :
            <form className="treasury-form" onSubmit={event => {
              event.preventDefault();
              if (!canConvert) return;
              if (!confirming) { setConfirming(true); return; }
              setConfirming(false);
              setAmount('');
              void run(() => actor.convertTreasuryIcp([units]));
            }}>
              <label>Convert ICP to TCYCLES<input inputMode="decimal" value={amount} onChange={event => { setAmount(event.target.value); setConfirming(false); }} /></label>
              {confirming && <p role="status">Convert {icp(units)} ICP plus {icp(fee)} ICP ledger fee? The cycles ledger also takes a deposit fee.</p>}
              <div className="treasury-actions">
                <button type="submit" className="outline" disabled={pending || !canConvert}>{confirming ? 'Confirm conversion' : 'Review conversion'}</button>
                {confirming && <button type="button" className="outline" onClick={() => setConfirming(false)}>Cancel</button>}
              </div>
            </form>}
        </div>}
      </section>
      <h2>Lookout canisters</h2>
      <p className="muted">Rules check every 15 minutes. Each canister can receive one automatic top-up per 24 hours.{withdrawalFee !== undefined && ` Ledger fee ${tcycles(withdrawalFee)} TCYCLES per top-up.`}</p>
      {!overview.canSpend && <p className="muted">Your account can view this page. The treasury operator can change rules and convert ICP. Your signed-in principal is <code>{principal?.toText()}</code>.</p>}
      {!overview.targets.length && <p>The treasury operator needs to register the canisters.</p>}
      <div className="treasury-grid">{overview.targets.map(target => {
        const canisterId = target.id.toText();
        const name = canisterId === overview.account.toText() ? 'Lookout backend' : 'Lookout frontend';
        const [rule] = target.rule;
        const [sample] = target.observation;
        const [last] = target.lastTopup;
        return <CanisterRule key={canisterId} name={name} canisterId={canisterId}
          rule={rule && { threshold: tcycles(rule.threshold), amount: tcycles(rule.amount), enabled: rule.enabled }}
          sample={sample && { balance: tcycles(sample.balance), dailyIdleBurn: tcycles(sample.dailyIdleBurn), at: timestamp(sample.at) }}
          last={last && { state: last.state, block: last.block[0]?.toString() }}
          canSpend={overview.canSpend} busy={pending} submit={rule => run(() => actor.saveCycleRule(target.id, rule))} />;
      })}</div>
      {overview.history.length > 0 && <section className="treasury-panel">
        <h2>Recent top-ups</h2>
        <ul>{overview.history.map(event => <li key={`${event.target.toText()}:${event.at}`}>
          {timestamp(event.at)} · {event.target.toText() === overview.account.toText() ? 'Backend' : 'Frontend'} · {tcycles(event.amount)} T cycles · Block {event.block[0]?.toString()}
        </li>)}</ul>
      </section>}
    </>}
  </section>;
}

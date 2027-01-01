import React, { useCallback, useEffect, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { Button, Card, Input, Modal, Notice, PageHead, useToast } from '../../components/ui'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { fmtDate, num, readAmount, rp } from '../../lib/format'
import { downloadCsv } from '../../lib/reports'
import { NotStarted, money } from './IncomeReport'

// Laporan → Neraca (update 168): what the shop owns and owes on one day. The two totals always match: the owner's side says
// where the difference between them came from, and what can't be explained has a line of its own (acct_balance). Owner only.
export default function BalanceReport() {
  const { t, lang } = useT()
  const [at, setAt] = useState(null)    // null = today
  const [res, setRes] = useState({ d: null, error: null })
  const [tool, setTool] = useState(null) // the tool being added ({}) or changed
  const seq = useRef(0)
  const load = useCallback((day) => {
    const n = ++seq.current
    setRes((r) => ({ ...r, loading: true }))
    supabase.rpc('acct_balance', { p_at: day }).then(({ data, error }) => {
      if (n === seq.current) setRes((r) => ({ d: error ? r.d : data, error, loading: false }))
    })
  }, [])
  useEffect(() => { load(at) }, [at, load])
  const { d, error } = res
  if (!d) return <><PageHead title={t('rep.tab.balance')} sub={t('b168.sub')} />{error ? <Notice kind="err">{errorText(error, t)}</Notice> : <div className="muted">{t('common.loading')}</div>}</>
  if (!d.started) return <><PageHead title={t('rep.tab.balance')} sub={t('b168.sub')} /><NotStarted d={d} /></>

  const day = fmtDate(d.at, lang)
  const gap = Number(d.gap)
  const some = (r) => Number(r.v) !== 0
  const assets = [
    { key: 'cash', label: d.account_name ? t('b168.cashIn', { name: d.account_name }) : t('b168.cash'), v: d.cash, always: true },
    ...d.receivable.map((x) => ({ key: `r-${x.name}`, label: t('b168.receivable', { name: x.name }), sub: t('b168.nInvoices', { n: num(x.n) }), v: x.amount })),
    { key: 'stock', label: t('b168.stock'), sub: t('b168.stockSub'), v: d.stock },
    { key: 'wip', label: t('b168.wip'), v: d.wip },
    { key: 'supplies', label: t('b168.supplies'), sub: t('b168.suppliesSub'), v: d.supplies },
    { key: 'tools', label: t('b168.tools'), v: d.tools },
  ].filter((r) => r.always || some(r))
  const debts = [
    ...d.suppliers.map((x) => ({ key: `s-${x.name}`, label: t('b168.supplier', { name: x.name }), v: x.amount })),
    ...d.drivers.map((x) => ({ key: `d-${x.name}`, label: t('b168.driver', { name: x.name }), v: x.amount })),
    ...d.drums.map((x) => ({ key: `o-${x.name}`, label: t('b168.drum', { name: x.name }), v: x.amount })),
    { key: 'advance', label: t('b168.advance'), v: d.advance },
    { key: 'unmatched', label: t('b168.unmatched'), sub: t('b168.unmatchedSub'), v: d.unmatched },
  ].filter(some)
  const own = [
    { key: 'capital', label: t('b168.capital'), sub: t('b168.capitalSub'), v: d.capital, always: true },
    { key: 'opening', label: t('b168.opening', { date: fmtDate(d.start_on, lang) }), sub: t('b168.openingSub'), v: d.opening },
    { key: 'tools2', label: t('b168.tools'), v: d.tools },
    { key: 'result', label: t('b168.result', { date: fmtDate(d.start_on, lang) }), sub: t('b168.resultSub'), v: d.result, always: true },
    { key: 'pending', label: t('b168.pending'), sub: t('b168.pendingSub'), v: d.pending },
    { key: 'gap', label: t('b168.gap'), v: gap },
  ].filter((r) => r.always || some(r))
  const right = Number(d.debts) + own.reduce((s, r) => s + Number(r.v), 0)
  const csv = () => downloadCsv(`neraca-${d.at}.csv`, [t('f168.row'), day], [
    [t('b168.owns'), ''], ...assets.map((r) => [r.label, r.v]), [t('b168.total'), d.assets],
    [t('b168.owes'), ''], ...debts.map((r) => [r.label, r.v]), [t('b168.owesTotal'), d.debts],
    [t('b168.owner'), ''], ...own.map((r) => [r.label, r.v]), [t('b168.total'), right]])
  const rows = (list) => list.map((r) => <tr key={r.key} className={r.key === 'gap' ? 'acct-gap' : ''}><td>{r.label}{r.sub && <div className="small muted">{r.sub}</div>}</td><td className="num" style={Number(r.v) < 0 ? { color: 'var(--red)' } : undefined}>{money(r.v)}</td></tr>)
  const pick = (v) => { if (/^\d{4}-\d{2}-\d{2}$/.test(v) && v >= d.start_on && v <= d.today) setAt(v) }
  const monthEnd = (() => { const [y, m] = d.today.split('-').map(Number); return new Date(Date.UTC(y, m - 1, 0)).toISOString().slice(0, 10) })()
  const reload = () => load(at)

  return (
    <>
      <PageHead title={t('rep.tab.balance')} sub={t('b168.sub')} actions={(
        <div className="row wrap no-print" style={{ gap: 8 }}>
          <input key={d.at} type="date" className="input datein" defaultValue={d.at} min={d.start_on} max={d.today} aria-label={t('b168.date')} onChange={(e) => pick(e.target.value)} />
          {d.at !== d.today && <Button size="sm" onClick={() => setAt(null)}>{t('b168.today')}</Button>}
          {monthEnd >= d.start_on && d.at !== monthEnd && <Button size="sm" onClick={() => setAt(monthEnd)}>{t('b168.monthEnd')}</Button>}
          <Button size="sm" icon="print" onClick={() => window.print()}>{t('u142.print')}</Button>
          <Button size="sm" icon="upload" onClick={csv}>{t('rep.csv')}</Button>
        </div>
      )} />
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{errorText(error, t)}</Notice>}
      <div className="print-only print-sub">{t('u151.st.perDate', { date: day })}</div>
      <div className={`acct-two ${res.loading ? 'stale' : ''}`}>
        <div className="table acct-table">
          <table>
            <thead><tr><th>{t('b168.owns')}</th><th className="num">{day}</th></tr></thead>
            <tbody>{rows(assets)}<tr className="acct-result"><td>{t('b168.total')}</td><td className="num">{money(d.assets)}</td></tr></tbody>
          </table>
        </div>
        <div className="table acct-table">
          <table>
            <thead><tr><th>{t('b168.owes')}</th><th className="num">{day}</th></tr></thead>
            <tbody>
              {debts.length ? rows(debts) : <tr><td className="muted" colSpan={2}>{t('b168.noDebts')}</td></tr>}
              <tr className="acct-head"><td colSpan={2}>{t('b168.owner')}</td></tr>
              {rows(own)}
              <tr className="acct-result"><td>{t('b168.total')}</td><td className="num">{money(right)}</td></tr>
            </tbody>
          </table>
        </div>
      </div>
      {gap !== 0 && <Notice kind="warn" style={{ marginTop: 14 }}><b>{t('b168.gapTitle', { amount: rp(Math.abs(gap)) })}</b> {t('b168.gapText')}</Notice>}
      {d.check && Number(d.check.diff) !== 0 && <Notice kind="warn" style={{ marginTop: 10 }}>{t('b168.bankDiff', { date: fmtDate(d.check.as_of, lang), amount: rp(Math.abs(d.check.diff)) })} <Link className="no-print" to="/finance/cash">{t('f168.openCash')}</Link></Notice>}
      {!d.check && <Notice kind="info" style={{ marginTop: 10 }}>{t('b168.noCheck')}</Notice>}

      <div className="acct-two no-print" style={{ marginTop: 18 }}>
        <Card title={t('b168.toolsTitle')} actions={<Button size="sm" icon="plus" onClick={() => setTool({})}>{t('b168.addTool')}</Button>}>
          <p className="small muted" style={{ marginTop: 0 }}>{t('b168.toolsText')}</p>
          {d.asset_list.length === 0 ? <div className="muted small">{t('b168.noTools')}</div> : (
            <ul className="acct-list">
              {d.asset_list.map((x) => (
                <li key={x.id} className={x.ended_on ? 'muted' : ''}>
                  <span><b>{x.name}</b><div className="small muted">{t('b168.since', { date: fmtDate(x.since, lang) })}{x.ended_on && ` · ${t('b168.ended', { date: fmtDate(x.ended_on, lang) })}`}</div></span>
                  <span className="num">{rp(x.value)}</span>
                  <button type="button" className="linkbtn small" onClick={() => setTool(x)} aria-label={`${t('common.edit')}: ${x.name}`}>{t('common.edit')}</button>
                </li>
              ))}
            </ul>
          )}
        </Card>
        <Card title={t('b168.pricesTitle')}>
          <p className="small muted" style={{ marginTop: 0 }}>{t('b168.pricesText')}</p>
          {d.supply_list.length === 0 ? <div className="muted small">{t('b168.noItems')} <Link to="/inventory/count">{t('m166.tab')}</Link></div> : (
            <ul className="acct-list">{d.supply_list.map((x) => <PriceRow key={x.id} x={x} onSaved={reload} />)}</ul>
          )}
        </Card>
      </div>
      <div className="hint">{t('b168.hint')}</div>
      {tool && <ToolModal x={tool} d={d} onClose={() => setTool(null)} onSaved={() => { setTool(null); reload() }} />}
    </>
  )
}

// The price of one pail, one kg …: saved when the box is left or Enter is pressed
function PriceRow({ x, onSaved }) {
  const { t, lang } = useT()
  const toast = useToast()
  const was = x.price == null ? '' : num(x.price)
  const [v, setV] = useState(was)
  const [bad, setBad] = useState(false)
  useEffect(() => { setV(was) }, [was])
  async function save() {
    if (v.trim() === was) { setBad(false); return }
    const n = v.trim() ? readAmount(v) : null
    if (v.trim() && (n == null || Number.isNaN(n))) { setBad(true); return }
    setBad(false)
    const { error } = await supabase.rpc('acct_price_save', { p_item: x.id, p_price: n })
    if (error) toast(errorText(error, t), 'err'); else { toast(t('b168.priceSaved', { name: x.name })); onSaved() }
  }
  return (
    <li>
      <span><b>{x.name}</b><div className="small muted">{x.left != null ? t('b168.leftOn', { qty: `${num(x.left, 2)} ${x.unit}`, date: fmtDate(x.day, lang) }) : t('b168.notCounted')}</div></span>
      <input className={`input acct-price ${bad ? 'bad' : ''}`} inputMode="numeric" value={v} placeholder={t('b168.pricePh')} aria-label={t('b168.priceAria', { name: x.name, unit: x.unit })} aria-invalid={bad}
        onChange={(e) => setV(e.target.value)} onBlur={save} onKeyDown={(e) => { if (e.key === 'Enter') e.currentTarget.blur() }} />
      <span className="small muted">/ {x.unit}</span>
    </li>
  )
}

function ToolModal({ x, d, onClose, onSaved }) {
  const { t } = useT()
  const [f, setF] = useState({ name: x.name || '', value: x.value != null ? num(x.value) : '', since: x.since || d.start_on, ended: x.ended_on || '' })
  const [error, setError] = useState(null)
  const [busy, setBusy] = useState(false)
  const [ask, setAsk] = useState(false)
  const amount = readAmount(f.value)
  const set = (p) => { setError(null); setF((y) => ({ ...y, ...p })) }
  async function run(fn, args) {
    setBusy(true)
    const { error: err } = await supabase.rpc(fn, args)
    setBusy(false)
    if (err) setError(errorText(err, t)); else onSaved()
  }
  const save = (e) => {
    e.preventDefault()
    if (!f.name.trim()) { setError(t('b168.toolName')); return }
    if (amount == null || Number.isNaN(amount)) { setError(t('b168.toolBad')); return }
    run('acct_asset_save', { p_id: x.id || null, p_name: f.name, p_value: amount, p_since: f.since || null, p_ended: f.ended || null })
  }
  return (
    <Modal open title={t(x.id ? 'b168.editTool' : 'b168.addTool')} onClose={onClose}>
      <form onSubmit={save}>
        <Input label={t('b168.toolName')} value={f.name} maxLength={80} placeholder={t('b168.toolPh')} onChange={(e) => set({ name: e.target.value })} />
        <Input label={t('b168.toolValue')} value={f.value} inputMode="numeric" autoComplete="off" onChange={(e) => set({ value: e.target.value })} hint={amount > 0 ? rp(amount) : t('b168.toolValueHint')} />
        <Input type="date" label={t('b168.toolSince')} value={f.since} max={d.today} onChange={(e) => set({ since: e.target.value })} />
        {x.id && <Input type="date" label={t('b168.toolEnded')} value={f.ended} max={d.today} onChange={(e) => set({ ended: e.target.value })} hint={t('b168.toolEndedHint')} />}
        {error && <Notice kind="err" style={{ marginTop: 10 }}>{error}</Notice>}
        <div className="row" style={{ gap: 8, marginTop: 12 }}>
          {x.id && (ask ? <Button variant="danger" className="solid" loading={busy} onClick={() => run('acct_asset_delete', { p_id: x.id })}>{t('b168.deleteYes')}</Button>
            : <button type="button" className="linkbtn small cash-danger" onClick={() => setAsk(true)}>{t('common.delete')}</button>)}
          <div className="spacer" />
          <Button onClick={onClose}>{t('common.cancel')}</Button>
          <Button type="submit" variant="primary" loading={busy}>{t('common.save')}</Button>
        </div>
      </form>
    </Modal>
  )
}

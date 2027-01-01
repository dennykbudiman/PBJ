import React, { useCallback, useEffect, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { Badge, Button, Card, Empty, Field, Input, Modal, Notice, PageHead, Select, Textarea, useToast } from '../../components/ui'
import Icon from '../../components/Icon'
import PrintedBy from '../../components/PrintedBy'
import { NotaThumb } from '../../components/NotaPages'
import { useShop } from '../../context/ShopContext'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { fmtDate, fmtDateTime, invoiceNo, jobNo, newId, num, readAmount, rp } from '../../lib/format'
import { downloadCsv } from '../../lib/reports'
import { NOTA_TYPES } from '../../lib/nota'
import { MAX_PHOTOS, addCashPhoto, cashNo, findWho, readBalance, removeCashPhoto, whoText } from '../../lib/cash'

// Keuangan → Buku kas (update 162; the screen Denny approved on 31 Dec 2026): the money going in and out of the shop's
// own bank account, with a running balance, a receipt number per line and a monthly check against the bank statement.
// Payments recorded elsewhere in the app that touch the account (a PT paying the shop, the shop paying a supplier) come
// in by themselves; what a PT pays a supplier directly never does. Only the Owner sees it or can change it.
const NEW = '__new'
const monthName = (m, lang) => new Date(`${String(m).slice(0, 7)}-01T00:00:00Z`).toLocaleDateString(lang === 'en' ? 'en-GB' : 'id-ID', { month: 'long', year: 'numeric', timeZone: 'UTC' })
const photoError = (e, t) => (e?.message === 'NOTA_BAD_TYPE' ? t('k162.photoType') : e?.message === 'NOTA_TOO_BIG' ? t('k162.photoBig') : errorText(e, t))

export default function CashBook() {
  const { t, lang } = useT()
  const { timezone, settings: shop } = useShop()
  const [month, setMonth] = useState(null)      // 'YYYY-MM', or null = this month
  const [d, setD] = useState(null)
  const [error, setError] = useState(null)
  const [options, setOptions] = useState(null)
  const [open, setOpen] = useState(null)        // the line shown in full
  const [settings, setSettings] = useState(false)
  const [choices, setChoices] = useState(false)
  const seq = useRef(0)

  const load = useCallback(async (m) => {
    const n = ++seq.current
    // 168: with how much of each typed "Bayaran dari PT" has its invoices
    const [{ data, error: err }, { data: matched }] = await Promise.all([
      supabase.rpc('cash_book', { p_month: m ? `${m}-01` : null }), supabase.rpc('cash_book_matched', { p_month: m ? `${m}-01` : null })])
    if (n !== seq.current) return
    if (err) setError(err)
    else { setError(null); setD({ ...data, matched: matched || {} }) }
  }, [])
  const at = useRef(null)
  at.current = month // (a photo that finishes later reloads the month on screen by then)
  useEffect(() => { load(month) }, [month, load])
  useEffect(() => {
    let live = true
    supabase.rpc('cash_options').then(({ data }) => { if (live && data) setOptions(data) })
    return () => { live = false }
  }, [])
  const reload = () => load(at.current)
  // the same month again (after a failed load) reads it again
  const show = (m) => { if (m === at.current) load(m); else setMonth(m) }

  if (!d) return error ? <Notice kind="err">{errorText(error, t)}</Notice> : <div className="muted">{t('common.loading')}</div>
  if (!d.started) {
    return (
      <>
        <PageHead title={t('m162.tab.cash')} sub={t('k162.sub')} />
        {error && <Notice kind="err" style={{ marginBottom: 12 }}>{errorText(error, t)}</Notice>}
        <Card title={t('k162.startTitle')} style={{ maxWidth: 560 }}><StartForm today={d.today} onSaved={reload} /></Card>
      </>
    )
  }

  const shown = d.month.slice(0, 7)
  const now = d.today.slice(0, 7)
  const shift = (n) => {
    const [y, m] = shown.split('-').map(Number)
    show(new Date(Date.UTC(y, m - 1 + n, 1)).toISOString().slice(0, 7))
  }
  const notYet = d.start_on > d.today // the first day is still to come
  const label = monthName(shown, lang)
  // the last balance of the month is today's balance only in the month we're in
  const closing = shown === now ? t('k162.nowBalance') : t('k162.endBalance')
  const line = open && d.lines.find((l) => l.id === open)

  const csv = () => downloadCsv(`buku-kas-${shown}.csv`, ['k162.date', 'k162.no', 'k162.for', 'k162.note', 'k162.who', 'k162.in', 'k162.out', 'k162.balance', 'k162.status'].map((k) => t(k)), [
    [d.start_on > d.month ? d.start_on : d.month, '', t('k162.opening'), '', '', '', '', d.opening, ''],
    ...d.lines.map((l) => [l.on_date, cashNo(l.no), l.category, describe(l, t), whoText(l), !l.void_kind && l.direction === 'in' ? l.amount : '', !l.void_kind && l.direction === 'out' ? l.amount : '', l.balance,
      l.void_kind ? t('k162.voided') : '']),
  ])

  return (
    <div className="cashbook">
      <div className="print-only small">{shop?.shop_name || shop?.legal_name}</div>
      <PageHead title={t('k162.title', { month: label })} sub={d.account_name || t('k162.sub')}
        actions={(
          <div className="row wrap no-print" style={{ gap: 8 }}>
            <Button size="sm" icon="chevronLeft" onClick={() => shift(-1)} disabled={shown <= d.first_month.slice(0, 7)} aria-label={t('u142.prevMonth')} />
            <Button size="sm" icon="chevronRight" onClick={() => shift(1)} disabled={shown >= now} aria-label={t('u142.nextMonth')} />
            <Button size="sm" icon="print" onClick={() => window.print()}>{t('u142.print')}</Button>
            <Button size="sm" icon="upload" onClick={csv}>{t('rep.csv')}</Button>
            <Button size="sm" icon="gear" onClick={() => setSettings(true)} aria-label={t('k162.settings')} title={t('k162.settings')} />
          </div>
        )} />
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{errorText(error, t)}</Notice>}

      <div className="kpis four cash-kpis">
        <Tile label={t('k162.opening')} value={rp(d.opening)} />
        <Tile label={t('k162.moneyIn')} value={rp(d.total_in)} tone="in" />
        <Tile label={t('k162.moneyOut')} value={rp(d.total_out)} />
        <Tile label={closing} value={rp(d.closing)} strong tone={Number(d.closing) < 0 ? 'neg' : ''} />
      </div>

      {notYet ? <Notice kind="info" style={{ marginTop: 14 }}>{t('k162.notYet', { date: fmtDate(d.start_on, lang) })}</Notice> : (
        <Card className="no-print" style={{ marginTop: 14 }} title={t('k162.addTitle')}
          actions={<button type="button" className="linkbtn small" onClick={() => setChoices(true)}>{t('k162.manage')}</button>}>
          <LineForm key="new" d={d} options={options} onPhotos={reload}
            onSaved={(on) => { if (on.slice(0, 7) !== shown) setMonth(on.slice(0, 7)); else reload() }} />
        </Card>
      )}

      <div className="table cash-table" style={{ marginTop: 14 }}>
        <table>
          {/* on paper the head repeats on every page, with the shop, the month and the account above it (as in Tagihan PT) */}
          <thead><tr className="print-only print-cap"><th colSpan={6}>{[shop?.shop_name || shop?.legal_name, t('k162.title', { month: label }), d.account_name].filter(Boolean).join(' · ')}</th></tr>
            <tr><th>{t('k162.date')}</th><th>{t('k162.no')}</th><th>{t('k162.what')}</th><th className="num">{t('k162.in')}</th><th className="num">{t('k162.out')}</th><th className="num">{t('k162.balance')}</th></tr></thead>
          <tbody>
            <tr className="cash-open"><td className="c-date">{fmtDate(d.start_on > d.month ? d.start_on : d.month, lang)}</td><td className="c-no" /><td className="c-what"><b>{t('k162.opening')}</b></td><td className="num c-in" /><td className="num c-out" /><td className="num c-bal"><b>{rp(d.opening)}</b></td></tr>
            {d.lines.map((l) => (
              <tr key={l.id} className={`clickrow ${l.void_kind ? 'cash-void' : ''}`} onClick={() => setOpen(l.id)}>
                <td className="c-date nowrap">{fmtDate(l.on_date, lang)}</td>
                <td className="c-no nowrap"><button type="button" className="linkbtn" onClick={(e) => { e.stopPropagation(); setOpen(l.id) }}>{cashNo(l.no)}</button></td>
                <td className="c-what">
                  <span className="cash-note">{describe(l, t)}</span>
                  <div className="small muted">
                    {[l.category, whoText(l)].filter(Boolean).join(' · ')}
                    {(l.files || []).length > 0 && <span className="cash-clip" title={t('k162.nPhotos', { n: l.files.length })}> · <Icon name="paperclip" size={12} /> {l.files.length}</span>}
                    {l.source !== 'manual' && <> <Badge color="blue">{t(`k162.from.${l.source}`)}</Badge></>}
                    {l.void_kind && <> <Badge color="red">{t('k162.voided')}</Badge></>}
                    {!l.void_kind && d.matched[l.id] != null && Number(d.matched[l.id]) < Number(l.amount) && <> <Badge color="amber">{Number(d.matched[l.id]) > 0 ? t('k168.badgePart', { amount: rp(l.amount - d.matched[l.id]) }) : t('k168.badge')}</Badge></>}
                  </div>
                </td>
                <td className="num c-in">{l.direction === 'in' ? <span className="cash-amt in">{rp(l.amount)}</span> : ''}</td>
                <td className="num c-out">{l.direction === 'out' ? <span className="cash-amt">{rp(l.amount)}</span> : ''}</td>
                <td className="num c-bal">{l.void_kind ? '' : rp(l.balance)}</td>
              </tr>
            ))}
            {d.lines.length === 0 && <tr><td colSpan={6} className="muted cash-none">{t('k162.none')}</td></tr>}
            {/* a plain last row: a table footer would be printed at the bottom of every page */}
            {d.lines.length > 0 && <tr className="cash-total"><td className="c-date" /><td className="c-no" /><td className="c-what">{closing}</td><td className="num c-in">{rp(d.total_in)}</td><td className="num c-out">{rp(d.total_out)}</td><td className="num c-bal">{rp(d.closing)}</td></tr>}
          </tbody>
        </table>
      </div>

      {!notYet && <BankCheck d={d} label={label} onSaved={reload} />}
      <div className="hint no-print">{t('k162.hint')}</div>
      <div className="print-only"><PrintedBy lang={lang} timezone={timezone} /></div>

      {line && <LineModal key={line.id} line={line} d={d} options={options} onClose={() => setOpen(null)}
        onSaved={(on) => { setOpen(null); if (on && on.slice(0, 7) !== shown) setMonth(on.slice(0, 7)); else reload() }} onReload={reload} />}
      {settings && (
        <Modal open title={t('k162.settings')} onClose={() => setSettings(false)}>
          <StartForm d={d} today={d.today} onSaved={() => { setSettings(false); reload() }} />
        </Modal>
      )}
      {choices && <ChoicesModal d={d} onClose={() => setChoices(false)} onSaved={reload} />}
    </div>
  )
}

function Tile({ label, value, tone = '', strong }) {
  return (
    <div className={`kpi card ${strong ? 'cash-strong' : ''}`}>
      <div className="kpi-label">{label}</div>
      <div className={`kpi-value ${tone ? `cash-${tone}` : ''}`}>{value}</div>
    </div>
  )
}

// What a line is about, in words: the note; for an automatic line without one, the payment it comes from.
function describe(l, t) {
  if (l.note || l.source === 'manual') return l.note || ''
  const s = l.src || {}
  if (l.source === 'supplier_payment') return [t('k162.auto.supplier', { name: s.supplier || '—' }), (s.pos || []).map((p) => p.no).join(', ')].filter(Boolean).join(' · ')
  if (l.source === 'drum_payment') return [t('k168.auto.drum', { name: l.pt || '—' }), s.oil].filter(Boolean).join(' · ')
  if (l.source === 'reimburse') return [t('k168.auto.driver', { name: s.driver || '—' }), (s.pos || []).map((p) => p.no).join(', ')].filter(Boolean).join(' · ')
  const doc = s.invoice_number != null ? invoiceNo(s.invoice_number) : s.job_number != null ? `#${jobNo(s.job_number)}` : ''
  const key = l.source === 'credit_refund' || s.kind === 'refund' ? 'refund' : s.kind === 'deposit' ? 'deposit' : 'payment'
  return [t(`k162.auto.${key}`, { name: s.company || '—' }), doc].filter(Boolean).join(' · ')
}

// The first day, the balance on that day and the account's name; asked once to start the book, changed later from the gear
function StartForm({ d, today, onSaved }) {
  const { t } = useT()
  const [f, setF] = useState({ on: d?.start_on || today, opening: d ? num(d.start_opening) : '', account: d?.account_name || '' })
  const [error, setError] = useState(null)
  const [busy, setBusy] = useState(false)
  const amount = readBalance(f.opening)
  async function save(e) {
    e.preventDefault()
    if (amount == null || Number.isNaN(amount)) { setError(t('k162.badOpening')); return }
    setBusy(true)
    const { error: err } = await supabase.rpc('cash_start', { p_on: f.on || null, p_opening: amount, p_account: f.account })
    setBusy(false)
    if (err) setError(errorText(err, t)); else onSaved()
  }
  return (
    <form onSubmit={save}>
      {!d && <p className="muted" style={{ margin: '0 0 12px', lineHeight: 1.55 }}>{t('k162.startText')}</p>}
      <Input type="date" label={t('k162.firstDay')} value={f.on} onChange={(e) => setF({ ...f, on: e.target.value })} hint={t('k162.firstDayHint')} />
      <Input label={t('k162.openingOn')} value={f.opening} inputMode="numeric" autoComplete="off" placeholder="0" onChange={(e) => setF({ ...f, opening: e.target.value })} hint={amount ? rp(amount) : t('k162.openingHint')} />
      <Input label={t('k162.account')} value={f.account} maxLength={80} onChange={(e) => setF({ ...f, account: e.target.value })} placeholder={t('k162.accountPh')} />
      {error && <Notice kind="err" style={{ marginTop: 10 }}>{error}</Notice>}
      <div className="row" style={{ justifyContent: 'flex-end', marginTop: 12 }}><Button type="submit" variant="primary" loading={busy}>{t(d ? 'common.save' : 'k162.start')}</Button></div>
    </form>
  )
}

// One line, new or being changed. An automatic line follows its payment: only "Untuk apa" and the note are the Owner's.
function LineForm({ d, options, line, onSaved, onPhotos }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const toast = useToast()
  const auto = line && line.source !== 'manual'
  const blank = { direction: 'out', on: d.today, amount: '', category: '', fresh: '', note: '', who: '' }
  const [f, setF] = useState(line ? { direction: line.direction, on: line.on_date, amount: num(line.amount), category: line.category_id, fresh: '', note: line.note || '', who: whoText(line) } : blank)
  const [photos, setPhotos] = useState([])
  const [error, setError] = useState(null)
  const [busy, setBusy] = useState(false)
  const [sending, setSending] = useState(0) // lines whose photos are still on their way
  const id = useRef(line?.id || newId()) // kept for a second try, so a line isn't written twice
  const freshRef = useRef(null)
  const set = (patch) => { setError(null); setF((x) => ({ ...x, ...patch })) }
  const amount = readAmount(f.amount)
  const list = d.categories.filter((c) => c.direction === f.direction && (c.active || c.id === line?.category_id))

  async function save(e) {
    e.preventDefault()
    const who = findWho(f.who, options, line)
    const problem = !auto && (amount == null || Number.isNaN(amount) || amount <= 0) ? t('k162.badAmount')
      : !f.category ? t('k162.pickWhat')
      : f.category === NEW && f.fresh.trim().length < 2 ? t('k162.writeWhat')
      : !auto && !f.note.trim() ? t('k162.writeNote')
      : !auto && !who ? t('k162.badWho') : null
    if (problem) { setError(problem); return }
    setBusy(true); setError(null)
    const { data, error: err } = await supabase.rpc('cash_line_save', { p_id: id.current, p_new: !line, p_direction: f.direction, p_on: f.on || null, p_amount: auto ? null : amount,
      p_category: f.category === NEW ? null : f.category, p_new_category: f.category === NEW ? f.fresh : null, p_note: f.note, p_pt: who?.pt || null, p_vehicle: who?.vehicle || null })
    setBusy(false)
    if (err) { setError(errorText(err, t)); return }
    const no = cashNo(data?.no ?? line?.no)
    toast(t('k162.saved', { no }))
    // the line is safe by now, so the form is free for the next one while the photos are on their way; one that doesn't
    // make it can be added again from the line itself
    const saved = id.current, list2 = photos
    if (!line) { id.current = newId(); setPhotos([]); setF({ ...blank, direction: f.direction, on: f.on }) }
    onSaved(auto ? line.on_date : f.on)
    if (!list2.length) return
    let failed = null
    setSending((n) => n + 1)
    for (const p of list2) { try { await addCashPhoto(saved, p) } catch (x) { failed = x } }
    setSending((n) => n - 1)
    if (failed) toast(t('k162.photoFailed', { no, error: photoError(failed, t) }), 'err')
    onPhotos?.()
  }
  const pickWhat = (v) => { set({ category: v }); if (v === NEW) setTimeout(() => freshRef.current?.querySelector('input')?.focus(), 0) }
  return (
    <form onSubmit={save} className="cash-form" noValidate>
      {auto ? <Notice kind="info">{t('k162.autoNote')}</Notice> : (
        <div className="seg" role="group" aria-label={t('k162.direction')}>
          {['out', 'in'].map((x) => <button key={x} type="button" className={`seg-btn ${f.direction === x ? 'on' : ''}`} aria-pressed={f.direction === x}
            onClick={() => f.direction !== x && set({ direction: x, category: '', fresh: '' })}>{t(x === 'in' ? 'k162.moneyIn' : 'k162.moneyOut')}</button>)}
        </div>
      )}
      <div className="cash-grid">
        <Input type="date" label={t('k162.date')} value={f.on} min={d.start_on} max={d.today} disabled={auto} onChange={(e) => set({ on: e.target.value })} />
        <Input label={t('k162.amount')} value={f.amount} inputMode="numeric" autoComplete="off" disabled={auto} placeholder="0" onChange={(e) => set({ amount: e.target.value })} hint={amount > 0 ? rp(amount) : null} />
        <div ref={freshRef}>
          <Select label={t('k162.for')} value={f.category} onChange={(e) => pickWhat(e.target.value)}
            options={[{ value: '', label: t('k162.pick') }, ...list.map((c) => ({ value: c.id, label: c.name })), { value: NEW, label: t('k162.addWhat') }]} />
          {f.category === NEW && <input className="input" style={{ marginTop: 6 }} value={f.fresh} maxLength={40} placeholder={t('k162.freshPh')} aria-label={t('k162.fresh')} onChange={(e) => set({ fresh: e.target.value })} />}
        </div>
        <Input label={t('k162.note')} value={f.note} maxLength={300} onChange={(e) => set({ note: e.target.value })} placeholder={auto ? t('k162.noteAutoPh') : t('k162.notePh')} fieldClass="cash-wide" />
        {!auto && (
          <>
            <Input label={t('k162.whoOpt')} value={f.who} list="cash-who" autoComplete="off" onChange={(e) => set({ who: e.target.value })} placeholder={t('k162.whoPh')} />
            <datalist id="cash-who">
              {(options?.pts || []).map((x) => <option key={x} value={x} />)}
              {(options?.vehicles || []).map((x) => <option key={x.id} value={x.plate}>{x.company}</option>)}
            </datalist>
          </>
        )}
      </div>
      {error && <Notice kind="err" style={{ marginTop: 10 }}>{error}</Notice>}
      <div className="row wrap" style={{ gap: 8, marginTop: 12 }}>
        {!line && <PhotoButton disabled={busy} onPick={(files) => setPhotos((x) => [...x, ...files].slice(0, MAX_PHOTOS))} />}
        {photos.map((p, i) => <span key={i} className="cash-file">{p.name || t('k162.photo')}<button type="button" className="linkbtn" onClick={() => setPhotos((x) => x.filter((_, k) => k !== i))} aria-label={t('u62.removePage')}>×</button></span>)}
        {sending > 0 && <span className="small muted" role="status">{t('k162.sending')}</span>}
        <div className="spacer" />
        <Button type="submit" variant="primary" loading={busy}>{t('common.save')}</Button>
      </div>
      {line && <div className="small muted" style={{ marginTop: 8 }}>{t('k162.writtenBy', { who: line.created_by || t('k162.system'), when: fmtDateTime(line.created_at, lang, timezone) })}</div>}
    </form>
  )
}

function PhotoButton({ onPick, disabled }) {
  const { t } = useT()
  const input = useRef(null)
  return (
    <>
      <Button icon="paperclip" disabled={disabled} onClick={() => input.current?.click()}>{t('k162.photo')}</Button>
      <input ref={input} type="file" accept={NOTA_TYPES.join(',')} multiple hidden aria-label={t('k162.photo')}
        onChange={(e) => { const files = [...e.target.files]; e.target.value = ''; if (files.length) onPick(files) }} />
    </>
  )
}

// A line in full: change it, its receipt photos, what was changed before, and cancelling it (it stays in the book, crossed out)
function LineModal({ line, d, options, onClose, onSaved, onReload }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const toast = useToast()
  const [history, setHistory] = useState(null)
  const [ask, setAsk] = useState(false)
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  const auto = line.source !== 'manual'
  const files = line.files || []
  const s = line.src || {}

  async function run(fn, done) {
    setBusy(true); setError(null)
    const { error: err } = await fn()
    setBusy(false)
    if (err) setError(errorText(err, t)); else done()
  }
  async function photos(list) {
    setBusy(true); setError(null)
    try { for (const p of list.slice(0, MAX_PHOTOS - files.length)) await addCashPhoto(line.id, p) } catch (e) { setError(photoError(e, t)) }
    setBusy(false); onReload()
  }
  async function removePhoto(p) {
    setBusy(true); setError(null)
    try { await removeCashPhoto(p.id) } catch (e) { setError(errorText(e, t)) }
    setBusy(false); onReload()
  }
  const showHistory = () => supabase.rpc('cash_line_history', { p_id: line.id }).then(({ data, error: err }) => { if (err) setError(errorText(err, t)); else setHistory(data || []) })

  return (
    <Modal open wide title={`${cashNo(line.no)} · ${rp(line.amount)}`} onClose={onClose}>
      {auto && (
        <div className="cash-src">
          <Badge color="blue">{t(`k162.from.${line.source}`)}</Badge> {describe({ ...line, note: null }, t)}
          {s.ro_id && <> · <Link to={`/jobs/${s.ro_id}`}>{t('k162.openJob')}</Link></>}
          {(s.pos || []).map((p) => <React.Fragment key={p.id}> · <Link to={`/inventory/purchase-orders/${p.id}`}>{p.no}</Link></React.Fragment>)}
          {(s.method || s.reference) && <div className="small muted">{[s.method ? t(`job.pay.${s.method}`) : null, s.reference].filter(Boolean).join(' · ')}</div>}
        </div>
      )}
      {line.void_kind ? (
        <>
          <Notice kind="warn">{line.void_kind === 'source' ? t('k162.voidSource') : t('k162.voidOwner', { who: line.void_by || '—', when: fmtDateTime(line.void_at, lang, timezone), why: line.void_reason || '—' })}</Notice>
          <div className="cash-dl">
            <span>{t('k162.date')}</span><b>{fmtDate(line.on_date, lang)}</b>
            <span>{t('k162.for')}</span><b>{line.category}</b>
            <span>{t('k162.note')}</span><b>{describe(line, t)}</b>
            {whoText(line) && <><span>{t('k162.who')}</span><b>{whoText(line)}</b></>}
          </div>
          {line.void_kind === 'owner' && <Button loading={busy} onClick={() => run(() => supabase.rpc('cash_line_restore', { p_id: line.id }), () => { toast(t('k162.restored', { no: cashNo(line.no) })); onSaved() })}>{t('k162.restore')}</Button>}
        </>
      ) : (
        <LineForm d={d} options={options} line={line} onSaved={onSaved} />
      )}
      {!line.void_kind && d.matched[line.id] != null && <PaidInvoices line={line} onChanged={onReload} />}

      <Field label={t('k162.photos')} className="cash-photos">
        <div className="nota-pages">
          {files.map((p) => <NotaThumb key={p.id} page={p} onRemove={line.void_kind || busy ? undefined : removePhoto} />)}
          {!line.void_kind && files.length < MAX_PHOTOS && <PhotoButton disabled={busy} onPick={photos} />}
          {line.void_kind && !files.length && <span className="muted small">—</span>}
        </div>
      </Field>
      {error && <Notice kind="err" style={{ marginTop: 10 }}>{error}</Notice>}

      {!line.void_kind && (ask ? (
        <div className="adjustbox">
          <Textarea label={t(auto ? 'k162.whyLeave' : 'k162.whyCancel')} rows={2} value={reason} maxLength={200} onChange={(e) => setReason(e.target.value)} />
          <div className="row" style={{ gap: 8, marginTop: 8, justifyContent: 'flex-end' }}>
            <Button onClick={() => setAsk(false)}>{t('common.back')}</Button>
            <Button variant="danger" className="solid" loading={busy} disabled={reason.trim().length < 3}
              onClick={() => run(() => supabase.rpc('cash_line_void', { p_id: line.id, p_reason: reason }), () => { toast(t('k162.cancelled', { no: cashNo(line.no) })); onSaved() })}>{t(auto ? 'k162.leaveOut' : 'k162.cancel')}</Button>
          </div>
        </div>
      ) : null)}
      <div className="row wrap" style={{ gap: 14, marginTop: 12 }}>
        <button type="button" className="linkbtn small" onClick={() => (history ? setHistory(null) : showHistory())} aria-expanded={!!history}>{t('k162.history')}</button>
        <div className="spacer" />
        {!line.void_kind && !ask && <button type="button" className="linkbtn small cash-danger" onClick={() => setAsk(true)}>{t(auto ? 'k162.leaveOut' : 'k162.cancel')}</button>}
      </div>
      {history && (
        <div className="history">
          {history.map((h, i) => (
            <div key={i} className="histrow small">
              <span className="muted nowrap">{fmtDateTime(h.at, lang, timezone)}</span>
              <span><b>{h.by || t('k162.system')}</b> {historyText(h, t, lang)}</span>
            </div>
          ))}
        </div>
      )}
    </Modal>
  )
}

// 168: which invoices a PT's transfer paid. They are marked as paid from this line, so the money is in the book once.
function PaidInvoices({ line, onChanged }) {
  const { t, lang } = useT()
  const toast = useToast()
  const [x, setX] = useState(null)
  const [pick, setPick] = useState(null)   // the ids chosen, while choosing
  const [error, setError] = useState(null)
  const [busy, setBusy] = useState(false)
  const load = useCallback(async () => {
    const { data, error: err } = await supabase.rpc('cash_pt_invoices', { p_line: line.id })
    if (err) setError(err); else { setError(null); setX(data) }
  }, [line.id])
  useEffect(() => { load() }, [load, line.amount, line.pt])
  async function run(fn, args, done) {
    setBusy(true); setError(null)
    const { error: err } = await supabase.rpc(fn, args)
    setBusy(false)
    if (err) { setError(err); return }
    toast(done); setPick(null); load(); onChanged()
  }
  if (!x) return error ? <Notice kind="err" style={{ marginTop: 14 }}>{errorText(error, t)}</Notice> : null
  const free = Number(x.amount) - Number(x.matched)
  const chosen = pick ? x.open.filter((r) => pick.has(r.ro_id)) : []
  const sum = chosen.reduce((a, r) => a + Number(r.balance), 0)
  const toggle = (id) => setPick((p) => { const n = new Set(p); if (n.has(id)) n.delete(id); else n.add(id); return n })
  // oldest first, until the money is used up (the last one may be paid in part)
  const auto = () => { let left = free; const n = new Set(); for (const r of x.open) { if (left <= 0) break; n.add(r.ro_id); left -= Number(r.balance) } setPick(n) }
  return (
    <div className="paidinv">
      <div className="row wrap" style={{ gap: 8 }}>
        <b>{t('k168.title')}</b>
        {free > 0 ? <Badge color="amber">{t('k168.left', { amount: rp(free) })}</Badge> : <Badge color="green">{t('k168.done')}</Badge>}
      </div>
      {x.mine.length > 0 && (
        <ul className="acct-list">
          {x.mine.map((r) => (
            <li key={r.ro_id}>
              <span><Link to={`/jobs/${r.ro_id}`}>{r.invoice_number != null ? invoiceNo(r.invoice_number) : `#${jobNo(r.job_number)}`}</Link><div className="small muted">{[r.plate, r.company, Number(r.left) > 0 ? t('k168.partial', { amount: rp(r.left) }) : null].filter(Boolean).join(' · ')}</div></span>
              <span className="num">{rp(r.amount)}</span>
              <button type="button" className="linkbtn small" disabled={busy} aria-label={`${t('k168.take')}: ${r.invoice_number != null ? invoiceNo(r.invoice_number) : jobNo(r.job_number)}`}
                onClick={() => run('cash_pt_unlink', { p_line: line.id, p_ro: r.ro_id }, t('k168.off'))}>{t('k168.take')}</button>
            </li>
          ))}
        </ul>
      )}
      {free > 0 && !pick && (
        <>
          <p className="small muted" style={{ margin: '6px 0 8px' }}>{t('k168.text')} {t('k168.saveFirst')}</p>
          {x.open.length ? <Button size="sm" variant="primary" onClick={() => setPick(new Set())}>{t('k168.choose')}</Button> : <div className="small muted">{t(line.pt ? 'k168.none' : 'k168.noneAll')}</div>}
        </>
      )}
      {pick && (
        <>
          <button type="button" className="linkbtn small" style={{ margin: '8px 0' }} onClick={auto}>{t('k168.auto')}</button>
          <div className="paidinv-list">
            {x.open.map((r) => (
              <label key={r.ro_id} className="paidinv-row">
                <input type="checkbox" checked={pick.has(r.ro_id)} onChange={() => toggle(r.ro_id)} />
                <span><b>{invoiceNo(r.invoice_number)}</b> <span className="small muted">{[fmtDate(r.day, lang), r.plate, r.company].filter(Boolean).join(' · ')}</span></span>
                <span className="num">{rp(r.balance)}</span>
              </label>
            ))}
          </div>
          <div className="small" role="status" style={{ marginTop: 8 }}>{t('k168.sum', { sum: rp(sum), free: rp(free) })}{sum > free && <> {t('k168.part', { amount: rp(sum - free) })}</>}</div>
          <div className="row" style={{ gap: 8, marginTop: 8, justifyContent: 'flex-end' }}>
            <Button onClick={() => setPick(null)}>{t('common.cancel')}</Button>
            <Button variant="primary" loading={busy} disabled={!chosen.length} onClick={() => run('cash_pt_link', { p_line: line.id, p_ros: chosen.map((r) => r.ro_id) }, t('k168.saved', { n: chosen.length }))}>{t('k168.save', { n: chosen.length })}</Button>
          </div>
        </>
      )}
      {error && <Notice kind="err" style={{ marginTop: 10 }}>{errorText(error, t)}</Notice>}
    </div>
  )
}

// "Jumlah: Rp 100.000 → Rp 120.000 · Keterangan: …"
function historyText(h, t, lang) {
  if (h.entity === 'file') return t(h.action === 'delete' ? 'k162.h.photoGone' : 'k162.h.photo')
  if (h.action === 'create') return t('k162.h.new')
  const c = h.changes || {}
  if ('void_kind' in c) return c.void_kind[1] ? `${t('k162.h.void')}${c.void_reason?.[1] ? `: ${c.void_reason[1]}` : ''}` : t('k162.h.back')
  const show = { amount: (v) => rp(v), on_date: (v) => fmtDate(v, lang), direction: (v) => t(v === 'in' ? 'k162.moneyIn' : 'k162.moneyOut') }
  const names = { amount: 'k162.amountShort', on_date: 'k162.date', direction: 'k162.direction', category_id: 'k162.for', note: 'k162.note', pt: 'PT', plate: 'k162.truck' }
  const parts = Object.entries(names).filter(([k]) => k in c).map(([k, label]) => `${label === 'PT' ? label : t(label)}: ${c[k].map((v) => (v == null || v === '' ? '—' : show[k] ? show[k](v) : v)).join(' → ')}`)
  return parts.length ? parts.join(' · ') : t('k162.h.change')
}

// "Cocokkan dengan bank": the balance on the bank's statement at the end of the month (or today), next to the book's.
// Every saved check stays in the list under it, for all months, newest first (update 163).
const FEW = 8
function BankCheck({ d, label, onSaved }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const toast = useToast()
  const [text, setText] = useState('')
  const [note, setNote] = useState('')
  const [error, setError] = useState(null)
  const [busy, setBusy] = useState(false)
  const [list, setList] = useState(null)
  const [listError, setListError] = useState(null)
  const [all, setAll] = useState(false)
  const [open, setOpen] = useState(null)
  const id = useRef(newId()) // kept for a second try with the same figures, so a check isn't written down twice
  // read again whenever the book is: a line that was added or changed can close (or open) a difference
  useEffect(() => {
    let live = true
    supabase.rpc('cash_check_list').then(({ data, error: err }) => { if (live) { setListError(err || null); if (!err) setList(data || []) } })
    return () => { live = false }
  }, [d])
  // another month: what was typed for the one before is about that month
  useEffect(() => { setText(''); setNote(''); setError(null); id.current = newId() }, [d.month])
  const v = readBalance(text)
  const typed = v != null && !Number.isNaN(v)
  const change = (fn, value) => { setError(null); id.current = newId(); fn(value) }
  async function save(e) {
    e.preventDefault()
    if (!typed) { setError(t('k162.badStatement')); return }
    setBusy(true); setError(null)
    const { error: err } = await supabase.rpc('cash_check_save', { p_month: d.month, p_statement: v, p_note: note, p_id: id.current })
    setBusy(false)
    if (err) { setError(errorText(err, t)); return }
    id.current = newId(); setText(''); setNote('')
    toast(t('k162.checkSaved')); onSaved()
  }
  const k = d.check
  const shown = open && (list || []).find((x) => x.id === open)
  return (
    <Card title={t('k162.checkTitle')} style={{ marginTop: 14 }} className={`cash-check ${k ? '' : 'no-print'}`}>
      <form onSubmit={save} className="row wrap no-print" style={{ gap: 10, alignItems: 'flex-start' }} noValidate>
        <Input label={t('k162.statement')} value={text} inputMode="numeric" autoComplete="off" onChange={(e) => change(setText, e.target.value)} hint={t('k162.statementHint', { month: label })} />
        <Input label={t('k163.note')} value={note} maxLength={300} autoComplete="off" placeholder={t('k163.notePh')} onChange={(e) => change(setNote, e.target.value)} />
        <Button type="submit" className="cash-check-save" loading={busy} disabled={!text.trim()}>{t('k162.saveCheck')}</Button>
      </form>
      {error && <Notice kind="err" style={{ marginTop: 10 }}>{error}</Notice>}
      {typed && <div className="no-print"><CheckResult diff={Number(d.closing) - v} book={Number(d.closing)} /></div>}
      {/* on paper: the month's latest check, not a figure that is only being typed */}
      {k && (
        <div className="print-only">
          <CheckResult diff={Number(k.diff)} book={Number(k.book)} />
          <div className="small muted" style={{ marginTop: 8 }}>{[t('k162.checkedBy', { who: k.by || '—', when: fmtDateTime(k.at, lang, timezone), date: fmtDate(k.as_of, lang), amount: rp(k.statement) }), k.note].filter(Boolean).join(' ')}</div>
        </div>
      )}

      <div className="no-print">
        <h3 className="cash-checks-title">{t('k163.title')}</h3>
        {listError && <Notice kind="err">{errorText(listError, t)}</Notice>}
        {list && list.length === 0 && <div className="small muted">{t('k163.none')}</div>}
        {list && list.length > 0 && (
          <div className="table cash-checks">
            <table>
              <thead><tr><th>{t('k163.when')}</th><th>{t('k163.asOf')}</th><th className="num">{t('k163.book')}</th><th className="num">{t('k163.bank')}</th><th>{t('k163.result')}</th></tr></thead>
              <tbody>
                {(all ? list : list.slice(0, FEW)).map((x) => (
                  <tr key={x.id} className={`clickrow ${x.void_at ? 'cash-void' : ''}`} onClick={() => setOpen(x.id)}>
                    <td className="c-when"><button type="button" className="linkbtn" onClick={(e) => { e.stopPropagation(); setOpen(x.id) }}>{fmtDateTime(x.at, lang, timezone)}</button><div className="small muted">{x.by || t('k162.system')}</div></td>
                    <td className="c-asof nowrap" data-label={t('k163.asOf')}>{fmtDate(x.as_of, lang)}</td>
                    <td className="num c-book" data-label={t('k163.book')}><span className="cash-amt">{rp(x.book)}</span></td>
                    <td className="num c-bank" data-label={t('k163.bank')}><span className="cash-amt">{rp(x.statement)}</span></td>
                    <td className="c-result">
                      {x.void_at ? <Badge color="red">{t('k162.voided')}</Badge> : <DiffBadge diff={x.book - x.statement} />}
                      {changedSince(x) && <div className="small cash-since">{sinceText(x, t)}</div>}
                      {x.note && <div className="small muted cash-check-note">{x.note}</div>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        {list && list.length > FEW && <button type="button" className="linkbtn small" style={{ marginTop: 8 }} onClick={() => setAll(!all)}>{all ? t('k163.fewer') : t('k163.all', { n: list.length })}</button>}
      </div>
      {shown && <CheckModal key={shown.id} x={shown} onClose={() => setOpen(null)} onSaved={() => { setOpen(null); onSaved() }} />}
    </Card>
  )
}

const DiffBadge = ({ diff }) => {
  const { t } = useT()
  return diff === 0 ? <Badge color="green">{t('k163.match')}</Badge> : <Badge color="amber">{t('k163.diff', { amount: rp(Math.abs(diff)) })}</Badge>
}
// The book for that day isn't what it was when it was checked: a line was written, changed or cancelled since
const changedSince = (x) => !x.void_at && x.book_now != null && Number(x.book_now) !== Number(x.book)
const sinceText = (x, t) => {
  const diff = x.book_now - x.statement
  return diff === 0 ? t('k163.nowMatch', { book: rp(x.book_now) }) : t('k163.nowDiff', { book: rp(x.book_now), amount: rp(Math.abs(diff)) })
}

// One check in full, and cancelling it (it stays in the list, crossed out)
function CheckModal({ x, onClose, onSaved }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const toast = useToast()
  const [ask, setAsk] = useState(false)
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  async function run(fn, args, done) {
    setBusy(true); setError(null)
    const { error: err } = await supabase.rpc(fn, args)
    setBusy(false)
    if (err) setError(errorText(err, t)); else { toast(t(done)); onSaved() }
  }
  return (
    <Modal open title={t('k163.one', { date: fmtDate(x.as_of, lang) })} onClose={onClose}>
      {x.void_at ? <Notice kind="warn">{t('k162.voidOwner', { who: x.void_by || '—', when: fmtDateTime(x.void_at, lang, timezone), why: x.void_reason || '—' })}</Notice>
        : <CheckResult diff={x.book - x.statement} book={Number(x.book)} />}
      {changedSince(x) && <Notice kind="info" style={{ marginTop: 10 }}>{t('k163.since')} {sinceText(x, t)}</Notice>}
      <div className="cash-dl">
        <span>{t('k163.when')}</span><b>{fmtDateTime(x.at, lang, timezone)} · {x.by || t('k162.system')}</b>
        <span>{t('k163.bookThen')}</span><b>{rp(x.book)}</b>
        <span>{t('k163.bankThen')}</span><b>{rp(x.statement)}</b>
        {x.note && <><span>{t('k163.noteShort')}</span><b>{x.note}</b></>}
      </div>
      {error && <Notice kind="err" style={{ marginTop: 10 }}>{error}</Notice>}
      {x.void_at ? <Button loading={busy} onClick={() => run('cash_check_restore', { p_id: x.id }, 'k163.restored')}>{t('k162.restore')}</Button>
        : ask ? (
          <div className="adjustbox">
            <Textarea label={t('k162.whyCancel')} rows={2} value={reason} maxLength={200} onChange={(e) => setReason(e.target.value)} />
            <div className="row" style={{ gap: 8, marginTop: 8, justifyContent: 'flex-end' }}>
              <Button onClick={() => setAsk(false)}>{t('common.back')}</Button>
              <Button variant="danger" className="solid" loading={busy} disabled={reason.trim().length < 3} onClick={() => run('cash_check_void', { p_id: x.id, p_reason: reason }, 'k163.cancelled')}>{t('k163.cancel')}</Button>
            </div>
          </div>
        ) : <button type="button" className="linkbtn small cash-danger" onClick={() => setAsk(true)}>{t('k163.cancel')}</button>}
    </Modal>
  )
}

function CheckResult({ diff, book }) {
  const { t } = useT()
  return diff === 0
    ? <Notice kind="ok" style={{ marginTop: 10 }}><b>{t('k162.match')}</b> {t('k162.matchText', { amount: rp(book) })}</Notice>
    : <Notice kind="warn" style={{ marginTop: 10 }}><b>{t('k162.diff', { amount: rp(Math.abs(diff)) })}</b> {t(diff > 0 ? 'k162.diffOut' : 'k162.diffIn')}</Notice>
}

// "Atur pilihan Untuk apa": rename a choice (every line with it follows) or hide it (the lines keep it)
function ChoicesModal({ d, onClose, onSaved }) {
  const { t } = useT()
  const [side, setSide] = useState('out')
  const [edit, setEdit] = useState(null) // { id, name }
  const [fresh, setFresh] = useState('')
  const [error, setError] = useState(null)
  const [busy, setBusy] = useState(false)
  async function run(fn, args, done) {
    setBusy(true); setError(null)
    const { error: err } = await supabase.rpc(fn, args)
    setBusy(false)
    if (err) setError(errorText(err, t)); else { done?.(); onSaved() }
  }
  const list = d.categories.filter((c) => c.direction === side)
  return (
    <Modal open title={t('k162.manageTitle')} onClose={onClose} footer={<Button variant="primary" onClick={onClose}>{t('common.close')}</Button>}>
      <div className="seg" role="group">
        {['out', 'in'].map((x) => <button key={x} type="button" className={`seg-btn ${side === x ? 'on' : ''}`} onClick={() => { setSide(x); setEdit(null); setError(null) }}>{t(x === 'in' ? 'k162.moneyIn' : 'k162.moneyOut')}</button>)}
      </div>
      <div className="cash-choices">
        {list.map((c) => (
          <div key={c.id} className={`cash-choice ${c.active ? '' : 'off'}`}>
            {edit?.id === c.id ? (
              <form className="row" style={{ gap: 8, flex: 1 }} onSubmit={(e) => { e.preventDefault(); run('cash_category_save', { p_id: c.id, p_name: edit.name, p_active: c.active }, () => setEdit(null)) }}>
                <input className="input" autoFocus value={edit.name} maxLength={40} aria-label={t('k162.for')} onChange={(e) => setEdit({ id: c.id, name: e.target.value })} />
                <Button type="submit" size="sm" variant="primary" loading={busy}>{t('common.save')}</Button>
                <Button size="sm" onClick={() => setEdit(null)}>{t('common.cancel')}</Button>
              </form>
            ) : (
              <>
                <span className="cash-choice-name">{c.name}</span>
                <span className="small muted">{c.used ? t('k162.used', { n: c.used }) : t('k162.unused')}{!c.active && ` · ${t('k162.hidden')}`}</span>
                <span className="cash-choice-act">
                <button type="button" className="linkbtn small" onClick={() => { setError(null); setEdit({ id: c.id, name: c.name }) }} aria-label={`${t('k162.rename')}: ${c.name}`}>{t('k162.rename')}</button>
                <button type="button" className="linkbtn small" disabled={busy} onClick={() => run('cash_category_save', { p_id: c.id, p_name: c.name, p_active: !c.active })} aria-label={`${t(c.active ? 'k162.hide' : 'k162.show')}: ${c.name}`}>{t(c.active ? 'k162.hide' : 'k162.show')}</button>
                </span>
              </>
            )}
          </div>
        ))}
      </div>
      <form className="row" style={{ gap: 8, marginTop: 10 }} onSubmit={(e) => { e.preventDefault(); if (fresh.trim()) run('cash_category_get', { p_direction: side, p_name: fresh }, () => setFresh('')) }}>
        <input className="input" value={fresh} maxLength={40} placeholder={t('k162.freshPh')} aria-label={t('k162.fresh')} onChange={(e) => setFresh(e.target.value)} />
        <Button type="submit" icon="plus" loading={busy} disabled={fresh.trim().length < 2}>{t('k162.add')}</Button>
      </form>
      {error && <Notice kind="err" style={{ marginTop: 10 }}>{error}</Notice>}
      <div className="hint">{t('k162.manageHint')}</div>
    </Modal>
  )
}

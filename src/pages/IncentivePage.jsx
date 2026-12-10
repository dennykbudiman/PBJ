import React, { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { Page } from '../components/Layout'
import { Badge, Button, Modal, Notice, PageHead, Textarea, useConfirm, useToast } from '../components/ui'
import PrintedBy from '../components/PrintedBy'
import { useOwnerAdmin } from '../components/Paperwork'
import { useShop } from '../context/ShopContext'
import { useT } from '../lib/i18n'
import { supabase, errorText } from '../lib/supabase'
import { fmtDate, fmtDateTime, jobNo, num, rp } from '../lib/format'
import { shopToday } from '../lib/customers'

// Item 62 (update 154b): Insentif, a top-level tab for Pemilik/Admin (Denny, 1 Dec: "Seperate top level tab").
// Per person per month: the checked bookings (strike one out after a spot-check call), the documents with errors,
// the amounts; Kunci bulan keeps a month's numbers. Price watch is information only.

export const ERROR_CODES = ['no_km', 'no_mechanic', 'part_zero', 'typed_part', 'cost_zero', 'not_on_job', 'no_nota', 'nota_late']
const monthName = (m, lang) => new Date(`${String(m).slice(0, 7)}-01T00:00:00Z`).toLocaleDateString(lang === 'en' ? 'en-GB' : 'id-ID', { month: 'long', year: 'numeric', timeZone: 'UTC' })
const pct = (v) => (v == null ? '—' : `${num(v, 1)}%`)

// why a booking didn't count
export function bookingWhy(b, t) {
  const r = []
  if (!b.ok_status) r.push(t('u62.why.status'))
  if (!b.ok_ahead) r.push(t('u62.why.late'))
  if (!b.ok_no_open) r.push(t('u62.why.open'))
  if (!b.ok_contacted) r.push(t('u62.why.contacted'))
  if (!b.ok_arrived) r.push(t('u62.why.arrived'))
  return r.join(', ')
}
export function errorText62(e, t) {
  const what = e.what ? ` "${e.what}"` : ''
  return t(`u62.err.${e.code}`, { what, days: e.days })
}
export function docLabel(d, t) {
  if (d.kind === 'invoice') return d.invoice_no ? d.invoice_no : `#${jobNo(d.job_number)}`
  return `${t(d.kind === 'po_order' ? 'u62.doc.po' : 'u62.doc.receive')} ${d.po_number || ''}`
}
export const docLink = (d) => (d.kind === 'invoice' ? (d.ro_id ? `/jobs/${d.ro_id}` : null) : d.po_id ? `/inventory/purchase-orders/${d.po_id}` : null)

export default function IncentivePage() {
  const { t, lang } = useT()
  const toast = useToast()
  const [confirm, confirmEl] = useConfirm()
  const ownerAdmin = useOwnerAdmin()
  const { timezone } = useShop()
  const today = shopToday(timezone)
  const [month, setMonth] = useState(today.slice(0, 7))
  const [d, setD] = useState(null)
  const [err, setErr] = useState(null)
  const [missing, setMissing] = useState([])
  const [v, setV] = useState(0)
  const [strike, setStrike] = useState(null)
  const reload = () => setV((x) => x + 1)
  useEffect(() => {
    if (!ownerAdmin) return undefined
    let live = true
    setErr(null)
    supabase.rpc('incentive_month', { p_month: `${month}-01` }).then(({ data, error }) => { if (live) { setD(data); setErr(error) } })
    supabase.rpc('pt_notas', { p_month: `${month}-01` }).then(({ data }) => { if (live) setMissing(data?.missing || []) })
    return () => { live = false }
  }, [month, v, ownerAdmin])

  if (!ownerAdmin) return <Page><Notice kind="warn">{t('err.permission')}</Notice></Page>
  const shift = (n) => { const [y, m] = month.split('-').map(Number); setMonth(new Date(Date.UTC(y, m - 1 + n, 1)).toISOString().slice(0, 7)) }
  const label = monthName(`${month}-01`, lang)
  const rules = d?.settings
  async function lock(on) {
    const ok = await confirm(on
      ? { title: t('u62.lockTitle', { month: label }), text: t('u62.lockText'), yes: t('u62.lock') }
      : { title: t('u62.unlockTitle', { month: label }), text: t('u62.unlockText'), yes: t('u62.unlock'), danger: true })
    if (ok !== true) return
    const { error } = await supabase.rpc('incentive_lock', { p_month: `${month}-01`, p_lock: on })
    if (error) toast(errorText(error, t), 'err'); else { toast(on ? t('u62.locked') : t('u62.unlocked')); reload() }
  }
  async function unstrike(b) {
    const { error } = await supabase.rpc('incentive_strike', { p_appointment: b.appointment_id, p_reason: null })
    if (error) toast(errorText(error, t), 'err'); else reload()
  }

  return (
    <Page>
      <div className="no-print">
        <PageHead title={t('u62.tabTitle')} sub={t('u62.tabSub')} actions={
          <div className="row wrap" style={{ gap: 6 }}>
            <Button size="sm" icon="chevronLeft" onClick={() => shift(-1)} aria-label={t('u142.prevMonth')} />
            <input type="month" className="input" style={{ width: 160 }} value={month} max={today.slice(0, 7)} onChange={(e) => e.target.value && setMonth(e.target.value)} aria-label={t('u142.month')} />
            <Button size="sm" icon="chevronRight" onClick={() => shift(1)} disabled={month >= today.slice(0, 7)} aria-label={t('u142.nextMonth')} />
            <Button size="sm" icon="print" onClick={() => window.print()} disabled={!d}>{t('u142.print')}</Button>
            {d && !d.locked && d.can_lock && <Button variant="primary" icon="lock" onClick={() => lock(true)}>{t('u62.lockMonth', { month: label })}</Button>}
            {d?.locked && <Button onClick={() => lock(false)}>{t('u62.unlock')}</Button>}
          </div>
        } />
      </div>
      <div className="print-only print-title"><h1>{t('u62.tabTitle')}</h1><div>{label}</div></div>
      {err && <Notice kind="err">{errorText(err, t)}</Notice>}
      {!d ? !err && <div className="muted">{t('common.loading')}</div> : (
        <>
          <Notice kind="info" style={{ marginBottom: 12 }}>
            {d.locked ? t('u62.lockedNote', { at: fmtDateTime(d.locked.at, lang, timezone), by: d.locked.by || '—' })
              : rules?.paper_mode ? t('u62.paperNote') : t('u62.openNote')}
            {rules?.updated_at && !d.locked && <> · {t('u62.rulesChanged', { date: fmtDate(rules.updated_at, lang, timezone) })}</>}
          </Notice>
          {d.people.length === 0 ? (
            <section className="card"><div className="muted">{t('u62.nobody')} <Link to="/settings#set-incentive">{t('u62.toSettings')}</Link></div></section>
          ) : (
            <section className="card" style={{ marginBottom: 16 }}>
              <div className="table compact flush print-table">
                <table>
                  <thead><tr><th>{t('u62.col.staff')}</th><th className="num">{t('u62.col.bookings')}</th><th className="num">{t('u62.col.bookingPay')}</th>
                    <th className="num">{t('u62.col.docs')}</th><th className="num">{t('u62.col.wrong')}</th><th className="num">{t('u62.col.cleanPay')}</th><th className="num">{t('u62.col.total')}</th></tr></thead>
                  <tbody>
                    {d.people.map((p) => (
                      <tr key={p.user_id}>
                        <td><a href={`#p-${p.user_id}`}><b>{p.name}</b></a></td>
                        <td className="num nowrap">{p.bookings} / {p.bookings_all}{p.spike && <> <Badge color="red">{t('u62.spike', { n: num(p.prev_bookings ? p.bookings / p.prev_bookings : 0, 1) })}</Badge></>}</td>
                        <td className="num nowrap">{rp(p.booking_amount)}{!p.rules?.uncapped && Number(p.booking_full) > Number(p.booking_amount) && <div className="small muted">{t('u62.capped')}</div>}</td>
                        <td className="num">{p.docs}</td>
                        <td className="num nowrap">{p.error_docs} ({pct(p.error_rate)})</td>
                        <td className="num nowrap">{rp(p.clean_amount)}</td>
                        <td className="num nowrap"><b>{rp(p.total)}</b></td>
                      </tr>
                    ))}
                    <tr className="pt-total"><td>{t('u154.total')}</td><td /><td className="num nowrap">{rp(d.people.reduce((a, p) => a + Number(p.booking_amount), 0))}</td><td /><td />
                      <td className="num nowrap">{rp(d.people.reduce((a, p) => a + Number(p.clean_amount), 0))}</td><td className="num nowrap">{rp(d.people.reduce((a, p) => a + Number(p.total), 0))}</td></tr>
                  </tbody>
                </table>
              </div>
              {rules && <div className="hint">{t('u62.rulesLine', { amount: rp(rules.booking_amount), cap: rules.booking_uncapped ? t('u62.noCap') : rp(rules.booking_cap), clean: rp(rules.clean_amount), rate: num(rules.clean_max_rate, 1) })}</div>}
            </section>
          )}

          {d.people.map((p) => (
            <section key={p.user_id} id={`p-${p.user_id}`} className="card inc-person" style={{ marginBottom: 16 }}>
              <div className="row wrap" style={{ gap: 8, marginBottom: 8 }}>
                <h2 style={{ margin: 0 }}>{t('u62.bookingsOf', { name: p.name })}</h2>
                <div className="spacer" />
                <span className="small muted">{t('u62.bookingCounts', { all: p.bookings_all, n: p.bookings, struck: (p.booking_list || []).filter((b) => b.struck).length })}</span>
              </div>
              {(p.booking_list || []).length === 0 ? <div className="muted small">{t('u62.noBookings')}</div> : (
                <div className="table compact flush print-table">
                  <table>
                    <thead><tr><th>{t('u62.col.booked')}</th><th>{t('u62.col.made')}</th><th>{t('u62.col.vehicle')}</th><th>{t('u62.col.contacted')}</th><th>{t('u62.col.came')}</th><th>{t('u62.col.status')}</th><th className="no-print" /></tr></thead>
                    <tbody>
                      {p.booking_list.map((b) => (
                        <tr key={b.appointment_id} className={b.counts ? '' : 'dim'}>
                          <td className="nowrap" style={b.struck ? { textDecoration: 'line-through' } : null}>{fmtDateTime(b.start_time, lang, timezone)}</td>
                          <td className="nowrap">{fmtDateTime(b.created_at, lang, timezone)}</td>
                          <td>{b.plate}{b.company && <span className="small muted"> · {b.company}</span>}</td>
                          <td>{b.contacted_name ? <>{b.contacted_name}<div className="small muted">{fmtDateTime(b.contacted_at, lang, timezone)}</div></> : '—'}</td>
                          <td>{b.ok_arrived ? '✓' : '✗'}</td>
                          <td>{b.struck ? <><Badge color="red">{t('u62.struck')}</Badge><div className="small muted">"{b.strike_reason}"</div></>
                            : b.counts ? <Badge color="green">{t('u62.counts')}</Badge> : <span className="small">{t('u62.notCounted', { why: bookingWhy(b, t) })}</span>}</td>
                          <td className="no-print nowrap">
                            {!d.locked && (b.struck ? <button type="button" className="linkbtn small" onClick={() => unstrike(b)}>{t('u62.unstrike')}</button>
                              : b.counts ? <button type="button" className="linkbtn small" onClick={() => setStrike(b)}>{t('u62.strike')}</button> : null)}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
              <div className="row wrap" style={{ gap: 16, alignItems: 'flex-start', marginTop: 12 }}>
                <div style={{ flex: '1 1 300px' }}>
                  <div className="sectionlabel">{t('u62.byType')}</div>
                  <div className="kvlist">
                    {ERROR_CODES.map((c) => <div key={c}><span>{t(`u62.type.${c}`)}</span><b>{p.error_counts?.[c] || 0}</b></div>)}
                  </div>
                </div>
                <div style={{ flex: '2 1 420px', minWidth: 0 }}>
                  <div className="sectionlabel">{t('u62.errorDocs', { n: p.error_docs, of: p.docs })}</div>
                  {(p.error_list || []).length === 0 ? <div className="muted small">{t('u62.noErrors')}</div> : (
                    <div className="table compact flush print-table">
                      <table>
                        <thead><tr><th>{t('u62.col.doc')}</th><th>{t('u62.col.date')}</th><th>{t('u62.col.errors')}</th></tr></thead>
                        <tbody>
                          {p.error_list.map((e, i) => (
                            <tr key={i}>
                              <td className="nowrap">{docLink(e) ? <Link to={docLink(e)}>{docLabel(e, t)}</Link> : docLabel(e, t)}</td>
                              <td className="nowrap">{fmtDate(e.issued_at, lang, timezone)}</td>
                              <td className="small">{e.errors.map((x) => errorText62(x, t)).join('; ')}</td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  )}
                </div>
              </div>
            </section>
          ))}

          <div className="row wrap" style={{ gap: 16, alignItems: 'flex-start' }}>
            <section className="card" style={{ flex: '1 1 380px' }}>
              <h2>{t('u62.missingTitle')}</h2>
              {missing.length === 0 ? <div className="muted small">{t('u62.missingNone')}</div> : missing.map((m) => (
                <div key={m.receive_id} className="small" style={{ marginBottom: 4 }}>
                  <Link to={`/inventory/purchase-orders/${m.po_id}`}>PO {m.po_number}</Link> · {m.supplier} · {fmtDate(m.delivered_on, lang)} · "{m.reason}"
                </div>
              ))}
            </section>
            <section className="card" style={{ flex: '1 1 420px' }}>
              <h2>{t('u62.priceWatch')} <span className="small muted" style={{ fontWeight: 600 }}>{t('u62.infoOnly')}</span></h2>
              {(d.price_watch || []).length === 0 ? <div className="muted small">{t('u62.priceNone')}</div> : (
                <div className="table compact flush print-table">
                  <table>
                    <thead><tr><th>{t('inv.col.part')}</th><th>PO</th><th className="num">{t('u62.col.now')}</th><th className="num">{t('u62.col.last')}</th><th className="num">{t('u62.col.up')}</th></tr></thead>
                    <tbody>
                      {d.price_watch.map((x) => (
                        <tr key={x.line_id}><td>{x.name}<div className="small muted">{x.supplier}</div></td>
                          <td className="nowrap"><Link to={`/inventory/purchase-orders/${x.po_id}`}>{x.po_number}</Link></td>
                          <td className="num nowrap">{rp(x.cost)}</td><td className="num nowrap">{rp(x.last_cost)}</td>
                          <td className="num nowrap warn-text"><b>+{num(x.pct, 1)}%</b></td></tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
              <div className="hint">{t('u62.priceHint', { pct: num(rules?.price_watch_pct ?? 10, 0) })}</div>
            </section>
          </div>
          <div className="print-only"><PrintedBy lang={lang} timezone={timezone} /></div>
        </>
      )}
      {strike && <StrikeModal booking={strike} onClose={() => setStrike(null)} onDone={() => { setStrike(null); reload() }} />}
      {confirmEl}
    </Page>
  )
}

function StrikeModal({ booking, onClose, onDone }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const [reason, setReason] = useState('')
  const [fail, setFail] = useState(null)
  const [busy, setBusy] = useState(false)
  async function save() {
    if (!reason.trim()) return setFail(t('u62.strikeNeedsReason'))
    setBusy(true)
    const { error } = await supabase.rpc('incentive_strike', { p_appointment: booking.appointment_id, p_reason: reason.trim() })
    setBusy(false)
    if (error) return setFail(errorText(error, t))
    onDone()
  }
  return (
    <Modal open title={t('u62.strikeTitle')} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('u62.strike')}</Button></>}>
      <div className="small" style={{ marginBottom: 8 }}>{booking.plate} · {fmtDateTime(booking.start_time, lang, timezone)} · {t('u62.col.contacted')}: {booking.contacted_name || '—'}</div>
      <Textarea label={t('u62.strikeReason')} rows={2} maxLength={300} value={reason} onChange={(e) => { setReason(e.target.value); setFail(null) }} error={fail} autoFocus placeholder={t('u62.strikePh')} />
    </Modal>
  )
}

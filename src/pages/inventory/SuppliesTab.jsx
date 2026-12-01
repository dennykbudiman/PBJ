import React, { useEffect, useMemo, useState } from 'react'
import { useAuth } from '../../context/AuthContext'
import { useShop } from '../../context/ShopContext'
import { Badge, Button, Empty, Input, Modal, Notice, PageHead, Select, useConfirm, useToast } from '../../components/ui'
import PrintedBy from '../../components/PrintedBy'
import { nameKey, payerBookLabel, payerOf, bookOf } from '../../lib/books'
import { shopToday } from '../../lib/customers'
import { downloadCsv } from '../../lib/reports'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { fmtDate, num, readAmount, rp } from '../../lib/format'

// Inventory → Bahan bengkel (update 152, item 57; Denny 20–30 Nov): small shop supplies (majun, sarung tangan, grease
// pails …) are entered as receipts, not catalog parts. A month's receipts are split over the books by the vehicles
// counting at the end of the month; each book gets one line a month on its Tagihan bulanan, owed to the PT · book
// that paid. Tandai lunas per book (Owner/Admin, once the month is over); a month with payments is locked.
const bkey = (payer, book) => `${nameKey(payer)}|${nameKey(book)}`
const monthName = (m, lang) => new Date(`${String(m).slice(0, 7)}-01T00:00:00Z`).toLocaleDateString(lang === 'en' ? 'en-GB' : 'id-ID', { month: 'long', year: 'numeric', timeZone: 'UTC' })

export default function SuppliesTab({ data, canPay }) {
  const { t, lang } = useT()
  const toast = useToast()
  const [confirm, confirmEl] = useConfirm()
  const { roleName } = useAuth()
  const ownerAdmin = roleName === 'Owner' || roleName === 'Admin'
  const { timezone, settings } = useShop()
  const today = shopToday(timezone)
  // opens on last month: the month whose split is being settled
  const [month, setMonth] = useState(() => {
    const [y, m] = today.split('-').map(Number)
    return new Date(Date.UTC(y, m - 2, 1)).toISOString().slice(0, 7)
  })
  const [res, setRes] = useState(null)
  const [version, setVersion] = useState(0)
  const [edit, setEdit] = useState(null)        // { row? } purchase form
  const [payFor, setPayFor] = useState(null)    // a share to mark paid
  const [showVehicles, setShowVehicles] = useState(false)
  const reload = () => setVersion((v) => v + 1)
  useEffect(() => {
    let live = true
    setRes(null)
    supabase.rpc('supplies_split', { p_month: `${month}-01` }).then((r) => { if (live) setRes(r) })
    return () => { live = false }
  }, [month, version])
  const d = res?.data
  const shift = (n) => {
    const [y, m] = month.split('-').map(Number)
    setMonth(new Date(Date.UTC(y, m - 1 + n, 1)).toISOString().slice(0, 7))
  }
  const fromMonth = String(d?.from || '2026-11-01').slice(0, 7)
  const beforeStart = month < fromMonth
  const locked = !!d?.paid
  const canEditMonth = !!d && canPay && !locked && !beforeStart && month <= today.slice(0, 7)
  const canFix = !!d && ownerAdmin && !locked && !beforeStart && month <= today.slice(0, 7)

  // the books (PT · book) of companies that pay suppliers directly: who can be the payer of a purchase
  const books = useMemo(() => {
    const m = new Map()
    for (const c of data.customers || []) if (c.paid_direct && c.active !== false) m.set(bkey(payerOf(c), bookOf(c)), { payer: payerOf(c), book: bookOf(c) })
    return [...m.values()].sort((a, b) => payerBookLabel(a.payer, a.book).localeCompare(payerBookLabel(b.payer, b.book)))
  }, [data.customers])

  // shares grouped per payer (the PT · book that bought): its own share nets out
  const groups = useMemo(() => {
    const out = new Map()
    for (const s of d?.shares || []) {
      const k = bkey(s.to_payer, s.to_book)
      if (!out.has(k)) out.set(k, { payer: s.to_payer, book: s.to_book, bought: Number(s.bought) || 0, rows: [], own: null })
      const g = out.get(k)
      if (s.self) g.own = s; else g.rows.push(s)
    }
    return [...out.values()]
  }, [d])
  const byBook = useMemo(() => {
    const m = new Map()
    for (const v of d?.vehicles || []) {
      const k = bkey(v.payer, v.book)
      if (!m.has(k)) m.set(k, [])
      m.get(k).push(v)
    }
    return m
  }, [d])

  async function removePurchase(p) {
    const ok = await confirm({ title: t('u152.delTitle'), text: t('u152.delText', { amount: rp(p.amount), date: fmtDate(p.bought_on, lang) }), yes: t('common.delete'), danger: true })
    if (ok !== true) return
    const { error } = await supabase.from('supplies_purchases').delete().eq('id', p.id)
    if (error) toast(errorText(error, t), 'err'); else { toast(t('u152.deleted')); reload() }
  }
  async function unpay(p) {
    const ok = await confirm({ title: t('u145.unpayTitle'), text: t('u145.unpayText', { amount: rp(p.amount), date: fmtDate(p.paid_on, lang) }), yes: t('u145.unpayYes'), danger: true })
    if (ok !== true) return
    const { error } = await supabase.rpc('supplies_payment_delete', { p_id: p.id })
    if (error) toast(errorText(error, t), 'err'); else { toast(t('u145.unpaid')); reload() }
  }
  async function fix(v, counts) {
    const { error } = await supabase.rpc('supplies_fix_vehicle', { p_month: `${month}-01`, p_vehicle: v.vehicle_id, p_counts: counts })
    if (error) toast(errorText(error, t), 'err'); else reload()
  }
  function csv() {
    const head = [t('u152.col.kind'), t('u152.col.date'), t('u152.col.shop'), t('u152.col.paidBy'), t('u152.col.book'), t('u152.col.vehicles'), t('u152.col.share'), t('u152.col.paid'), t('u152.col.open'), t('u152.col.note')]
    const rows = []
    for (const p of d?.purchases || []) rows.push([t('u152.csv.purchase'), p.bought_on, p.shop || '', payerBookLabel(p.payer, p.book), '', null, Number(p.amount), null, null, p.note || ''])
    for (const s of d?.shares || []) rows.push([s.self ? t('u152.csv.ownShare') : t('u152.csv.share'), `${month}-01`, '', payerBookLabel(s.to_payer, s.to_book), payerBookLabel(s.payer, s.book),
      `${s.vehicles}/${s.total_vehicles}`, Number(s.share), Number(s.paid), Number(s.open), ''])
    downloadCsv(`bahan-bengkel-${month}.csv`, head, rows)
  }

  const label = monthName(`${month}-01`, lang)
  return (
    <>
      <div className="no-print">
        <PageHead title={t('u152.title')} sub={t('u152.sub')} actions={
          <div className="row wrap" style={{ gap: 6 }}>
            <Button size="sm" icon="chevronLeft" onClick={() => shift(-1)} aria-label={t('u142.prevMonth')} />
            <input type="month" className="input" style={{ width: 160 }} value={month} onChange={(e) => e.target.value && setMonth(e.target.value)} aria-label={t('u142.month')} />
            <Button size="sm" icon="chevronRight" onClick={() => shift(1)} aria-label={t('u142.nextMonth')} />
            <Button size="sm" onClick={csv} disabled={!d?.purchases?.length}>{t('u145.csv')}</Button>
            <Button size="sm" icon="print" onClick={() => window.print()} disabled={!d}>{t('u142.print')}</Button>
            {canEditMonth && <Button variant="primary" icon="plus" onClick={() => setEdit({})}>{t('u152.add')}</Button>}
          </div>
        } />
      </div>
      <div className="print-only print-title">
        <div className="small">{settings?.shop_name || settings?.legal_name}</div>
        <h1>{t('u152.title')}{d?.provisional && ` · ${t('u151.provisional')}`}</h1>
        <div>{label}</div>
      </div>
      {res?.error && <Notice kind="err">{errorText(res.error, t)}</Notice>}
      {!res ? <div className="muted">{t('common.loading')}</div> : !d ? null : beforeStart ? (
        <div className="card"><Empty icon="receipt" title={t('u152.beforeTitle')}>{t('u152.beforeText', { month: monthName(d.from, lang) })}</Empty></div>
      ) : (
        <>
          {d.provisional && <div style={{ marginBottom: 12 }}><Notice kind="warn">{t('u152.provisionalNote')}</Notice></div>}
          {locked && <div style={{ marginBottom: 12 }}><Notice kind="info">{t('u152.lockedNote')}</Notice></div>}

          {/* 1 · what was bought */}
          <section className="card" style={{ marginBottom: 16 }}>
            <div className="row wrap" style={{ gap: 8, marginBottom: 8 }}>
              <h2 style={{ margin: 0 }}>{t('u152.bought', { month: label })}</h2>
              <div className="spacer" /><b>{rp(d.total)}</b>
            </div>
            {d.purchases.length === 0 ? <div className="muted">{t('u152.noPurchases')}</div> : (
              <div className="table compact flush">
                <table>
                  <thead><tr><th>{t('u152.col.date')}</th><th>{t('u152.col.shop')}</th><th>{t('u152.col.paidBy')}</th><th className="num">{t('inv.col.amount')}</th>{canEditMonth && <th className="no-print" />}</tr></thead>
                  <tbody>
                    {d.purchases.map((p) => (
                      <tr key={p.id}>
                        <td className="nowrap">{fmtDate(p.bought_on, lang)}</td>
                        <td>{p.shop || <span className="muted">—</span>}{p.note && <div className="small muted">{p.note}</div>}</td>
                        <td className="small">{payerBookLabel(p.payer, p.book)}</td>
                        <td className="num nowrap">{rp(p.amount)}</td>
                        {canEditMonth && (
                          <td className="nowrap no-print">
                            <button type="button" className="linkbtn small" onClick={() => setEdit({ row: p })}>{t('common.edit')}</button>{' · '}
                            <button type="button" className="linkbtn small" onClick={() => removePurchase(p)}>{t('common.delete')}</button>
                          </td>
                        )}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          {/* 2 · the split: what each book owes the PT · book that paid */}
          <section className="card" style={{ marginBottom: 16 }}>
            <h2 style={{ margin: '0 0 8px' }}>{t('u152.split')}</h2>
            {d.purchases.length > 0 && !(d.shares || []).length && <Notice kind="warn">{t('u152.noVehicles')}</Notice>}
            {groups.map((g) => (
              <div key={bkey(g.payer, g.book)} className="pt-group" style={{ marginBottom: 14 }}>
                <div className="row wrap pt-grouphead" style={{ gap: 8 }}>
                  <b>{t('u152.paidByHead', { who: payerBookLabel(g.payer, g.book) })}</b>
                  <span className="small muted">{t('u152.boughtAmount', { amount: rp(g.bought) })}</span>
                  {g.own && <span className="small muted">{t('u152.ownShare', { amount: rp(g.own.share), n: g.own.vehicles })}</span>}
                </div>
                <div className="table compact flush">
                  <table>
                    <thead><tr><th>{t('u152.col.book')}</th><th className="num">{t('u152.col.vehicles')}</th><th className="num">{t('u152.col.share')}</th><th className="num">{t('u152.col.paid')}</th><th className="num">{t('u152.col.open')}</th><th className="no-print" /></tr></thead>
                    <tbody>
                      {g.rows.map((s) => (
                        <tr key={bkey(s.payer, s.book)}>
                          <td>{payerBookLabel(s.payer, s.book)}</td>
                          <td className="num">{s.vehicles}/{s.total_vehicles}</td>
                          <td className="num nowrap">{rp(s.share)}</td>
                          <td className="num nowrap">{Number(s.paid) > 0 ? rp(s.paid) : <span className="muted">—</span>}</td>
                          <td className="num nowrap">{Number(s.open) > 0 ? <b>{rp(s.open)}</b> : <Badge color="green">{t('u145.drumPaidUp')}</Badge>}</td>
                          <td className="no-print nowrap">
                            {ownerAdmin && d.can_pay && Number(s.open) > 0 && <Button size="sm" onClick={() => setPayFor(s)}>{t('u145.markPaid')}</Button>}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>
            ))}
            {ownerAdmin && !d.can_pay && groups.length > 0 && <div className="hint no-print">{t('u152.payAfter')}</div>}
          </section>

          {/* 3 · the count per book at the end of the month */}
          <section className="card" style={{ marginBottom: 16 }}>
            <div className="row wrap" style={{ gap: 8, marginBottom: 8 }}>
              <h2 style={{ margin: 0 }}>{t('u152.count', { date: d.provisional ? fmtDate(today, lang) : monthName(`${month}-01`, lang) })}</h2>
              <div className="spacer" />
              <b>{t('u152.countTotal', { n: (d.books || []).reduce((a, b) => a + b.vehicles, 0) })}</b>
            </div>
            <div className="row wrap small" style={{ gap: '4px 16px', marginBottom: 8 }}>
              {(d.books || []).map((b) => <span key={bkey(b.payer, b.book)}>{t('u152.bookCount', { book: payerBookLabel(b.payer, b.book), n: b.vehicles })}{b.left_out > 0 && <span className="muted"> {t('u152.leftOut', { n: b.left_out })}</span>}</span>)}
            </div>
            <button type="button" className="linkbtn small no-print" onClick={() => setShowVehicles((x) => !x)}>{showVehicles ? t('u152.hideVehicles') : t('u152.showVehicles')}</button>
            {showVehicles && [...byBook.entries()].map(([k, list]) => (
              <div key={k} style={{ marginTop: 10 }}>
                <div className="sectionlabel" style={{ marginTop: 0 }}>{payerBookLabel(list[0].payer, list[0].book)}</div>
                <div className="table compact flush">
                  <table><tbody>
                    {list.map((v) => (
                      <tr key={v.vehicle_id}>
                        <td className="nowrap">{v.plate}</td>
                        <td className="small muted">{v.company}</td>
                        <td>{v.counts ? <Badge color="green">{t('u152.counted')}</Badge> : <Badge>{t('u152.notCounted')}</Badge>}{v.fixed && <span className="small muted"> {t('u152.fixed')}</span>}</td>
                        <td className="no-print nowrap">
                          {canFix && (
                            <>
                              <button type="button" className="linkbtn small" onClick={() => fix(v, !v.counts)}>{v.counts ? t('u152.fixOut') : t('u152.fixIn')}</button>
                              {v.fixed && <>{' · '}<button type="button" className="linkbtn small" onClick={() => fix(v, null)}>{t('u152.fixUndo')}</button></>}
                            </>
                          )}
                        </td>
                      </tr>
                    ))}
                  </tbody></table>
                </div>
              </div>
            ))}
            <div className="hint no-print" style={{ marginTop: 8 }}>{t('u152.countHint')}</div>
          </section>

          {/* 4 · payments recorded */}
          {(d.payments || []).length > 0 && (
            <section className="card" style={{ marginBottom: 16 }}>
              <h2 style={{ margin: '0 0 8px' }}>{t('u152.payments')}</h2>
              <div className="table compact flush">
                <table>
                  <thead><tr><th>{t('u145.paidOn')}</th><th>{t('u152.col.from')}</th><th>{t('u152.col.to')}</th><th className="num">{t('inv.col.amount')}</th><th className="no-print" /></tr></thead>
                  <tbody>
                    {d.payments.map((p) => (
                      <tr key={p.id}>
                        <td className="nowrap">{fmtDate(p.paid_on, lang)}{p.method && <div className="small muted">{t(`inv.pay.m.${p.method}`)}{p.reference && ` · ${p.reference}`}</div>}</td>
                        <td>{payerBookLabel(p.payer, p.book)}</td>
                        <td>{payerBookLabel(p.to_payer, p.to_book)}</td>
                        <td className="num nowrap">{rp(p.amount)}</td>
                        <td className="no-print">{ownerAdmin && <button type="button" className="linkbtn small" onClick={() => unpay(p)}>{t('common.delete')}</button>}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          )}
          <div className="hint no-print">{t('u152.hint')}</div>
          <div className="print-only"><PrintedBy lang={lang} timezone={timezone} /></div>
        </>
      )}
      {edit && <PurchaseModal row={edit.row} books={books} month={month} today={today}
        onClose={() => setEdit(null)} onSaved={() => { setEdit(null); reload(); toast(t('u152.saved')) }} />}
      {payFor && <PayModal share={payFor} month={month} today={today} onClose={() => setPayFor(null)} onDone={() => { setPayFor(null); reload(); toast(t('u145.markedPaid')) }} />}
      {confirmEl}
    </>
  )
}

// A receipt: date, shop, total, the PT · book that paid (default PIJ 1, Denny 30 Nov), a short note
function PurchaseModal({ row, books, month, today, onClose, onSaved }) {
  const { t } = useT()
  const defaultBook = () => {
    const pij = books.find((b) => nameKey(b.book) === 'pij 1')
    return pij ? bkey(pij.payer, pij.book) : ''
  }
  const inMonth = today.slice(0, 7) === month ? today : `${month}-01`
  const [f, setF] = useState(row
    ? { date: row.bought_on, shop: row.shop || '', amount: num(row.amount), who: bkey(row.payer, row.book), note: row.note || '' }
    : { date: inMonth, shop: '', amount: '', who: defaultBook(), note: '' })
  const [err, setErr] = useState({})
  const [fail, setFail] = useState(null)
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e?.target ? e.target.value : e }))
  const options = [...books]
  if (row && !books.some((b) => bkey(b.payer, b.book) === bkey(row.payer, row.book))) options.push({ payer: row.payer, book: row.book })
  async function save() {
    const e = {}
    const amount = readAmount(f.amount)
    if (!f.date) e.date = t('u152.errDate')
    if (!(amount > 0)) e.amount = t('u145.errAmount')
    const who = options.find((b) => bkey(b.payer, b.book) === f.who)
    if (!who) e.who = t('u152.errWho')
    setErr(e)
    if (Object.keys(e).length) return
    setBusy(true); setFail(null)
    const vals = { bought_on: f.date, shop: f.shop.trim() || null, amount, payer: who.payer, book: who.book, note: f.note.trim() || null }
    const { error } = row ? await supabase.from('supplies_purchases').update(vals).eq('id', row.id) : await supabase.from('supplies_purchases').insert(vals)
    setBusy(false)
    if (error) return setFail(errorText(error, t))
    onSaved()
  }
  return (
    <Modal open title={row ? t('u152.editTitle') : t('u152.addTitle')} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('common.save')}</Button></>}>
      {fail && <Notice kind="err" style={{ marginBottom: 10 }}>{fail}</Notice>}
      <div className="formgrid">
        <Input label={t('u152.col.date')} type="date" value={f.date} max={today} onChange={set('date')} error={err.date} />
        <Input label={t('u152.receiptTotal')} value={f.amount} onChange={set('amount')} prefix="Rp" inputMode="numeric" error={err.amount} />
      </div>
      <Input label={t('u152.col.shop')} value={f.shop} onChange={set('shop')} maxLength={120} placeholder={t('u152.shopPh')} />
      <Select label={t('u152.col.paidBy')} value={f.who} onChange={set('who')} error={err.who}
        options={[{ value: '', label: t('u152.pickWho') }, ...options.map((b) => ({ value: bkey(b.payer, b.book), label: payerBookLabel(b.payer, b.book) }))]} />
      <Input label={t('u152.col.note')} value={f.note} onChange={set('note')} maxLength={300} placeholder={t('u152.notePh')} />
      <div className="hint">{t('u152.formHint')}</div>
    </Modal>
  )
}

// Tandai lunas: one book's payment of its share to the PT · book that bought (default: everything still open)
function PayModal({ share, month, today, onClose, onDone }) {
  const { t, lang } = useT()
  const [f, setF] = useState({ amount: num(share.open), date: today, method: 'transfer', ref: '' })
  const [fail, setFail] = useState(null)
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e?.target ? e.target.value : e }))
  async function save() {
    const amount = readAmount(f.amount)
    if (!(amount > 0)) return setFail(t('u145.errAmount'))
    if (!f.date || f.date > today || f.date < `${month}-01`) return setFail(t('u152.errPayDate'))
    setBusy(true); setFail(null)
    const { error } = await supabase.rpc('supplies_mark_paid', { p_month: `${month}-01`, p_payer: share.payer, p_book: share.book, p_to_payer: share.to_payer,
      p_to_book: share.to_book, p_amount: amount, p_paid_on: f.date, p_method: f.method || null, p_reference: f.ref.trim() || null })
    setBusy(false)
    if (error) return setFail(errorText(error, t))
    onDone()
  }
  return (
    <Modal open title={t('u152.payTitle', { month: monthName(`${month}-01`, lang) })} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('u145.markPaid')}</Button></>}>
      {fail && <Notice kind="err" style={{ marginBottom: 10 }}>{fail}</Notice>}
      <div className="kvlist" style={{ marginBottom: 10 }}>
        <div><span>{t('u145.debtor')}</span><b>{payerBookLabel(share.payer, share.book)}</b></div>
        <div><span>{t('u152.col.to')}</span><b>{payerBookLabel(share.to_payer, share.to_book)}</b></div>
        <div><span>{t('u152.col.share')}</span><b>{rp(share.share)}</b></div>
        {Number(share.paid) > 0 && <div><span>{t('u145.paidAll')}</span><b>{rp(share.paid)}</b></div>}
        <div><span>{t('u145.stillOpen')}</span><b>{rp(share.open)}</b></div>
      </div>
      <div className="formgrid">
        <Input label={t('u145.amountPaid')} value={f.amount} onChange={set('amount')} prefix="Rp" inputMode="numeric" />
        <Input label={t('u145.paidOn')} type="date" value={f.date} max={today} onChange={set('date')} />
      </div>
      <Select label={t('u145.how')} value={f.method} onChange={set('method')}
        options={[{ value: '', label: '—' }, ...['transfer', 'cash', 'giro', 'other'].map((m) => ({ value: m, label: t(`inv.pay.m.${m}`) }))]} />
      <Input label={t('u145.reference')} value={f.ref} onChange={set('ref')} maxLength={200} />
      <div className="hint">{t('u152.payHint')}</div>
    </Modal>
  )
}

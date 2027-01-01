import React, { useEffect, useMemo, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { useAuth } from '../../context/AuthContext'
import { useShop } from '../../context/ShopContext'
import { Badge, Button, Empty, Input, Modal, Notice, PageHead, Select, Toggle, useConfirm, useToast } from '../../components/ui'
import PrintedBy from '../../components/PrintedBy'
import BookPicker, { inChoice, selKey } from '../../components/BookPicker'
import { nameKey, payerBookLabel, payerOf, bookOf } from '../../lib/books'
import { shopToday } from '../../lib/customers'
import { downloadCsv } from '../../lib/reports'
import { useT } from '../../lib/i18n'
import { SupplyRows, readRows, rowsOf } from './SuppliesCount'
import { supabase, errorText } from '../../lib/supabase'
import { fmtDate, num, readAmount, rp } from '../../lib/format'

// Inventory → Bahan bengkel (update 152, item 57; Denny 20–30 Nov): small shop supplies (majun, sarung tangan, grease
// pails …) bought by one PT · book and split each month over the books by the vehicles counting at the end of the
// month; each book gets one line a month on its Tagihan bulanan, owed to the PT · book that paid. Tandai lunas per book
// (Owner/Admin, once the month is over); a month with payments is locked.
// 154 (items 59 and 61, Denny 1 Dec): every purchase is a line on a stock PO, so the PT's cashier pays the supplier from
// one PO ("Tambah belanja" makes a small PO; a faktur with other things on it is a normal PO with a Bahan bengkel line).
// The page (and its print) starts with who pays whom, then one part per PT · book that bought: its purchases and its
// split, totals at the bottom.
const bkey = (payer, book) => `${nameKey(payer)}|${nameKey(book)}`
const monthName = (m, lang) => new Date(`${String(m).slice(0, 7)}-01T00:00:00Z`).toLocaleDateString(lang === 'en' ? 'en-GB' : 'id-ID', { month: 'long', year: 'numeric', timeZone: 'UTC' })
const sum = (list, f) => list.reduce((a, x) => a + (Number(f(x)) || 0), 0)

export default function SuppliesTab({ data, canPay }) {
  const { t, lang } = useT()
  const toast = useToast()
  const [confirm, confirmEl] = useConfirm()
  const { roleName } = useAuth()
  const ownerAdmin = roleName === 'Owner' || roleName === 'Admin'
  const { timezone, settings } = useShop()
  const today = shopToday(timezone)
  const [params] = useSearchParams()
  // opens on last month (the month whose split is being settled), or the month a PO's link asks for
  const [month, setMonth] = useState(() => {
    const asked = params.get('month')
    if (/^\d{4}-(0[1-9]|1[0-2])$/.test(asked || '')) return asked
    const [y, m] = today.split('-').map(Number)
    return new Date(Date.UTC(y, m - 2, 1)).toISOString().slice(0, 7)
  })
  const [res, setRes] = useState(null)
  const [version, setVersion] = useState(0)
  const [edit, setEdit] = useState(null)        // { row? } purchase form
  const [payFor, setPayFor] = useState(null)    // a share to mark paid
  const [showVehicles, setShowVehicles] = useState(false)
  const [sel, setSel] = useState(null)          // the books shown and printed (null = all), as Tagihan PT
  const [picking, setPicking] = useState(false)
  const [perPage, setPerPage] = useState(true)  // on paper each PT · book that bought starts a new page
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
  const inSel = (payer, book) => inChoice(sel, payer, book)

  // the books (PT · book) of companies that pay suppliers directly: who can be the payer of a purchase
  const books = useMemo(() => {
    const m = new Map()
    for (const c of data.customers || []) if (c.paid_direct && c.active !== false) m.set(bkey(payerOf(c), bookOf(c)), { payer: payerOf(c), book: bookOf(c) })
    return [...m.values()].sort((a, b) => payerBookLabel(a.payer, a.book).localeCompare(payerBookLabel(b.payer, b.book)))
  }, [data.customers])
  const suppliers = useMemo(() => (data.suppliers || []).filter((s) => s.type !== 'sublet'), [data.suppliers])

  // every PT · book in this month's page, for the picker
  const bookOptions = useMemo(() => {
    const m = new Map()
    const add = (payer, book) => { const k = selKey(payer, book); if (payer && !m.has(k)) m.set(k, { key: k, payer, book: book || '', label: payerBookLabel(payer, book) }) }
    for (const s of d?.shares || []) { add(s.to_payer, s.to_book); add(s.payer, s.book) }
    for (const p of d?.purchases || []) add(p.payer, p.book)
    for (const o of d?.older || []) { add(o.to_payer, o.to_book); add(o.payer, o.book) }
    return [...m.values()].sort((a, b) => a.label.localeCompare(b.label))
  }, [d])
  const shownBooks = bookOptions.filter((b) => inSel(b.payer, b.book))
  const allShown = !sel || shownBooks.length === bookOptions.length

  // who pays whom this month (not the payer's own share), grouped by the PT · book that charges; and older months
  const owes = useMemo(() => (d?.shares || []).filter((s) => !s.self && (inSel(s.payer, s.book) || inSel(s.to_payer, s.to_book))), [d, sel]) // eslint-disable-line react-hooks/exhaustive-deps
  const older = useMemo(() => (d?.older || []).filter((s) => inSel(s.payer, s.book) || inSel(s.to_payer, s.to_book)), [d, sel]) // eslint-disable-line react-hooks/exhaustive-deps
  const byCharger = useMemo(() => {
    const m = new Map()
    for (const s of [...older, ...owes]) {
      const k = bkey(s.to_payer, s.to_book)
      if (!m.has(k)) m.set(k, { payer: s.to_payer, book: s.to_book, rows: [] })
      m.get(k).rows.push(s)
    }
    return [...m.values()].sort((a, b) => payerBookLabel(a.payer, a.book).localeCompare(payerBookLabel(b.payer, b.book)))
  }, [owes, older])
  const byPayer = useMemo(() => {
    const m = new Map()
    for (const s of [...older, ...owes]) {
      if (!(Number(s.open) > 0)) continue
      const k = bkey(s.payer, s.book)
      if (!m.has(k)) m.set(k, { payer: s.payer, book: s.book, open: 0 })
      m.get(k).open += Number(s.open)
    }
    return [...m.values()].sort((a, b) => payerBookLabel(a.payer, a.book).localeCompare(payerBookLabel(b.payer, b.book)))
  }, [owes, older])

  // one part per PT · book that bought: its purchases and what each book owes it
  const groups = useMemo(() => {
    const out = new Map()
    const get = (payer, book) => {
      const k = bkey(payer, book)
      if (!out.has(k)) out.set(k, { key: k, payer, book, purchases: [], rows: [], own: null })
      return out.get(k)
    }
    for (const p of d?.purchases || []) get(p.payer, p.book).purchases.push(p)
    for (const s of d?.shares || []) { const g = get(s.to_payer, s.to_book); if (s.self) g.own = s; else g.rows.push(s) }
    const list = []
    for (const g of out.values()) {
      if (inSel(g.payer, g.book)) list.push(g)
      else {
        const rows = g.rows.filter((s) => inSel(s.payer, s.book))
        if (rows.length) list.push({ ...g, rows, partial: true })
      }
    }
    return list.sort((a, b) => payerBookLabel(a.payer, a.book).localeCompare(payerBookLabel(b.payer, b.book)))
  }, [d, sel]) // eslint-disable-line react-hooks/exhaustive-deps
  const byBook = useMemo(() => {
    const m = new Map()
    for (const v of d?.vehicles || []) {
      if (!inSel(v.payer, v.book)) continue
      const k = bkey(v.payer, v.book)
      if (!m.has(k)) m.set(k, [])
      m.get(k).push(v)
    }
    return m
  }, [d, sel]) // eslint-disable-line react-hooks/exhaustive-deps

  async function removePurchase(p) {
    const ok = await confirm({ title: t('u152.delTitle'), text: t('u154.delText', { amount: rp(p.amount), date: fmtDate(p.bought_on, lang), po: p.po_number }), yes: t('common.delete'), danger: true })
    if (ok !== true) return
    const { error } = await supabase.rpc('supplies_remove', { p_po: p.po_id })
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
    const head = [t('u152.col.kind'), t('u152.col.date'), t('u154.col.po'), t('u154.col.supplier'), t('u152.col.paidBy'), t('u152.col.book'), t('u152.col.vehicles'), t('u152.col.share'), t('u152.col.paid'), t('u152.col.open'), t('u154.col.item')]
    const rows = []
    for (const g of groups) {
      if (!g.partial) for (const p of g.purchases) rows.push([t('u152.csv.purchase'), p.bought_on, p.po_number || '', p.shop || '', payerBookLabel(p.payer, p.book), '', '', Number(p.amount), null, null, p.note || ''])
      for (const s of [...(g.own && !g.partial ? [g.own] : []), ...g.rows]) rows.push([s.self ? t('u152.csv.ownShare') : t('u152.csv.share'), `${month}-01`, '', '', payerBookLabel(s.to_payer, s.to_book), payerBookLabel(s.payer, s.book),
        `${s.vehicles}/${s.total_vehicles}`, Number(s.share), Number(s.paid), Number(s.open), ''])
    }
    for (const s of older) rows.push([t('u154.csv.older'), s.month, '', '', payerBookLabel(s.to_payer, s.to_book), payerBookLabel(s.payer, s.book), '', Number(s.share), Number(s.paid), Number(s.open), ''])
    downloadCsv(`bahan-bengkel-${month}${allShown ? '' : '-pilihan'}.csv`, head, rows)
  }

  const label = monthName(`${month}-01`, lang)
  const monthLine = d?.provisional ? `${label} · ${t('u151.provisional')}` : label
  const chosenLabel = allShown ? t('u153.booksAll') : !shownBooks.length ? '—' : shownBooks.length <= 4 ? shownBooks.map((b) => b.label).join(', ') : t('u153.nBooks', { n: shownBooks.length })
  const nothing = !!d && !beforeStart && groups.length === 0 && byCharger.length === 0
  return (
    <>
      <div className="no-print">
        <PageHead title={t('u152.title')} sub={t('u154.sub')} actions={
          <div className="row wrap" style={{ gap: 6 }}>
            <Button size="sm" icon="chevronLeft" onClick={() => shift(-1)} aria-label={t('u142.prevMonth')} />
            <input type="month" className="input" style={{ width: 160 }} value={month} onChange={(e) => e.target.value && setMonth(e.target.value)} aria-label={t('u142.month')} />
            <Button size="sm" icon="chevronRight" onClick={() => shift(1)} aria-label={t('u142.nextMonth')} />
            {bookOptions.length > 0 && <Button size="sm" onClick={() => setPicking(true)}>{allShown ? t('u153.booksAll') : t('u153.booksSome', { n: shownBooks.length, of: bookOptions.length })}</Button>}
            <label className="row small" style={{ gap: 4 }}><input type="checkbox" checked={perPage} onChange={(e) => setPerPage(e.target.checked)} />{t('u154.ptPerPage')}</label>
            <Button size="sm" onClick={csv} disabled={!d?.purchases?.length && !older.length}>{t('u145.csv')}</Button>
            <Button size="sm" icon="print" onClick={() => window.print()} disabled={!d}>{t('u142.print')}</Button>
            {canEditMonth && <Button variant="primary" icon="plus" onClick={() => setEdit({})}>{t('u152.add')}</Button>}
          </div>
        } />
      </div>
      <div className="print-only print-title">
        <div className="small">{settings?.shop_name || settings?.legal_name}</div>
        <h1>{t('u152.title')}{d?.provisional && ` · ${t('u151.provisional')}`}</h1>
        <div>{label} · {chosenLabel}</div>
      </div>
      {res?.error && <Notice kind="err">{errorText(res.error, t)}</Notice>}
      {!res ? <div className="muted">{t('common.loading')}</div> : !d ? null : beforeStart ? (
        <div className="card"><Empty icon="receipt" title={t('u152.beforeTitle')}>{t('u152.beforeText', { month: monthName(d.from, lang) })}</Empty></div>
      ) : (
        <>
          {d.provisional && <div style={{ marginBottom: 12 }} className="no-print"><Notice kind="warn">{t('u152.provisionalNote')}</Notice></div>}
          {locked && <div style={{ marginBottom: 12 }} className="no-print"><Notice kind="info">{t('u152.lockedNote')}</Notice></div>}
          {nothing && sel && <div className="card" style={{ marginBottom: 16 }}><Empty icon="receipt" title={t('u153.noneChosen')}><Button size="sm" onClick={() => setSel(null)}>{t('u153.showAll')}</Button></Empty></div>}

          {/* the month's purchases, all PTs together (only when every book is shown) */}
          {allShown && <div className="row wrap sup-monthtotal" style={{ gap: 8, marginBottom: 10 }}>
            <b>{t('u152.bought', { month: label })}</b><span className="muted small">{t('u154.nPurchases', { n: (d.purchases || []).length })}</span>
            <div className="spacer" /><b>{rp(d.total)}</b>
          </div>}
          {/* 1 · who pays whom: per PT · book that charges, each book's share; earlier months still open first */}
          {byCharger.length > 0 && (
            <section className="card sup-card sup-summary" style={{ marginBottom: 16 }}>
              <div className="row wrap" style={{ gap: 8, marginBottom: 8 }}>
                <h2 style={{ margin: 0 }}>{t('u154.whoPays', { month: label })}</h2>
                <div className="spacer" />{allShown && <b>{t('u154.stillOpen', { amount: rp(sum([...owes, ...older], (s) => s.open)) })}</b>}
              </div>
              <div className="table compact flush print-table">
                <table>
                  <thead><tr><th>{t('u154.col.payer')}</th><th>{t('u154.col.payTo')}</th><th>{t('u154.col.month')}</th><th className="num">{t('u152.col.share')}</th><th className="num">{t('u152.col.paid')}</th><th className="num">{t('u152.col.open')}</th></tr></thead>
                  {byCharger.map((g) => (
                    <tbody key={bkey(g.payer, g.book)} className="sup-charger">
                      <tr className="sup-chargerhead"><td colSpan={6}><b>{t('u154.charges', { who: payerBookLabel(g.payer, g.book) })}</b></td></tr>
                      {g.rows.map((s, i) => (
                        <tr key={i}>
                          <td>{payerBookLabel(s.payer, s.book)}</td>
                          <td className="small">{payerBookLabel(s.to_payer, s.to_book)}</td>
                          <td className="small nowrap">{monthName(s.month, lang)}{String(s.month).slice(0, 7) !== month && <span className="muted"> · {t('u152.st.older')}</span>}</td>
                          <td className="num nowrap">{rp(s.share)}</td>
                          <td className="num nowrap">{Number(s.paid) > 0 ? rp(s.paid) : <span className="muted">—</span>}</td>
                          <td className="num nowrap">{Number(s.open) > 0 ? <b>{rp(s.open)}</b> : <Badge color="green">{t('u145.drumPaidUp')}</Badge>}</td>
                        </tr>
                      ))}
                      <tr className="pt-total"><td colSpan={3}>{t('u154.chargesTotal', { who: payerBookLabel(g.payer, g.book) })}</td>
                        <td className="num nowrap">{rp(sum(g.rows, (s) => s.share))}</td><td className="num nowrap">{rp(sum(g.rows, (s) => s.paid))}</td><td className="num nowrap">{rp(sum(g.rows, (s) => s.open))}</td></tr>
                    </tbody>
                  ))}
                </table>
              </div>
              {/* and the other way round: what each book still has to pay, all PTs together */}
              {byPayer.length > 0 && (
                <div className="sup-paytotals">
                  <div className="sectionlabel" style={{ marginTop: 10 }}>{t('u154.eachPays')}</div>
                  {byPayer.map((p) => (
                    <div key={bkey(p.payer, p.book)} className="row small" style={{ gap: 8 }}><span>{payerBookLabel(p.payer, p.book)}</span><div className="spacer" /><b>{rp(p.open)}</b></div>
                  ))}
                </div>
              )}
              {ownerAdmin && !d.can_pay && owes.length > 0 && <div className="hint no-print">{t('u152.payAfter')}</div>}
            </section>
          )}

          {/* 2 · per PT · book that bought: its purchases (by PO) and the split */}
          {groups.map((g) => {
            const bought = sum(g.purchases, (p) => p.amount)
            return (
              <section key={g.key} className={`card sup-card${perPage && !g.partial ? ' sup-newpage' : ''}`} style={{ marginBottom: 16 }}>
                <div className="row wrap" style={{ gap: 8, marginBottom: 4 }}>
                  <h2 style={{ margin: 0 }}>{t('u152.paidByHead', { who: payerBookLabel(g.payer, g.book) })}</h2>
                  <div className="spacer" />{!g.partial && <b>{rp(bought)}</b>}
                </div>
                <div className="small print-only" style={{ marginBottom: 6 }}>{monthLine}</div>
                {!g.partial && (
                  <>
                    <div className="sectionlabel" style={{ marginTop: 6 }}>{t('u152.bought', { month: label })}</div>
                    {g.purchases.length === 0 ? <div className="muted small">{t('u152.noPurchases')}</div> : (
                      <div className="table compact flush print-table">
                        <table>
                          <thead><tr><th>{t('u152.col.date')}</th><th>{t('u154.col.po')}</th><th>{t('u154.col.supplier')}</th><th>{t('u154.col.item')}</th><th className="wide-only">{t('u154.col.nota')}</th><th className="num">{t('inv.col.amount')}</th>{canEditMonth && <th className="no-print" />}</tr></thead>
                          <tbody>
                            {g.purchases.map((p) => (
                              <tr key={p.id}>
                                <td className="nowrap">{fmtDate(p.bought_on, lang)}</td>
                                <td className="nowrap">{p.po_id ? <Link to={`/inventory/purchase-orders/${p.po_id}`}>{p.po_number}</Link> : <span className="muted small">{t('u154.noPo')}</span>}</td>
                                <td className="small">{p.shop || <span className="muted">—</span>}{p.fronted_by && <div className="muted">{t('u154.frontedRow', { name: p.fronted_by })}</div>}</td>
                                <td className="small">{p.note || <span className="muted">—</span>}</td>
                                <td className="wide-only small">{p.invoice_no || <span className="muted">—</span>}</td>
                                <td className="num nowrap">{rp(p.amount)}</td>
                                {canEditMonth && (
                                  <td className="nowrap no-print">
                                    {p.editable ? (
                                      <>
                                        <button type="button" className="linkbtn small" onClick={() => setEdit({ row: p })}>{t('common.edit')}</button>{' · '}
                                        <button type="button" className="linkbtn small" onClick={() => removePurchase(p)}>{t('common.delete')}</button>
                                      </>
                                    ) : p.po_id ? <Link className="small" to={`/inventory/purchase-orders/${p.po_id}`}>{t('u154.onPo')}</Link> : null}
                                  </td>
                                )}
                              </tr>
                            ))}
                            <tr className="pt-total"><td colSpan={3}>{t('u154.total')}</td><td /><td className="wide-only" /><td className="num nowrap">{rp(bought)}</td>{canEditMonth && <td className="no-print" />}</tr>
                          </tbody>
                        </table>
                      </div>
                    )}
                  </>
                )}
                <div className="sectionlabel">{t('u154.splitOf', { who: payerBookLabel(g.payer, g.book) })}</div>
                {!g.rows.length && !g.own ? <Notice kind="warn">{t('u152.noVehicles')}</Notice> : (
                  <div className="table compact flush print-table">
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
                        {g.own && !g.partial && (
                          <tr className="muted"><td>{t('u154.ownRow', { who: payerBookLabel(g.payer, g.book) })}</td><td className="num">{g.own.vehicles}/{g.own.total_vehicles}</td><td className="num nowrap">{rp(g.own.share)}</td><td colSpan={2} className="small">{t('u154.ownNets')}</td><td className="no-print" /></tr>
                        )}
                        <tr className="pt-total"><td colSpan={2}>{t('u154.toReceiveTotal')}</td><td className="num nowrap">{rp(sum(g.rows, (s) => s.share))}</td>
                          <td className="num nowrap">{rp(sum(g.rows, (s) => s.paid))}</td><td className="num nowrap">{rp(sum(g.rows, (s) => s.open))}</td><td className="no-print" /></tr>
                      </tbody>
                    </table>
                  </div>
                )}
              </section>
            )
          })}

          {/* 3 · the count per book at the end of the month */}
          <section className="card sup-card sup-count" style={{ marginBottom: 16 }}>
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
          {(d.payments || []).some((p) => inSel(p.payer, p.book) || inSel(p.to_payer, p.to_book)) && (
            <section className="card sup-card" style={{ marginBottom: 16 }}>
              <h2 style={{ margin: '0 0 8px' }}>{t('u152.payments')}</h2>
              <div className="table compact flush">
                <table>
                  <thead><tr><th>{t('u145.paidOn')}</th><th>{t('u152.col.from')}</th><th>{t('u152.col.to')}</th><th className="num">{t('inv.col.amount')}</th><th className="no-print" /></tr></thead>
                  <tbody>
                    {d.payments.filter((p) => inSel(p.payer, p.book) || inSel(p.to_payer, p.to_book)).map((p) => (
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
          <div className="hint no-print">{t('u154.hint')}</div>
          <div className="print-only"><PrintedBy lang={lang} timezone={timezone} /></div>
        </>
      )}
      {edit && <PurchaseModal row={edit.row} books={books} suppliers={suppliers} month={month} today={today}
        onClose={() => setEdit(null)} onSaved={(later) => { setEdit(null); reload(); toast(t(later ? 'c166.rows.later' : 'u152.saved'), later ? 'err' : undefined) }} />}
      {payFor && <PayModal share={payFor} month={month} today={today} onClose={() => setPayFor(null)} onDone={() => { setPayFor(null); reload(); toast(t('u145.markedPaid')) }} />}
      {picking && <BookPicker options={bookOptions} isOn={(o) => inSel(o.payer, o.book)} onClose={() => setPicking(false)} onPick={(s) => { setSel(s); setPicking(false) }} />}
      {confirmEl}
    </>
  )
}

// A receipt: date, total, supplier (from the list; a toko that isn't one: Retail Shop), the PT · book that paid
// (default PIJ 1, Denny 30 Nov), what was bought, the nota number. Saved as a small stock PO (154).
function PurchaseModal({ row, books, suppliers, month, today, onClose, onSaved }) {
  const { t } = useT()
  const defaultBook = () => {
    const pij = books.find((b) => nameKey(b.book) === 'pij 1')
    return pij ? bkey(pij.payer, pij.book) : ''
  }
  const retail = suppliers.find((s) => nameKey(s.name) === 'retail shop')
  const inMonth = today.slice(0, 7) === month ? today : `${month}-01`
  const [f, setF] = useState(row
    ? { date: row.bought_on, supplier: row.supplier_id || '', amount: num(row.amount), who: bkey(row.payer, row.book), item: row.note || '', nota: row.invoice_no || '',
        fronted: !!row.fronted_by, by: row.fronted_by || '' }
    : { date: inMonth, supplier: retail?.id || '', amount: '', who: defaultBook(), item: '', nota: '', fronted: true, by: '' })
  const [err, setErr] = useState({})
  const [fail, setFail] = useState(null)
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e?.target ? e.target.value : e }))
  // 166: what was in it, for the weekly count (only once there are items to count)
  const [cnt, setCnt] = useState(null)
  const [rows, setRows] = useState([])
  const [after, setAfter] = useState(false)
  useEffect(() => {
    let live = true
    supabase.rpc('supply_line_get', { p_line: row?.id || null }).then(({ data }) => {
      if (!live || !data?.items?.length) return
      setCnt(data); setRows(rowsOf(data.rows)); setAfter(!!data.after_count)
    })
    return () => { live = false }
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
  const options = [...books]
  if (row && !books.some((b) => bkey(b.payer, b.book) === bkey(row.payer, row.book))) options.push({ payer: row.payer, book: row.book, gone: true })
  const supOptions = suppliers.filter((s) => s.active !== false || s.id === row?.supplier_id)
  const inactive = ` (${t('u154.inactive')})`
  async function save() {
    const e = {}
    const amount = readAmount(f.amount)
    if (!f.date) e.date = t('u152.errDate')
    if (!(amount > 0)) e.amount = t('u145.errAmount')
    if (!f.supplier) e.supplier = t('u154.errSupplier')
    if (f.fronted && !f.by.trim()) e.by = t('u154.errFrontedBy')
    const who = options.find((b) => bkey(b.payer, b.book) === f.who)
    if (!who) e.who = t('u152.errWho')
    const inside = cnt ? readRows(rows) : []
    if (!inside) e.rows = t('c166.rows.need')
    setErr(e)
    if (Object.keys(e).length) return
    setBusy(true); setFail(null)
    const args = { p_bought_on: f.date, p_supplier: f.supplier, p_payer: who.payer, p_book: who.book, p_amount: amount, p_name: f.item.trim() || null, p_invoice_no: f.nota.trim() || null, p_fronted_by: f.fronted ? f.by.trim() : null }
    const { data, error } = row ? await supabase.rpc('supplies_edit', { p_po: row.po_id, ...args }) : await supabase.rpc('supplies_add', args)
    if (error) { setBusy(false); return setFail(errorText(error, t)) }
    let later = false
    if (cnt && (inside.length || cnt.rows.length)) {
      const r = await supabase.rpc('supply_line_set', { p_line: row?.id || null, p_po: row ? null : data, p_rows: inside, p_after_count: after && cnt.count_days.includes(f.date) })
      later = !!r.error
    }
    setBusy(false)
    onSaved(later)
  }
  return (
    <Modal open title={row ? t('u152.editTitle') : t('u152.addTitle')} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('common.save')}</Button></>}>
      {fail && <Notice kind="err" style={{ marginBottom: 10 }}>{fail}</Notice>}
      {row && <div className="hint" style={{ marginTop: 0 }}>{t('u154.editPo', { po: row.po_number })}</div>}
      <div className="formgrid">
        <Input label={t('u152.col.date')} type="date" value={f.date} max={today} onChange={set('date')} error={err.date} />
        <Input label={t('u152.receiptTotal')} value={f.amount} onChange={set('amount')} prefix="Rp" inputMode="numeric" error={err.amount} />
      </div>
      <Select label={t('u154.col.supplier')} value={f.supplier} onChange={set('supplier')} error={err.supplier}
        options={[{ value: '', label: t('u154.pickSupplier') }, ...supOptions.map((s) => ({ value: s.id, label: s.name + (s.active === false ? inactive : '') }))]} />
      <Select label={t('u152.col.paidBy')} value={f.who} onChange={set('who')} error={err.who}
        options={[{ value: '', label: t('u152.pickWho') }, ...options.map((b) => ({ value: bkey(b.payer, b.book), label: payerBookLabel(b.payer, b.book) + (b.gone ? inactive : '') }))]} />
      <Input label={t('u154.col.item')} value={f.item} onChange={set('item')} maxLength={200} placeholder={t('u152.notePh')} />
      <Input label={t('u154.col.nota')} value={f.nota} onChange={set('nota')} maxLength={100} />
      {/* who paid the toko (Denny 1 Dec: usually the driver fronts the money): the PT pays him back (talangan) */}
      <Toggle checked={!!f.fronted} onChange={(v) => setF((x) => ({ ...x, fronted: v }))} label={t('u154.fronted')} />
      {f.fronted && <Input label={t('u154.frontedBy')} value={f.by} onChange={set('by')} maxLength={120} error={err.by} placeholder={t('u154.frontedByPh')} />}
      {cnt && (
        <div style={{ marginTop: 12 }}>
          <div className="sectionlabel">{t('c166.rows.optional')}</div>
          <SupplyRows items={cnt.items} rows={rows} onChange={setRows} />
          {err.rows && <div className="fielderr small" style={{ color: 'var(--red)' }}>{err.rows}</div>}
          {rows.length > 0 && cnt.count_days.includes(f.date) && <div style={{ marginTop: 8 }}><Toggle checked={after} onChange={setAfter} label={t('c166.rows.after')} /></div>}
        </div>
      )}
      <div className="hint">{t('u154.formHint')}</div>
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

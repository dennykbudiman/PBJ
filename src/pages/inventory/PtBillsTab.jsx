import React, { useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { Badge, Button, Empty, Modal, Notice, PageHead } from '../../components/ui'
import { useShop } from '../../context/ShopContext'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { fmtDate, jobNo, num, rp } from '../../lib/format'
import { shopToday } from '../../lib/customers'
import { nameKey, payerBookLabel } from '../../lib/books'
import { SHOW_TALANGAN_PAYBACK } from '../../lib/inventory'
import { downloadCsv } from '../../lib/reports'
import PrintedBy from '../../components/PrintedBy'

// Inventory → Tagihan PT (142, Denny Nov 9): what each PT owes for a month. From the POs it pays directly (delivered
// that month, less returns), per supplier, to check against the supplier's month-end bill; a PO the driver paid first
// (talangan, 145) is owed to the driver. Since 145 also the oil its trucks took that month from another PT's or
// book's drum ("Oli dari drum", owed to the drum's owner), and on the owner's side what it will receive. The shop
// records no payment here: the PT pays.
const bkey = (payer, book) => `${nameKey(payer)}|${nameKey(book)}`
// the key a book is chosen by (153): a PT's own drum without a book and its lines without a book are one choice
const selKey = (payer, book) => `${nameKey(payer)}|${nameKey(book) || nameKey(payer)}`
// a whole PT ticked: kept as "payer|*", so a book it gets in another month is in too (153, review)
const ptKey = (payer) => `${nameKey(payer)}|*`

export default function PtBillsTab() {
  const { t, lang } = useT()
  const { timezone, settings } = useShop()
  // opens on last month: the month whose bills are being checked (151, review 14)
  const [month, setMonth] = useState(() => {
    const [y, m] = shopToday(timezone).split('-').map(Number)
    return new Date(Date.UTC(y, m - 2, 1)).toISOString().slice(0, 7)
  })
  const [res, setRes] = useState(null)
  // the books shown and printed (153, Denny 1 Dec: print only the chosen companies or books): null = all; a Set of
  // "payer|book" keys otherwise. Kept when the month changes (a book missing that month is just not shown).
  const [sel, setSel] = useState(null)
  const [picking, setPicking] = useState(false)
  // on paper each book starts on a new page (153), so each book's pages can be handed out on their own
  const [perPage, setPerPage] = useState(true)
  const inSel = (payer, book) => !sel || sel.has(selKey(payer, book)) || sel.has(ptKey(payer))
  useEffect(() => {
    let live = true
    setRes(null)
    supabase.rpc('pt_supplier_bills', { p_month: `${month}-01` }).then((r) => { if (live) setRes(r) })
    return () => { live = false }
  }, [month])
  const lines = res?.data?.lines || []
  const oil = res?.data?.drum_oil || []
  const sup = res?.data?.supplies || [] // shop supplies shares (152): one per book and payer

  // the books in this month's list (143), grouped per PT, to show and print only some of them (153)
  const bookOptions = useMemo(() => {
    const m = new Map()
    const add = (payer, book) => {
      const k = selKey(payer, book)
      if (!m.has(k)) m.set(k, { key: k, payer: payer || '', book: book || '', label: payerBookLabel(payer, book) || '—' })
    }
    for (const l of lines) add(l.payer, l.book)
    for (const o of oil) { add(o.payer, o.book); add(o.drum_payer, o.drum_book || o.drum_payer) }
    for (const x of sup) { add(x.payer, x.book); add(x.to_payer, x.to_book) }
    return [...m.values()].sort((a, b) => a.label.localeCompare(b.label))
  }, [res]) // eslint-disable-line react-hooks/exhaustive-deps
  const shownBooks = bookOptions.filter((b) => inSel(b.payer, b.book))
  const allShown = !sel || shownBooks.length === bookOptions.length
  // one section per PT · book (153, Denny 1 Dec: "needs to be separated per book"): suppliers / drivers (talangan) /
  // drum oil to pay / drum oil to receive / shop supplies. Lines without a book and the PT's own drum go to the PT itself.
  const groups = useMemo(() => {
    const out = []
    const payerOf = (payer, book) => {
      const k = selKey(payer, book)
      let p = out.find((x) => x.key === k)
      if (!p) out.push(p = { key: k, payer: payer || '', book: book || '', label: payerBookLabel(payer, book) || '—', total: 0, sups: [], drivers: [], oil: [], receive: [], supplies: [], supReceive: [] })
      return p
    }
    for (const l of lines) {
      if (!inSel(l.payer, l.book)) continue
      const p = payerOf(l.payer, l.book)
      const a = Number(l.amount) || 0
      const list = l.talangan ? p.drivers : p.sups
      const name = l.talangan ? l.talangan.name : l.supplier
      let s = list.find((x) => x.name === name && (!l.talangan || x.po_id === l.po_id))
      if (!s) list.push(s = { name, total: 0, lines: [], po_id: l.po_id, talangan: l.talangan, supplier: l.supplier })
      s.lines.push(l); s.total += a; p.total += a
    }
    for (const o of oil) {
      const a = Number(o.amount) || 0
      if (inSel(o.payer, o.book)) {
        const p = payerOf(o.payer, o.book)
        let s = p.oil.find((x) => bkey(x.payer, x.book) === bkey(o.drum_payer, o.drum_book))
        if (!s) p.oil.push(s = { payer: o.drum_payer, book: o.drum_book, total: 0, lines: [], open: 0, openKeys: new Set(), drumIds: new Set() })
        s.lines.push(o); s.total += a; p.total += a
        // still open since the drum was opened (incl. old oil): once per drum and book, not just the first line's (150c)
        const ok = `${o.drum_id}#${bkey(o.payer, o.book)}`
        if (!s.openKeys.has(ok)) { s.openKeys.add(ok); s.open += Number(o.drum_open) || 0 }
        s.drumIds.add(o.drum_id)
      }
      if (inSel(o.drum_payer, o.drum_book || o.drum_payer)) {
        const p = payerOf(o.drum_payer, o.drum_book || o.drum_payer)
        let s = p.receive.find((x) => bkey(x.payer, x.book) === bkey(o.payer, o.book))
        if (!s) p.receive.push(s = { payer: o.payer, book: o.book, total: 0, litres: 0 })
        s.total += a; s.litres += Number(o.litres) || 0
      }
    }
    // shop supplies (152): the book's share of the month, owed to the PT · book that bought; and that side's receipts
    for (const x of sup) {
      const a = Number(x.share) || 0
      if (inSel(x.payer, x.book)) {
        const p = payerOf(x.payer, x.book)
        p.supplies.push(x); p.total += a
      }
      if (inSel(x.to_payer, x.to_book)) payerOf(x.to_payer, x.to_book).supReceive.push(x)
    }
    // per section what it will receive (drum oil, shop supplies) and whether its oil price is a guess; per PT the
    // total of all its books, shown on each of its pages (153, review)
    const ptTotals = new Map()
    for (const p of out) {
      p.recv = p.receive.reduce((a, r) => a + r.total, 0) + p.supReceive.reduce((a, x) => a + (Number(x.share) || 0), 0)
      p.estimated = p.oil.some((s) => s.lines.some((o) => o.estimated))
      const k = nameKey(p.payer), x = ptTotals.get(k) || { total: 0, n: 0 }
      x.total += p.total; if (p.total > 0) x.n += 1
      ptTotals.set(k, x)
    }
    for (const p of out) { const x = ptTotals.get(nameKey(p.payer)); p.ptTotal = x.n > 1 ? x.total : null }
    // per PT (any spelling), the books with something to pay first
    return out.sort((a, b) => nameKey(a.payer).localeCompare(nameKey(b.payer)) || (b.total > 0) - (a.total > 0) || a.label.localeCompare(b.label))
  }, [res, sel]) // eslint-disable-line react-hooks/exhaustive-deps
  const shift = (n) => {
    const [y, m] = month.split('-').map(Number)
    const d = new Date(Date.UTC(y, m - 1 + n, 1))
    setMonth(d.toISOString().slice(0, 7))
  }
  const monthLabel = new Date(`${month}-01T00:00:00Z`).toLocaleDateString(lang === 'en' ? 'en-GB' : 'id-ID', { month: 'long', year: 'numeric', timeZone: 'UTC' })
  const chosenLabels = (() => {
    const out = []
    for (const b of shownBooks) {
      const all = bookOptions.filter((o) => nameKey(o.payer) === nameKey(b.payer))
      if (all.length > 1 && all.every((o) => shownBooks.includes(o))) { if (!out.some((x) => nameKey(x) === nameKey(b.payer))) out.push(b.payer) } else out.push(b.label)
    }
    return out
  })()
  const bookLabel = allShown ? t('u153.booksAll') : !chosenLabels.length ? '—'
    : chosenLabels.length <= 4 ? chosenLabels.join(', ') : t('u153.nBooks', { n: shownBooks.length })
  // a month not over yet: the list can still grow (151, review 14)
  const today = shopToday(timezone)
  const unfinished = month >= today.slice(0, 7)
  const hasRows = groups.some((p) => p.sups.length || p.drivers.length || p.oil.length || p.supplies.length)
  function csv() {
    const head = [t('u142.company'), t('u143.book'), t('u151.csv.kind'), t('u151.csv.toWhom'), t('u142.received'), t('u151.csv.doc'), t('inv.col.part'),
      t('u145.col.truck'), t('u151.csv.forCompany'), t('inv.col.qty'), t('inv.col.amount')]
    const rows = []
    for (const p of groups) {
      for (const s of p.sups) for (const l of s.lines) rows.push([p.payer, l.book || '', t('u151.csv.supplier'), s.name || '', l.delivered_at, [l.po_number, l.supplier_invoice_no].filter(Boolean).join(' · '), l.name, l.plate || '', l.company || '', Number(l.qty), Number(l.amount)])
      for (const s of p.drivers) for (const l of s.lines) rows.push([p.payer, l.book || '', t('u151.csv.talangan'), s.name || '', l.delivered_at, l.po_number, l.name, l.plate || '', l.company || '', Number(l.qty), Number(l.amount)])
      for (const s of p.oil) for (const o of s.lines) rows.push([p.payer, o.book || '', t('u151.csv.drumOil'), payerBookLabel(s.payer, s.book), o.day, o.invoice_no, o.oil + (o.estimated ? ' *' : ''), o.plate || '', o.company || '', Number(o.litres), Number(o.amount)])
      for (const x of p.supplies) rows.push([p.payer, x.book || '', t('u152.csv.supplies'), payerBookLabel(x.to_payer, x.to_book), x.month, '', t('u152.pt.head'), '', '', `${x.vehicles}/${x.total_vehicles}`, Number(x.share)])
    }
    const part = allShown ? '' : chosenLabels.length === 1 ? nameKey(chosenLabels[0]).replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') : 'pilihan'
    downloadCsv(`tagihan-pt-${month}${part ? '-' + part : ''}.csv`, head, rows)
  }

  // on paper the table head repeats on every page, with the PT and group above it (item 30)
  const capRow = (caption, cols) => <tr className="print-only print-cap"><th colSpan={cols}>{caption}</th></tr>
  const lineTable = (rows, caption) => (
    <div className="table compact flush print-table">
      <table>
        <thead>{capRow(caption, 7)}<tr>
          <th>{t('u142.received')}</th><th>{t('inv.col.po')}</th><th>{t('inv.col.part')}</th><th className="wide-only">{t('u142.forJob')}</th>
          <th className="wide-only">{t('inv.col.invoice')}</th><th className="num">{t('inv.col.qty')}</th><th className="num">{t('inv.col.amount')}</th>
        </tr></thead>
        <tbody>
          {rows.map((l) => (
            <tr key={l.line_id}>
              <td className="nowrap">{fmtDate(l.delivered_at, lang)}</td>
              <td className="nowrap"><Link to={`/inventory/purchase-orders/${l.po_id}`}>{l.po_number}</Link></td>
              <td>{l.name}{l.line_type === 'sublet' && <div className="small muted">{t('u141.subletNote')}</div>}</td>
              <td className="wide-only small pt-job">{l.ro_id ? <Link to={`/jobs/${l.ro_id}`}>#{jobNo(l.job_number)}</Link> : '—'}{l.plate && ` · ${l.plate}`}{l.company && <div className="muted no-print">{l.company}</div>}</td>
              <td className="wide-only small">{l.supplier_invoice_no || <span className="muted">—</span>}</td>
              <td className="num">{num(l.qty, 2)}</td>
              <td className="num nowrap">{rp(l.amount)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )

  return (
    <>
      <div className="no-print">
        <PageHead title={t('u142.ptBillsTitle')} sub={t('u142.ptBillsSub')} actions={
          <div className="row wrap" style={{ gap: 6 }}>
            <Button size="sm" icon="chevronLeft" onClick={() => shift(-1)} aria-label={t('u142.prevMonth')} />
            <input type="month" className="input" style={{ width: 160 }} value={month} onChange={(e) => e.target.value && setMonth(e.target.value)} aria-label={t('u142.month')} />
            <Button size="sm" icon="chevronRight" onClick={() => shift(1)} aria-label={t('u142.nextMonth')} />
            {bookOptions.length > 0 && (
              <Button size="sm" onClick={() => setPicking(true)}>{allShown ? t('u153.booksAll') : t('u153.booksSome', { n: shownBooks.length, of: bookOptions.length })}</Button>
            )}
            <label className="row small" style={{ gap: 4 }}><input type="checkbox" checked={perPage} onChange={(e) => setPerPage(e.target.checked)} />{t('u153.bookPerPage')}</label>
            <Button size="sm" onClick={csv} disabled={!hasRows}>{t('u145.csv')}</Button>
            <Button size="sm" icon="print" onClick={() => window.print()}>{t('u142.print')}</Button>
          </div>
        } />
      </div>
      {/* on paper: a title line instead of the controls (item 30) */}
      {unfinished && <div className="no-print" style={{ marginBottom: 12 }}><Notice kind="warn">{t('u151.ptNotClosed', { date: fmtDate(today, lang) })}</Notice></div>}
      <div className="print-only print-title">
        <div className="small">{settings?.shop_name || settings?.legal_name}</div>
        <h1>{t('u142.ptBillsTitle')}{unfinished && ` · ${t('u151.provisional')}`}</h1>
        <div>{unfinished ? t('u151.monthSoFar', { month: monthLabel, date: fmtDate(today, lang) }) : monthLabel} · {bookLabel}</div>
      </div>
      {res?.error && <Notice kind="err">{errorText(res.error, t)}</Notice>}
      {!res ? <div className="muted">{t('common.loading')}</div> : groups.length === 0 && sel && bookOptions.length > 0 ? (
        <div className="card"><Empty icon="receipt" title={t('u153.noneChosen')}><Button size="sm" onClick={() => setSel(null)}>{t('u153.showAll')}</Button></Empty></div>
      ) : groups.length === 0 ? (
        <div className="card"><Empty icon="receipt" title={t('u142.ptBillsNone')}>{t('u142.ptBillsNoneText')}</Empty></div>
      ) : groups.map((p) => (
        <section key={p.key} className={`card pt-card${perPage ? ' pt-newpage' : ''}`} style={{ marginBottom: 16 }}>
          <div className="row wrap" style={{ gap: 8, marginBottom: 8 }}>
            <h2 style={{ margin: 0 }}>{p.label}</h2>
            <div className="spacer" />
            {p.recv > 0 && <span className="small muted">{t('u153.toReceive', { amount: rp(p.recv) })}</span>}
            {(p.total > 0 || !p.recv) && <b>{rp(p.total)}</b>}
          </div>
          {/* each book's pages are handed out on their own: the month on each, and the PT's total over its books */}
          <div className="small pt-sub" style={{ marginTop: -4, marginBottom: 8 }}>
            <div className="print-only">{unfinished ? `${t('u151.monthSoFar', { month: monthLabel, date: fmtDate(today, lang) })} · ${t('u151.provisional')}` : monthLabel}</div>
            {p.ptTotal != null && <div className="muted">{t('u153.ptTotal', { payer: p.payer, amount: rp(p.ptTotal) })}</div>}
          </div>
          {p.sups.map((s) => (
            <div key={s.name} className="pt-group" style={{ marginBottom: 12 }}>
              <div className="row pt-grouphead" style={{ gap: 8 }}><b>{s.name || '—'}</b><div className="spacer" /><span className="small">{rp(s.total)}</span></div>
              {lineTable(s.lines, `${p.label} · ${s.name || '—'} · ${rp(s.total)}`)}
            </div>
          ))}
          {/* a PO the driver paid first: owed to the driver (145, item 35) */}
          {p.drivers.map((s) => (
            <div key={s.po_id} className="pt-group" style={{ marginBottom: 12 }}>
              <div className="row wrap pt-grouphead" style={{ gap: 8 }}>
                <b>{t('u145.talanganTo', { name: s.name })}</b>
                <span className="small muted">{t('u145.talanganAt', { supplier: s.supplier || '—' })}{s.talangan?.nota && ` · ${t('u145.notaNo', { no: s.talangan.nota })}`}</span>
                {SHOW_TALANGAN_PAYBACK && (s.talangan?.reimbursed_on ? <Badge color="green">{t('u145.reimbursedOn', { date: fmtDate(s.talangan.reimbursed_on, lang) })}</Badge> : <Badge color="amber">{t('u145.notReimbursed')}</Badge>)}
                <div className="spacer" /><span className="small">{rp(s.total)}</span>
              </div>
              {lineTable(s.lines, [p.label, t('u145.talanganTo', { name: s.name }), t('u145.talanganAt', { supplier: s.supplier || '—' }), s.talangan?.nota && t('u145.notaNo', { no: s.talangan.nota }), rp(s.total)].filter(Boolean).join(' · '))}
            </div>
          ))}
          {/* the month's oil from another PT's or book's drum (145, item 29) */}
          {p.oil.map((s) => (
            <div key={bkey(s.payer, s.book)} className="pt-group" style={{ marginBottom: 12 }}>
              <div className="row wrap pt-grouphead" style={{ gap: 8 }}>
                <b>{t('u145.drumOilTo', { owner: payerBookLabel(s.payer, s.book) })}</b>
                {s.open <= 0 ? <Badge color="green">{t('u145.drumPaidUp')}</Badge> : <span className="small muted">{t('u150.drumOpenAll', { n: s.drumIds.size, amount: rp(s.open) })}</span>}
                <div className="spacer" /><span className="small">{rp(s.total)}</span>
              </div>
              <div className="table compact flush print-table">
                <table>
                  <thead>{capRow([p.label, t('u145.drumOilTo', { owner: payerBookLabel(s.payer, s.book) }), s.open <= 0 ? t('u145.drumPaidUp') : t('u150.drumOpenAll', { n: s.drumIds.size, amount: rp(s.open) }), rp(s.total)].join(' · '), 7)}<tr><th>{t('u145.col.date')}</th><th>{t('u151.shopInvoice')}</th><th>{t('u145.col.oil')}</th><th className="wide-only">{t('u145.col.truck')}</th>
                    <th className="num">{t('u142.litres')}</th><th className="num">{t('u145.col.perL')}</th><th className="num">{t('inv.col.amount')}</th></tr></thead>
                  <tbody>
                    {s.lines.map((o, i) => (
                      <tr key={i}>
                        <td className="nowrap">{fmtDate(o.day, lang)}</td>
                        <td className="nowrap"><Link to={`/jobs/${o.ro_id}`}>{o.invoice_no}</Link></td>
                        <td>{o.oil}</td>
                        <td className="wide-only small nowrap">{o.plate}{o.company && <div className="muted no-print">{o.company}</div>}</td>
                        <td className="num">{num(o.litres, 2)}</td>
                        <td className="num nowrap">{rp(o.cost_per_l)}{o.estimated && <span className="muted small"> *</span>}</td>
                        <td className="num nowrap">{rp(o.amount)}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          ))}
          {/* shop supplies shared by vehicle count (152) */}
          {p.supplies.length > 0 && (
            <div className="pt-group" style={{ marginBottom: 12 }}>
              <div className="row wrap pt-grouphead" style={{ gap: 8 }}>
                <b>{t('u152.pt.head')}</b>
                <div className="spacer" /><span className="small">{rp(p.supplies.reduce((a, x) => a + (Number(x.share) || 0), 0))}</span>
              </div>
              <div className="table compact flush print-table">
                <table>
                  <thead>{capRow(`${p.label} · ${t('u152.pt.head')} · ${rp(p.supplies.reduce((a, x) => a + (Number(x.share) || 0), 0))}`, 4)}<tr><th>{t('u152.col.to')}</th><th className="num">{t('u152.col.vehicles')}</th><th className="num">{t('u152.col.share')}</th><th className="num">{t('u152.col.open')}</th></tr></thead>
                  <tbody>
                    {p.supplies.map((x, i) => (
                      <tr key={i}>
                        <td className="small">{payerBookLabel(x.to_payer, x.to_book)}</td>
                        <td className="num">{x.vehicles}/{x.total_vehicles}</td>
                        <td className="num nowrap">{rp(x.share)}</td>
                        <td className="num nowrap">{Number(x.open) > 0 ? rp(x.open) : <Badge color="green">{t('u145.drumPaidUp')}</Badge>}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          )}
          {p.supReceive.length > 0 && (
            <div className="pt-group small" style={{ marginBottom: 8 }}>
              <div className="sectionlabel" style={{ marginTop: 0 }}>{t('u152.pt.receive')}</div>
              {p.supReceive.map((x, i) => (
                <div key={i}>{t('u152.pt.receiveLine', { from: payerBookLabel(x.payer, x.book), to: payerBookLabel(x.to_payer, x.to_book), amount: rp(x.share), open: rp(x.open) })}</div>
              ))}
            </div>
          )}
          {/* the drum owner's side: what it will receive for its drums this month */}
          {p.receive.length > 0 && (
            <div className="pt-group small" style={{ marginTop: 4 }}>
              <div className="sectionlabel" style={{ marginTop: 0 }}>{t('u145.drumReceive')}</div>
              {p.receive.map((r) => (
                <div key={bkey(r.payer, r.book)}>{t('u145.drumReceiveLine', { from: payerBookLabel(r.payer, r.book), litres: num(r.litres, 2), amount: rp(r.total) })}</div>
              ))}
              <div className="muted">{t('u145.drumReceiveHint')}</div>
            </div>
          )}
          {p.estimated && <div className="print-only small" style={{ marginTop: 4 }}>{t('u151.estimatedNote')}</div>}
        </section>
      ))}
      <div className="hint no-print">{t('u142.ptBillsHint')} {t('u145.ptBillsHint')}</div>
      {/* on paper: what "*" means, and who printed it (151, reviews 19 and 91) */}
      <div className="print-only"><PrintedBy lang={lang} timezone={timezone} /></div>
      {picking && <BookPicker options={bookOptions} isOn={(o) => inSel(o.payer, o.book)} onClose={() => setPicking(false)} onPick={(s) => { setSel(s); setPicking(false) }} />}
    </>
  )
}

// Choose the books to show and print (153): per PT a tick for all its books, and each book on its own
function BookPicker({ options, isOn, onClose, onPick }) {
  const { t } = useT()
  // a choice made in another month: only this month's books count (a book missing here stays out of the count)
  const [on, setOn] = useState(() => new Set(options.filter(isOn).map((o) => o.key)))
  const byPayer = useMemo(() => {
    const m = new Map()
    for (const o of options) {
      const k = nameKey(o.payer)
      if (!m.has(k)) m.set(k, { payer: o.payer, books: [] })
      m.get(k).books.push(o)
    }
    return [...m.values()].sort((a, b) => a.payer.localeCompare(b.payer))
  }, [options])
  const flip = (keys, v) => setOn((s) => { const n = new Set(s); for (const k of keys) { if (v) n.add(k); else n.delete(k) } return n })
  // a PT with all its books ticked is kept as the whole PT; otherwise the books one by one
  const apply = () => {
    if (on.size === options.length) return onPick(null)
    const out = new Set()
    for (const g of byPayer) {
      if (g.books.every((b) => on.has(b.key))) out.add(ptKey(g.payer))
      else for (const b of g.books) if (on.has(b.key)) out.add(b.key)
    }
    onPick(out)
  }
  return (
    <Modal open title={t('u153.pickTitle')} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" disabled={on.size === 0} onClick={apply}>{t('u153.show', { n: on.size })}</Button></>}>
      <div className="row" style={{ gap: 10, marginBottom: 10 }}>
        <button type="button" className="linkbtn small" onClick={() => setOn(new Set(options.map((o) => o.key)))}>{t('u153.all')}</button>
        <button type="button" className="linkbtn small" onClick={() => setOn(new Set())}>{t('u153.none')}</button>
      </div>
      {byPayer.map((g) => {
        const keys = g.books.map((b) => b.key)
        const n = keys.filter((k) => on.has(k)).length
        return (
          <div key={g.payer} style={{ marginBottom: 10 }}>
            <label className="row" style={{ gap: 6, fontWeight: 700 }}>
              <input type="checkbox" checked={n === keys.length} ref={(el) => { if (el) el.indeterminate = n > 0 && n < keys.length }}
                onChange={(e) => flip(keys, e.target.checked)} />{g.payer || '—'}
            </label>
            {g.books.length > 1 || nameKey(g.books[0].book) !== nameKey(g.payer) ? g.books.map((b) => (
              <label key={b.key} className="row small" style={{ gap: 6, marginLeft: 22 }}>
                <input type="checkbox" checked={on.has(b.key)} onChange={(e) => flip([b.key], e.target.checked)} />{b.book || t('u143.noBook')}
              </label>
            )) : null}
          </div>
        )
      })}
      <div className="hint">{t('u153.pickHint')}</div>
    </Modal>
  )
}

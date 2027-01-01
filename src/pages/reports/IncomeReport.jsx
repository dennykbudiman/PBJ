import React, { useEffect, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { Button, Card, Empty, Notice, PageHead } from '../../components/ui'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { fmtDate, invoiceNo, num, rp } from '../../lib/format'
import { monthLabel } from '../../lib/calendar'
import { downloadCsv } from '../../lib/reports'

// Laporan → Pendapatan & biaya (update 168): what came in and what it cost, one month next to the year so far. A job counts
// on the day it is paid in full; the rules are in the database (acct_income). Owner only, as Buku kas: it shows salaries.
export const money = (v) => (Number(v) < 0 ? `-${rp(-Number(v))}` : rp(Number(v) || 0))

// The rows of the report, for the month and the year side by side; a row that is 0 in both is left out.
export function incomeRows(a, y, t) {
  const both = (k) => [Number(a[k]) || 0, Number(y[k]) || 0]
  const named = (list, label = (x) => x.name) => {
    const names = [...new Set([...(y[list] || []), ...(a[list] || [])].map((x) => x.name))]
    const of = (src, n) => Number((src[list] || []).find((x) => x.name === n)?.amount) || 0
    return names.map((n) => ({ key: `${list}-${n}`, label: label({ name: n }), v: [of(a, n), of(y, n)] }))
  }
  const add = (p, q) => [p[0] + q[0], p[1] + q[1]]
  const inn = [{ key: 'jobs', label: t('f168.jobs'), sub: t('f168.nInvoices', { n: num(a.jobs_n) }), v: both('jobs_income') }, ...named('other_in')]
  const out = [
    { key: 'cost', label: t('f168.jobsCost'), v: both('jobs_cost') },
    ...named('typed', (x) => t('f168.typed', { name: x.name })),
    { key: 'supplies', label: t('f168.supplies'), v: add(both('supplies_paid'), both('supplies_change')),
      sub: Number(a.supplies_change) ? t(Number(a.supplies_change) > 0 ? 'f168.suppliesLess' : 'f168.suppliesMore', { paid: money(a.supplies_paid), change: rp(Math.abs(a.supplies_change)) }) : null },
    ...named('out'),
    { key: 'po', label: t('f168.poOther'), v: both('po_other') },
    { key: 'adj', label: t('f168.stockAdj'), v: both('stock_adj') },
    { key: 'short', label: t('f168.oilShort'), v: both('oil_short') },
    { key: 'credit', label: t('f168.creditOut'), v: both('credit_out') },
  ]
  const some = (r) => r.v[0] !== 0 || r.v[1] !== 0
  return { inn: [inn[0], ...inn.slice(1).filter(some)], out: [out[0], ...out.slice(1).filter(some)] }
}

export function NotStarted({ d }) {
  const { t, lang } = useT()
  return (
    <Card><Empty icon="wallet" title={t('f168.notStarted')}>
      {d.start_on ? t('f168.startsOn', { date: fmtDate(d.start_on, lang) }) : t('f168.notStartedText')}{' '}
      <Link to="/finance/cash">{t('f168.openCash')}</Link>
    </Empty></Card>
  )
}

export default function IncomeReport() {
  const { t, lang } = useT()
  const [month, setMonth] = useState(null)   // 'YYYY-MM', or null = this month
  const [res, setRes] = useState({ d: null, error: null })
  const [open, setOpen] = useState(false)
  const seq = useRef(0)
  useEffect(() => {
    const n = ++seq.current
    setRes((r) => ({ ...r, loading: true }))
    supabase.rpc('acct_income', { p_month: month ? `${month}-01` : null }).then(({ data, error }) => {
      if (n === seq.current) setRes((r) => ({ d: error ? r.d : data, error, loading: false }))
    })
  }, [month])
  const { d, error } = res
  const head = <PageHead title={t('rep.tab.income')} sub={t('f168.sub')} />
  if (!d) return <>{head}{error ? <Notice kind="err">{errorText(error, t)}</Notice> : <div className="muted">{t('common.loading')}</div>}</>
  if (!d.started) return <>{head}<NotStarted d={d} /></>

  const shown = d.month.slice(0, 7)
  const label = monthLabel(`${shown}-01`, lang)
  const yearTo = t('f168.yearTo', { year: shown.slice(0, 4), month: label.split(' ')[0] })
  const a = d.this, y = d.year, n = d.notes
  const { inn, out } = incomeRows(a, y, t)
  const shift = (k) => {
    const [yy, mm] = shown.split('-').map(Number)
    setMonth(new Date(Date.UTC(yy, mm - 1 + k, 1)).toISOString().slice(0, 7))
  }
  const csv = () => downloadCsv(`pendapatan-biaya-${shown}.csv`, [t('f168.row'), label, yearTo], [
    [t('f168.income'), '', ''], ...inn.map((r) => [r.label, ...r.v]), [t('f168.incomeTotal'), a.income, y.income],
    [t('f168.expense'), '', ''], ...out.map((r) => [r.label, ...r.v]), [t('f168.expenseTotal'), a.expense, y.expense], [t('f168.result'), a.result, y.result]])
  const row = (r) => (
    <tr key={r.key}><td>{r.label}{r.sub && <div className="small muted">{r.sub}</div>}</td><td className="num">{money(r.v[0])}</td><td className="num muted">{money(r.v[1])}</td></tr>
  )
  const total = (k, title, strong) => (
    <tr className={strong ? 'acct-result' : 'acct-total'}><td>{title}</td><td className="num" style={Number(a[k]) < 0 ? { color: 'var(--red)' } : undefined}>{money(a[k])}</td><td className="num" style={Number(y[k]) < 0 ? { color: 'var(--red)' } : undefined}>{money(y[k])}</td></tr>
  )
  const notes = [
    d.running && t('f168.n.running', { date: fmtDate(d.to, lang) }),
    Number(n.unmatched) > 0 && <>{t('f168.n.unmatched', { amount: rp(n.unmatched) })} <Link className="no-print" to="/finance/cash">{t('f168.openCash')}</Link></>,
    n.unpaid.n > 0 && t('f168.n.unpaid', { n: num(n.unpaid.n), amount: rp(n.unpaid.amount) }),
    n.direct.n > 0 && t('f168.n.direct', { n: num(n.direct.n), amount: rp(n.direct.amount) }),
    Number(n.pt_supplies) > 0 && t('f168.n.ptSupplies', { amount: rp(n.pt_supplies) }),
    (a.typed || []).length > 0 && t('f168.n.typed'),
    n.no_cost > 0 && t('f168.n.noCost', { n: num(n.no_cost) }),
    n.no_price.length > 0 && t('f168.n.noPrice', { items: n.no_price.join(', ') }),
    Number(n.tax) > 0 && t('f168.n.tax', { amount: rp(n.tax) }),
  ].filter(Boolean)

  return (
    <>
      <PageHead title={t('rep.tab.income')} sub={t('f168.sub')} actions={(
        <div className="row wrap no-print" style={{ gap: 8 }}>
          <Button size="sm" icon="chevronLeft" onClick={() => shift(-1)} disabled={shown <= d.first_month.slice(0, 7)} aria-label={t('u142.prevMonth')} />
          <b className="acct-month">{label}</b>
          <Button size="sm" icon="chevronRight" onClick={() => shift(1)} disabled={shown >= d.today.slice(0, 7)} aria-label={t('u142.nextMonth')} />
          <Button size="sm" icon="print" onClick={() => window.print()}>{t('u142.print')}</Button>
          <Button size="sm" icon="upload" onClick={csv}>{t('rep.csv')}</Button>
        </div>
      )} />
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{errorText(error, t)}</Notice>}
      <div className="print-only print-sub">{label}</div>
      <div className={`table acct-table ${res.loading ? 'stale' : ''}`}>
        <table>
          <thead><tr><th /><th className="num">{label}</th><th className="num">{yearTo}</th></tr></thead>
          <tbody>
            <tr className="acct-head"><td colSpan={3}>{t('f168.income')}</td></tr>
            {inn.map(row)}
            {total('income', t('f168.incomeTotal'))}
            <tr className="acct-head"><td colSpan={3}>{t('f168.expense')}</td></tr>
            {out.map(row)}
            {total('expense', t('f168.expenseTotal'))}
            {total('result', t(Number(a.result) < 0 ? 'f168.resultLoss' : 'f168.result'), true)}
          </tbody>
        </table>
      </div>
      {notes.length > 0 && <Card title={t('f168.notes')} style={{ marginTop: 14 }}><ul className="acct-notes">{notes.map((x, i) => <li key={i}>{x}</li>)}</ul></Card>}
      {d.jobs.length > 0 && (
        <div style={{ marginTop: 14 }}>
          <button type="button" className="linkbtn no-print" aria-expanded={open} onClick={() => setOpen(!open)}>{t(open ? 'f168.hideJobs' : 'f168.showJobs', { n: num(d.jobs.length) })}</button>
          {open && (
            <div className="table" style={{ marginTop: 8 }}>
              <table>
                <thead><tr><th>{t('rep.col.invoice')}</th><th>{t('f168.paidOn')}</th><th className="wide-only">{t('rep.col.company')}</th><th className="num">{t('f168.in')}</th><th className="num">{t('f168.cost')}</th><th className="num">{t('f168.left')}</th></tr></thead>
                <tbody>
                  {d.jobs.map((j) => (
                    <tr key={j.ro_id}>
                      <td><Link className="rowlink" to={`/jobs/${j.ro_id}`}>{invoiceNo(j.invoice_number)}</Link>{j.plate && <div className="muted small">{j.plate}</div>}</td>
                      <td className="nowrap">{fmtDate(j.paid_day, lang)}</td><td className="wide-only">{j.company || '—'}</td>
                      <td className="num">{money(j.income)}</td><td className="num">{money(j.cost)}</td><td className="num"><b>{money(j.income - j.cost)}</b></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </div>
      )}
      <div className="hint">{t('f168.hint')}</div>
    </>
  )
}

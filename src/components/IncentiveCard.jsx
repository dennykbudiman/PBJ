import React, { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { Badge } from './ui'
import { useT } from '../lib/i18n'
import { supabase } from '../lib/supabase'
import { fmtDate, num, rp } from '../lib/format'
import { useShop } from '../context/ShopContext'
import { docLabel, docLink, errorText62 } from '../pages/IncentivePage'

// Item 62 (update 154b): "Bonus bulan ini" on the dashboard. The person on the incentive sees their own month;
// Pemilik/Admin see everyone on it (one line each, with a link to the Insentif tab). Nobody else sees it.
const monthName = (m, lang) => new Date(`${String(m).slice(0, 7)}-01T00:00:00Z`).toLocaleDateString(lang === 'en' ? 'en-GB' : 'id-ID', { month: 'long', year: 'numeric', timeZone: 'UTC' })

export default function IncentiveCard({ ownerAdmin }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const [c, setC] = useState(null)
  useEffect(() => {
    let live = true
    supabase.rpc('incentive_card').then(({ data }) => { if (live) setC(data || null) })
    return () => { live = false }
  }, [])
  const me = !ownerAdmin && c?.people?.[0]
  const mine = me?.error_list || []   // one's own errors, to see what to fix next time
  if (!c || !c.people?.length) return null
  const label = monthName(c.month, lang)

  if (ownerAdmin) {
    return (
      <section className="card inc-card" style={{ marginBottom: 16 }}>
        <div className="row wrap" style={{ gap: 8, marginBottom: 8 }}>
          <h2 style={{ margin: 0 }}>{t('u62.cardTitle', { month: label })}</h2>
          <Badge color="amber">{t('u62.estimate')}</Badge>
          <div className="spacer" /><Link className="small" to="/finance/incentive">{t('u62.toTab')} →</Link>
        </div>
        <div className="table compact flush">
          <table>
            <tbody>
              {c.people.map((p) => (
                <tr key={p.user_id}>
                  <td><b>{p.name}</b></td>
                  <td className="small">{t('u62.cardBookings', { n: p.bookings, all: p.bookings_all })}{p.spike && <> <Badge color="red">{t('u62.spikeShort')}</Badge></>}</td>
                  <td className="small">{t('u62.cardErrors', { rate: p.error_rate == null ? '—' : `${num(p.error_rate, 1)}%`, n: p.error_docs, of: p.docs })}</td>
                  <td className="num nowrap"><b>{rp(p.total)}</b></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>
    )
  }

  const p = me
  const r = p.rules || {}
  const over = p.error_rate != null && Number(p.error_rate) > Number(r.max_rate)
  return (
    <section className="card inc-card" style={{ marginBottom: 16 }}>
      <div className="row wrap" style={{ gap: 8, marginBottom: 10 }}>
        <h2 style={{ margin: 0 }}>{t('u62.cardTitle', { month: label })}</h2>
        {!p.locked && <Badge color="amber">{t('u62.estimate')}</Badge>}
        {r.paper && <Badge color="blue">{t('u62.paper')}</Badge>}
        <div className="spacer" /><b style={{ fontSize: 20 }}>{rp(p.total)}</b>
      </div>
      <div className="dashgrid inc-tiles">
        <div className="card dashtile">
          <div className="dashtile-head"><span>{t('u62.tileBookings')}</span></div>
          <div className="dashtile-value">{p.bookings} <span className="muted" style={{ fontSize: 14 }}>/ {p.bookings_all}</span></div>
          <div className="dashtile-note">{t('u62.tileBookingsNote', { amount: rp(r.booking_amount), total: rp(p.booking_amount), cap: r.uncapped ? t('u62.noCap') : rp(r.booking_cap) })}</div>
        </div>
        <div className={`card dashtile ${over ? 'danger' : ''}`}>
          <div className="dashtile-head"><span>{t('u62.tileClean')}</span></div>
          <div className="dashtile-value">{p.error_rate == null ? '—' : `${num(p.error_rate, 1)}%`}</div>
          <div className="dashtile-note">{t('u62.tileCleanNote', { n: p.error_docs, of: p.docs, rate: num(r.max_rate, 1), amount: rp(p.clean_amount) })}</div>
        </div>
      </div>
      {mine?.length > 0 && (
        <>
          <div className="sectionlabel">{t('u62.cardErrorsTitle')}</div>
          <div className="table compact flush">
            <table>
              <thead><tr><th>{t('u62.col.doc')}</th><th>{t('u62.col.date')}</th><th>{t('u62.col.errors')}</th></tr></thead>
              <tbody>
                {mine.map((e, i) => (
                  <tr key={i}>
                    <td className="nowrap">{docLink(e) ? <Link to={docLink(e)}>{docLabel(e, t)}</Link> : docLabel(e, t)}</td>
                    <td className="nowrap">{fmtDate(e.issued_at, lang, timezone)}</td>
                    <td className="small">{e.errors.map((x) => errorText62(x, t)).join('; ')}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </>
      )}
      <div className="hint" style={{ marginTop: 8 }}>{t('u62.cardHint', { hours: num(r.min_hours ?? 2, 0) })}</div>
    </section>
  )
}

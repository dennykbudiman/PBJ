import React, { useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { Button, Notice, SubTabs } from './ui'
import { useShop } from '../context/ShopContext'
import { useT } from '../lib/i18n'
import { supabase, errorText } from '../lib/supabase'
import { fmtDate, jobNo, km, num } from '../lib/format'
import { vehicleName } from '../lib/customers'
import { shopParts } from '../lib/calendar'
import AppointmentModal from '../pages/calendar/AppointmentModal'

const LISTS = ['overdue', 'due_soon', 'never']
const FIRST_GROUPS = 4 // companies shown before "Show all"

// 156: "Truk perlu dipanggil" on the dashboard of the people who book trucks in (edit_jobs: Owner, Admin, Service
// advisor). The lists come from bring_in_list(); grouped by company with who to call; a truck already booked or in the
// shop says so instead of showing "Booking".
export default function BringInPanel() {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const [d, setD] = useState(null)
  const [error, setError] = useState(null)
  const [tab, setTab] = useState(null)
  const [all, setAll] = useState(false)
  const [booking, setBooking] = useState(null)
  const [n, setN] = useState(0) // bump to reload

  useEffect(() => {
    let live = true
    supabase.rpc('bring_in_list').then(({ data, error: err }) => {
      if (!live) return
      setD(data || null); setError(err || null)
    })
    return () => { live = false }
  }, [n])

  const counts = d?.counts || {}
  // the most pressing list that has trucks in it, until someone picks a tab
  const active = tab || LISTS.find((x) => Number(counts[x]) > 0) || 'overdue'

  const groups = useMemo(() => {
    const out = []
    const at = {}
    for (const r of d?.rows || []) {
      if (r.list !== active) continue
      const key = r.customer_id || '-'
      if (!(key in at)) { at[key] = out.length; out.push({ key, company: r.company, rows: [] }) }
      out[at[key]].rows.push(r)
    }
    return out
  }, [d, active])

  // (no panel at all while the database part isn't there yet: PostgREST's "function not found")
  if (error?.code === 'PGRST202') return null
  if (error) return <Notice kind="err" style={{ marginBottom: 12 }}>{errorText(error, t)}</Notice>
  if (!d) return null
  const total = LISTS.reduce((a, x) => a + (Number(counts[x]) || 0), 0)
  const shown = all ? groups : groups.slice(0, FIRST_GROUPS)
  const bookedHere = (d.rows || []).filter((r) => r.list === active && (r.appointment || r.in_shop)).length

  return (
    <section className="bringin" aria-labelledby="bringin-h">
      <h2 className="dash-h" id="bringin-h">{t('u156.title')}{total ? <span className="muted small"> · {num(total)}</span> : null}</h2>
      <div className="row wrap" style={{ gap: 8, marginBottom: 8, alignItems: 'baseline' }}>
        <div className="small muted" style={{ flex: '1 1 320px' }}>{t('u156.sub', { every: num(d.every_km ?? 5000), soon: num(d.soon_km ?? (d.every_km ?? 5000) - 1000) })}</div>
        {/* 158: the QR stickers for the trucks' cabs */}
        <Link className="small" to="/print/km-qr">{t('u158.panel.printQr')}</Link>
      </div>
      <SubTabs tabs={LISTS.map((x) => ({ value: x, label: t(`u156.tab.${x}`, { n: num(counts[x] || 0) }) }))} active={active}
        onChange={(x) => { setTab(x); setAll(false) }} />
      {groups.length === 0 ? (
        <div className="card muted" style={{ marginTop: 8 }}>{t(`u156.none.${active}`)}</div>
      ) : (
        <>
          {bookedHere > 0 && <div className="small muted" style={{ margin: '8px 0' }}>{t('u156.booked', { n: bookedHere })}</div>}
          {shown.map((g) => {
            const co = d.companies?.[g.key]
            const people = [
              ...(co?.contacts || []).map((c) => ({ name: c.name, phone: c.phone, cm: c.role === 'fleet_manager' })),
              ...(co?.cms || []).map((c) => ({ name: c.name, phone: c.phone, cm: true })),
            ].filter((p, i, a) => a.findIndex((q) => q.name.trim().toLowerCase() === p.name.trim().toLowerCase()) === i)
            return (
              <div key={g.key} className="card bringin-group">
                <div className="row wrap bringin-head">
                  <b>{g.company || t('u156.noCompany')}</b>
                  <span className="muted small">{t(g.rows.length === 1 ? 'u156.truck1' : 'u156.trucks', { n: g.rows.length })}</span>
                  <div className="spacer" />
                  <span className="small bringin-people">
                    {people.length ? people.map((p, i) => (
                      <span key={i}>
                        {i > 0 && ' · '}
                        {p.cm && <span className="muted">{t('u156.cm')} </span>}{p.name}
                        {p.phone && <> <a href={`tel:${p.phone.replace(/[^\d+]/g, '')}`}>{p.phone}</a></>}
                      </span>
                    )) : co?.phone ? <a href={`tel:${co.phone.replace(/[^\d+]/g, '')}`}>{co.phone}</a> : null}
                  </span>
                </div>
                {g.rows.map((r) => (
                  <div key={r.vehicle_id} className="bringin-row">
                    <div className="bringin-truck">
                      <Link className="rowlink" to={`/customers/vehicles/${r.vehicle_id}`}><b>{r.plate}</b></Link>
                      <span className="muted small"> {[vehicleName(r), r.km != null ? km(r.km) : null].filter(Boolean).join(' · ')}</span>
                      <div className="small muted">
                        {[
                          r.last_day ? t(r.last_source === 'preapp' ? 'p164.lastOil' : 'u156.lastJob', { date: fmtDate(r.last_day, lang), n: num(r.days_since) }) : t('u156.neverJob'),
                          r.why === 'km' && r.km_since != null ? t('u158.panel.byKm', { km: num(r.km_since) }) : null,
                          r.reading ? t('u158.panel.reading', { km: km(r.reading.km), when: fmtDate(r.reading.at, lang, timezone) }) + (r.reading.to_check ? ` (${t('u158.panel.toCheck')})` : '') : null,
                          r.schedule ? `${t('u156.byPlan', { name: r.schedule.name })} (${t('u156.duePoint', { what: [r.schedule.due_km != null ? km(r.schedule.due_km) : null, r.schedule.due_date ? fmtDate(r.schedule.due_date, lang) : null].filter(Boolean).join(' / ') })})` : null,
                          r.driver ? t('u156.driver', { name: r.driver }) : null,
                        ].filter(Boolean).join(' · ')}
                      </div>
                    </div>
                    <div className="bringin-act">
                      {r.in_shop ? <Link className="small" to={`/jobs/${r.in_shop.id}`}>{t('u156.inShop', { n: jobNo(r.in_shop.job_number) })}</Link>
                        : r.appointment ? <Link className="small" to={`/work/calendar?v=day&d=${shopParts(r.appointment.start_time, timezone).date}`}>{t('u156.bookedOn', { when: fmtDate(r.appointment.start_time, lang, timezone) })}</Link>
                        : <Button size="sm" onClick={() => setBooking(r)} aria-label={t('u156.bookPlate', { plate: r.plate })}>{t('u156.book')}</Button>}
                    </div>
                  </div>
                ))}
              </div>
            )
          })}
          {groups.length > FIRST_GROUPS && (
            <button type="button" className="linkbtn small" onClick={() => setAll((x) => !x)}>
              {all ? t('u156.showLess') : t('u156.showAll', { n: groups.length })}
            </button>
          )}
        </>
      )}
      <AppointmentModal open={!!booking} onClose={() => setBooking(null)}
        defaults={booking ? { customer_id: booking.customer_id, vehicle_id: booking.vehicle_id, title: t('u156.apptTitle') } : null}
        onSaved={() => { setBooking(null); setN((x) => x + 1) }} />
    </section>
  )
}

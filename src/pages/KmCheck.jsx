import React, { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { Page } from '../components/Layout'
import { Empty, Notice, PageHead } from '../components/ui'
import { KmCheckButtons, KmMarkLine, KmMarks, KmPhotoLink, PhotoTaken } from '../components/KmReadings'
import { useAuth } from '../context/AuthContext'
import { useShop } from '../context/ShopContext'
import { useT } from '../lib/i18n'
import { supabase, errorText } from '../lib/supabase'
import { fmtDateTime, km, num } from '../lib/format'

// /km-check (158): the big km rises drivers confirmed on the QR page, for the advisor to look at the photo; 164: also km
// from another phone and with an old photo.
// 165: below it, the last marks on every truck's km: who, when and what was changed.
// Right keeps the km; Wrong takes the truck back to its highest other km.
export default function KmCheck() {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const { can } = useAuth()
  const [d, setD] = useState(null)
  const [error, setError] = useState(null)
  const [n, setN] = useState(0)
  const [hist, setHist] = useState([])
  useEffect(() => {
    let live = true
    supabase.rpc('km_to_check').then(({ data, error: err }) => { if (live) { setD(data || { count: 0, list: [] }); setError(err || null) } })
    supabase.rpc('km_mark_history').then(({ data }) => { if (live) setHist(data || []) })
    return () => { live = false }
  }, [n])
  return (
    <Page>
      <PageHead title={t('u158.check.title')} sub={t('u158.check.sub')} />
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{errorText(error, t)}</Notice>}
      {d && (d.refused || []).length > 0 && (
        <div className="card" style={{ marginBottom: 12 }}>
          <b>{t('u158.check.refused')}</b>
          <div className="small muted" style={{ margin: '2px 0 8px' }}>{t('u158.check.refusedSub')}</div>
          {d.refused.map((x) => (
            <div key={x.vehicle_id} className="trow">
              <span><Link className="rowlink" to={`/customers/vehicles/${x.vehicle_id}`}><b>{x.plate}</b></Link></span>
              <span className="small">{t('u158.check.refusedRow', { n: x.n, km: x.last_km == null ? '—' : num(x.last_km), why: t(`u158.check.why.${x.last_code}`) })}
                <span className="muted"> · {fmtDateTime(x.last_at, lang, timezone)}</span></span>
            </div>
          ))}
        </div>
      )}
      {!d ? <div className="muted">{t('common.loading')}</div> : d.list.length === 0 ? (
        <div className="card"><Empty icon="check" title={t('u158.check.none')} /></div>
      ) : (
        <div className="card" style={{ padding: 0 }}>
          {d.list.map((r) => (
            <div key={r.id} className="bringin-row">
              <div className="bringin-truck">
                <Link className="rowlink" to={`/customers/vehicles/${r.vehicle_id}`}><b>{r.plate}</b></Link>
                <span> {km(r.km)}</span>
                {r.prev_km != null && <span className="muted small"> · {t('u158.hist.rise', { km: num(r.km - r.prev_km), prev: km(r.prev_km) })}</span>}
                <KmMarks reading={r} />
                <div className="small muted">{fmtDateTime(r.read_at, lang, timezone)} · {r.driver} · <PhotoTaken at={r.taken_at} /></div>
                {r.new_phone && <div className="small muted">{t('p164.mark.phoneHint')}</div>}
                {r.old_photo && <div className="small muted">{t('p164.mark.photoHint')}</div>}
              </div>
              <div className="bringin-act row" style={{ gap: 8 }}>
                <KmPhotoLink path={r.photo_path} title={`${r.plate} · ${km(r.km)}`} taken={r.taken_at} />
                {can('edit_jobs') && <KmCheckButtons reading={r} onDone={() => setN((x) => x + 1)} />}
              </div>
            </div>
          ))}
        </div>
      )}
      {hist.length > 0 && (
        <div className="card" style={{ marginTop: 12 }}>
          <b>{t('p165.title')}</b>
          <div className="small muted" style={{ margin: '2px 0 8px' }}>{t('p165.sub')}</div>
          {hist.map((m) => (
            <div key={m.seq} className="trow">
              <span><Link className="rowlink" to={`/customers/vehicles/${m.vehicle_id}`}><b>{m.plate}</b></Link> {km(m.km)}<span className="muted small"> · {m.driver}</span></span>
              <span className="small"><KmMarkLine m={m} /></span>
            </div>
          ))}
        </div>
      )}
    </Page>
  )
}

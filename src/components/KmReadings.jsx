import React, { useCallback, useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { Badge, Button, useConfirm, useToast } from './ui'
import { useAuth } from '../context/AuthContext'
import { useOwnerAdmin } from './Paperwork'
import { useShop } from '../context/ShopContext'
import { useT } from '../lib/i18n'
import { supabase, errorText } from '../lib/supabase'
import { fmtDateTime, km, num } from '../lib/format'

const FIRST = 5

// A km photo, opened from the private bucket for staff (a link that works for 10 minutes)
export async function kmPhotoUrl(path) {
  const { data, error } = await supabase.storage.from('attachments').createSignedUrl(path, 600)
  if (error) throw error
  return data.signedUrl
}
export function KmPhotoLink({ path, label }) {
  const { t } = useT()
  const toast = useToast()
  return (
    <button type="button" className="linkbtn small" onClick={async () => {
      // open the tab first (a phone/tablet blocks a window opened after the wait), then point it at the photo
      const w = window.open('', '_blank')
      try { const url = await kmPhotoUrl(path); if (w) w.location.href = url; else window.location.href = url }
      catch (e) { if (w) w.close(); toast(errorText(e, t), 'err') }
    }}>{label || t('u158.hist.photo')}</button>
  )
}

// Right / Wrong for a reading (people who book trucks in: edit_jobs)
export function KmCheckButtons({ reading, onDone }) {
  const { t } = useT()
  const toast = useToast()
  const [busy, setBusy] = useState(null)
  async function mark(ok) {
    setBusy(ok ? 'ok' : 'wrong')
    const { error } = await supabase.rpc('km_reading_check', { p_id: reading.id, p_ok: ok })
    setBusy(null)
    if (error) return toast(errorText(error, t), 'err')
    onDone?.()
  }
  return (
    <span className="row" style={{ gap: 6 }}>
      {reading.check_status !== 'ok' && <Button size="sm" loading={busy === 'ok'} disabled={!!busy} onClick={() => mark(true)}>{t('u158.hist.markOk')}</Button>}
      {reading.check_status !== 'wrong' && <Button size="sm" variant="danger" loading={busy === 'wrong'} disabled={!!busy} onClick={() => mark(false)}>{t('u158.hist.markWrong')}</Button>}
    </span>
  )
}

// 158: on the vehicle page, the km the drivers sent with the truck's QR (newest first), with the photo, the check,
// and Print QR / New QR.
export default function KmReadings({ vehicle, onChanged }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const { can } = useAuth()
  const ownerAdmin = useOwnerAdmin()
  const navigate = useNavigate()
  const toast = useToast()
  const [confirm, confirmEl] = useConfirm()
  const [rows, setRows] = useState(null)
  const [all, setAll] = useState(false)
  const canCheck = can('edit_jobs')
  const hasQr = vehicle.status === 'active' && !['DA0001', 'DA9999SP'].includes(String(vehicle.plate || '').replace(/\s/g, '').toUpperCase())

  const load = useCallback(async () => {
    const { data, error } = await supabase.from('vehicle_km_readings')
      .select('id, km, prev_km, prev_at, driver_name, read_at, photo_path, flagged, check_status, checked_at')
      .eq('vehicle_id', vehicle.id).order('read_at', { ascending: false }).order('id').limit(200)
    if (error) toast(errorText(error, t), 'err')
    setRows(data || [])
  }, [vehicle.id]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { setRows(null); setAll(false); load() }, [load])

  async function newQr() {
    if (!await confirm({ title: t('u158.hist.newQr'), text: t('u158.hist.newQrConfirm', { plate: vehicle.plate }), yes: t('u158.hist.newQrYes'), danger: true })) return
    const { error } = await supabase.rpc('km_qr_renew', { p_vehicle: vehicle.id })
    if (error) return toast(errorText(error, t), 'err')
    toast(t('u158.hist.newQrDone'))
    navigate(`/print/km-qr?vehicle=${vehicle.id}`)
  }

  const shown = rows ? (all ? rows : rows.slice(0, FIRST)) : []
  return (
    <div style={{ marginTop: 14 }}>
      {confirmEl}
      <div className="row wrap" style={{ gap: 6 }}>
        <div className="sectionlabel" style={{ margin: 0 }}>{t('u158.hist.title')}</div>
        <div className="spacer" />
        {canCheck && hasQr && <Button size="sm" icon="print" onClick={() => navigate(`/print/km-qr?vehicle=${vehicle.id}`)}>{t('u158.hist.printQr')}</Button>}
        {ownerAdmin && hasQr && <Button size="sm" onClick={newQr}>{t('u158.hist.newQr')}</Button>}
      </div>
      {!hasQr && canCheck && <div className="hint" style={{ marginTop: 4 }}>{t('u158.hist.noQr')}</div>}
      {rows === null ? <div className="muted small" style={{ padding: '8px 0' }}>{t('common.loading')}</div>
        : rows.length === 0 ? <div className="muted small" style={{ padding: '8px 0' }}>{t('u158.hist.none')}</div> : (
          <div style={{ marginTop: 6 }}>
            {shown.map((r) => (
              <div key={r.id} className={`histrow kmrow ${r.check_status === 'wrong' ? 'kmrow-wrong' : ''}`}>
                <span className="muted histdate">{fmtDateTime(r.read_at, lang, timezone)}</span>
                <span className="kmrow-main">
                  <b>{km(r.km)}</b>
                  {r.prev_km != null && <span className="muted small"> · {t('u158.hist.rise', { km: num(r.km - r.prev_km), prev: km(r.prev_km) })}</span>}
                  <span className="small"> · {r.driver_name}</span>
                  {' '}<KmPhotoLink path={r.photo_path} />
                  {r.check_status === 'wrong' ? <> <Badge color="gray">{t('u158.hist.wrong')}</Badge></>
                    : r.flagged && !r.check_status ? <> <Badge color="amber">{t('u158.hist.flag')}</Badge></>
                    : r.flagged && r.check_status === 'ok' ? <> <Badge color="green">{t('u158.hist.ok')}</Badge></> : null}
                </span>
                {/* any reading can be marked Salah (Benar only matters for flagged ones) */}
                {canCheck && <KmCheckButtons reading={r} onDone={() => { load(); onChanged?.() }} />}
              </div>
            ))}
            {rows.length > FIRST && (
              <button type="button" className="linkbtn small" onClick={() => setAll((x) => !x)}>
                {all ? t('u156.showLess') : t('u158.hist.more', { n: rows.length })}
              </button>
            )}
          </div>
        )}
    </div>
  )
}

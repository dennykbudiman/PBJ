import React, { useCallback, useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { Badge, Button, useConfirm, useToast } from './ui'
import { useAuth } from '../context/AuthContext'
import { useOwnerAdmin } from './Paperwork'
import PhotoViewer from './PhotoViewer'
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
// 164: "Difoto 1 Jan 2027, 14.05", or that it isn't known
export function PhotoTaken({ at }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  return <span>{at ? t('p164.taken', { when: fmtDateTime(at, lang, timezone) }) : t('p164.takenNone')}</span>
}
// The photo opens over the page, with zoom (164)
export function KmPhotoLink({ path, label, title, taken }) {
  const { t } = useT()
  const toast = useToast()
  const [url, setUrl] = useState(undefined)   // undefined closed · null loading
  async function open() {
    setUrl(null)
    try { const u = await kmPhotoUrl(path); setUrl((x) => (x === undefined ? x : u)) } catch (e) { setUrl(undefined); toast(errorText(e, t), 'err') }
  }
  return (
    <>
      <button type="button" className="linkbtn small" onClick={open}>{label || t('u158.hist.photo')}</button>
      {url !== undefined && <PhotoViewer t={t} url={url} title={title || t('u158.hist.photo')} onClose={() => setUrl(undefined)}
        caption={taken !== undefined ? <PhotoTaken at={taken} /> : null} />}
    </>
  )
}
// Why a km is to be looked at (164: another phone, an old photo; 158: a big rise)
export function KmMarks({ reading: r }) {
  const { t } = useT()
  return (
    <>
      {r.flagged && <> <Badge color="amber">{t('p164.mark.rise')}</Badge></>}
      {r.new_phone && <span title={t('p164.mark.phoneHint')}> <Badge color="amber">{t('p164.mark.phone')}</Badge></span>}
      {r.old_photo && <span title={t('p164.mark.photoHint')}> <Badge color="amber">{t('p164.mark.photo')}</Badge></span>}
    </>
  )
}

// Right / Wrong for a reading (people who book trucks in: edit_jobs). 165: once marked, only Owner/Admin can change it
// (the database refuses it too).
export function KmCheckButtons({ reading, onDone }) {
  const { t } = useT()
  const toast = useToast()
  const ownerAdmin = useOwnerAdmin()
  const [busy, setBusy] = useState(null)
  async function mark(ok) {
    setBusy(ok ? 'ok' : 'wrong')
    const { error } = await supabase.rpc('km_reading_check', { p_id: reading.id, p_ok: ok })
    setBusy(null)
    if (error) toast(errorText(error, t), 'err')   // (also when someone else marked it a moment ago: show their mark)
    onDone?.()
  }
  if (reading.check_status && !ownerAdmin) return null
  return (
    <span className="row" style={{ gap: 6 }}>
      {reading.check_status !== 'ok' && <Button size="sm" loading={busy === 'ok'} disabled={!!busy} onClick={() => mark(true)}>{t('u158.hist.markOk')}</Button>}
      {reading.check_status !== 'wrong' && <Button size="sm" variant="danger" loading={busy === 'wrong'} disabled={!!busy} onClick={() => mark(false)}>{t('u158.hist.markWrong')}</Button>}
    </span>
  )
}

// 165: who marked it and when; a changed mark says from what to what
export function KmMarkLine({ m }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const word = (s) => (s === 'ok' ? t('u158.hist.markOk') : s === 'wrong' ? t('u158.hist.markWrong') : t('p165.none'))
  const v = { to: word(m.mark), from: word(m.was), who: m.marked_by || t('p165.someone'), when: fmtDateTime(m.marked_at, lang, timezone) }
  return <>{t(m.was ? 'p165.changed' : 'p165.marked', v)}</>
}

// 158: on the vehicle page, the km the drivers sent with the truck's QR (newest first), with the photo and the check.
// 164: and the QR itself: make, print, pause, resume; new QR and delete for Pemilik/Admin.
export default function KmReadings({ vehicle, onChanged }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const { can } = useAuth()
  const ownerAdmin = useOwnerAdmin()
  const navigate = useNavigate()
  const toast = useToast()
  const [confirm, confirmEl] = useConfirm()
  const [rows, setRows] = useState(null)
  const [marks, setMarks] = useState([])   // 165: every mark on this truck's km, newest first
  const [all, setAll] = useState(false)
  const [qr, setQr] = useState(undefined)   // undefined loading · null none · { paused_at, paused_by }
  const [busy, setBusy] = useState(false)
  const canCheck = can('edit_jobs')
  const hasQr = vehicle.status === 'active' && !['DA0001', 'DA9999SP'].includes(String(vehicle.plate || '').replace(/\s/g, '').toUpperCase())

  const load = useCallback(async () => {
    supabase.rpc('km_mark_history', { p_vehicle: vehicle.id }).then(({ data }) => setMarks(data || []))
    const { data, error } = await supabase.from('vehicle_km_readings')
      .select('id, km, prev_km, prev_at, driver_name, read_at, photo_path, flagged, check_status, checked_at, new_phone, old_photo, taken_at')
      .eq('vehicle_id', vehicle.id).order('read_at', { ascending: false }).order('id').limit(200)
    if (error) toast(errorText(error, t), 'err')
    setRows(data || [])
  }, [vehicle.id]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { setRows(null); setAll(false); load() }, [load])
  const loadQr = useCallback(async () => {
    if (!canCheck || !hasQr) return
    const { data, error } = await supabase.rpc('km_qr_list', { p_vehicle: vehicle.id })
    if (error) toast(errorText(error, t), 'err')
    setQr(data?.[0] || null)
  }, [vehicle.id, canCheck, hasQr]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { setQr(undefined); loadQr() }, [loadQr])
  async function doQr(fn, args, done) {
    setBusy(true)
    const { error } = await supabase.rpc(fn, args)
    if (error) toast(errorText(error, t), 'err')
    else toast(t(done))
    await loadQr()
    setBusy(false)
  }
  async function deleteQr() {
    if (!await confirm({ title: t('p164.qr.deleteTitle', { plate: vehicle.plate }), text: t('p164.qr.deleteText'), yes: t('p164.qr.deleteYes'), danger: true })) return
    doQr('km_qr_delete', { p_vehicle: vehicle.id }, 'p164.qr.deleted')
  }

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
      </div>
      {canCheck && hasQr && qr !== undefined && (
        <div className="row wrap kmqr-state">
          {!qr ? <Badge color="gray">{t('p164.qr.none')}</Badge> : qr.paused_at
            ? <Badge color="amber">{qr.paused_by ? t('p164.qr.offBy', { when: fmtDateTime(qr.paused_at, lang, timezone), who: qr.paused_by }) : t('p164.qr.off', { when: fmtDateTime(qr.paused_at, lang, timezone) })}</Badge>
            : <Badge color="green">{t('p164.qr.on')}</Badge>}
          <div className="spacer" />
          {!qr ? <Button size="sm" variant="primary" disabled={busy} onClick={() => doQr('km_qr_add', { p_vehicles: [vehicle.id] }, 'p164.qr.made')}>{t('p164.qr.make')}</Button> : (
            <>
              <Button size="sm" icon="print" onClick={() => navigate(`/print/km-qr?vehicle=${vehicle.id}`)}>{t('u158.hist.printQr')}</Button>
              {qr.paused_at ? <Button size="sm" variant="primary" disabled={busy} onClick={() => doQr('km_qr_pause', { p_vehicle: vehicle.id, p_on: false }, 'p164.qr.resumed')}>{t('p164.qr.resume')}</Button>
                : <Button size="sm" disabled={busy} onClick={() => doQr('km_qr_pause', { p_vehicle: vehicle.id, p_on: true }, 'p164.qr.paused')}>{t('p164.qr.pause')}</Button>}
              {ownerAdmin && <Button size="sm" disabled={busy} onClick={newQr}>{t('u158.hist.newQr')}</Button>}
              {ownerAdmin && <Button size="sm" variant="danger" disabled={busy} onClick={deleteQr}>{t('p164.qr.delete')}</Button>}
            </>
          )}
        </div>
      )}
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
                  {' '}<KmPhotoLink path={r.photo_path} title={`${vehicle.plate} · ${km(r.km)}`} taken={r.taken_at} />
                  {r.check_status === 'wrong' ? <> <Badge color="gray">{t('u158.hist.wrong')}</Badge></>
                    : !r.check_status ? <KmMarks reading={r} />
                    : r.flagged || r.new_phone || r.old_photo ? <> <Badge color="green">{t('u158.hist.ok')}</Badge></> : null}
                  <span className="muted small kmrow-taken"><PhotoTaken at={r.taken_at} /></span>
                  {marks.filter((m) => m.reading_id === r.id).map((m) => <span key={m.seq} className="muted small kmrow-taken"><KmMarkLine m={m} /></span>)}
                </span>
                {/* any reading can be marked Salah (Benar only matters for flagged ones); once marked, Owner/Admin only (165) */}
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

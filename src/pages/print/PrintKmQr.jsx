import React, { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import QRCode from 'qrcode'
import { usePageTitle } from '../../lib/branding'
import { useAuth } from '../../context/AuthContext'
import { useShop } from '../../context/ShopContext'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { Badge, Button, useToast } from '../../components/ui'
import { vehicleName } from '../../lib/customers'

// /print/km-qr (158): the QR stickers of every truck that can have one (active; not DA 0001 / DA 9999 SP), or one
// truck (?vehicle=<id>). Each sticker: the plate, "Scan untuk lapor km", the QR and the company.
// 159: or the trucks ticked on Pelanggan → Kendaraan (?vehicles=<id>,<id>…); a size choice, 12 or 6 (large) to an A4
// page, remembered in this browser.
// 164: a truck gets its QR from the button, not by opening this page; back goes to where you came from; the workshop's
// name and phone number on the sticker are typed here; the stickers keep their size and as many as fit go on whatever
// paper is chosen in the print window.
// The stickers are permanent: the address they open is the shop's fixed public address (VITE_PUBLIC_APP_URL), not
// whichever address this page happens to be opened on; shown on the print bar so a wrong one is noticed.
export const kmBase = () => (import.meta.env.VITE_PUBLIC_APP_URL || window.location.origin).replace(/\/+$/, '')
export const kmLink = (token) => `${kmBase()}/k/${token}`

const SIZE_KEY = 'axle.kmQrSize'
const readSize = () => { try { return localStorage.getItem(SIZE_KEY) === '6' ? '6' : '12' } catch { return '12' } }

// 164: the page rule is here too, for browsers that don't know named pages (Safari); it is gone when the page closes
const PAGE_CSS = '@page { size: auto; margin: 8mm; @bottom-right { content: none; } }'

export default function PrintKmQr() {
  const { t } = useT()
  const toast = useToast()
  const navigate = useNavigate()
  const { can } = useAuth()
  const { shopName } = useShop()
  const params = new URLSearchParams(window.location.search)
  const vehicle = params.get('vehicle')
  const vehiclesParam = params.has('vehicles') ? params.get('vehicles') : null
  const [rows, setRows] = useState(null)
  const [missing, setMissing] = useState([])   // trucks asked for that have no QR yet
  const [skipped, setSkipped] = useState(0)
  const [error, setError] = useState(null)
  const [size, setSize] = useState(readSize)
  const [making, setMaking] = useState(false)
  const [again, setAgain] = useState(0)
  usePageTitle(t('u158.print.title'), { alone: true })

  const changeSize = (v) => { setSize(v); try { localStorage.setItem(SIZE_KEY, v) } catch { /* private window */ } }
  // back to where you were; opened on its own (a new tab), to the truck or the vehicle list
  const back = () => {
    if (window.history.state?.idx > 0) navigate(-1)
    else navigate(vehicle ? `/customers/vehicles/${vehicle}` : '/customers/vehicles', { replace: true })
  }

  useEffect(() => {
    let live = true
    const wanted = vehiclesParam !== null ? new Set(vehiclesParam.split(',').filter(Boolean)) : vehicle ? new Set([vehicle]) : null
    Promise.all([supabase.rpc('km_qr_list', { p_vehicle: vehicle || null }), supabase.rpc('km_qr_missing')]).then(async ([have, lack]) => {
      if (!live) return
      const err = have.error || lack.error
      if (err) { setError(err); setRows([]); return }
      setError(null)
      const pick = (l) => (wanted ? (l || []).filter((r) => wanted.has(r.vehicle_id)) : (l || []))
      const list = pick(have.data), none = pick(lack.data)
      setMissing(none)
      setSkipped(wanted ? wanted.size - list.length - none.length : 0)
      const out = await Promise.all(list.map(async (r) => ({
        ...r, img: await QRCode.toDataURL(kmLink(r.token), { margin: 1, width: 600, errorCorrectionLevel: 'M' }),
      })))
      if (live) setRows(out)
    })
    return () => { live = false }
  }, [vehicle, vehiclesParam, again])

  async function makeMissing() {
    setMaking(true)
    const { error: err } = await supabase.rpc('km_qr_add', { p_vehicles: missing.map((m) => m.vehicle_id) })
    setMaking(false)
    if (err) return toast(errorText(err, t), 'err')
    setAgain((n) => n + 1)
  }

  return (
    <div className="kmqr-print">
      <style>{PAGE_CSS}</style>
      <div className="no-print kmqr-bar">
        <button type="button" className="linkbtn" onClick={back}>← {t('p164.st.back')}</button>
        <b>{t('u158.print.title')}</b>
        {rows && <span className="muted small">{t('u158.print.count', { n: rows.length })}</span>}
        <span className="muted small">{t('u158.print.link', { url: kmBase() })}</span>
        <div className="spacer" />
        <label className="small row" style={{ gap: 6 }}>{t('u159.print.size')}
          <select className="select" value={size} onChange={(e) => changeSize(e.target.value)} aria-label={t('u159.print.size')}>
            <option value="12">{t('u159.print.size12')}</option>
            <option value="6">{t('u159.print.size6')}</option>
          </select>
        </label>
        <button type="button" className="btn primary" onClick={() => window.print()} disabled={!rows || !rows.length}>{t('job.print')}</button>
      </div>
      {can('edit_jobs') && <ContactForm />}
      <div className="no-print muted small kmqr-note">{t('p164.st.paper')}</div>
      {error && <div className="no-print" style={{ padding: 16, color: 'var(--red)' }}>{errorText(error, t)}</div>}
      {rows && missing.length > 0 && (
        <div className="no-print kmqr-note row wrap" style={{ gap: 8 }}>
          <span>{t(missing.length === 1 ? 'p164.st.missing1' : 'p164.st.missing', { n: missing.length })} <b>{missing.slice(0, 8).map((m) => m.plate).join(', ')}{missing.length > 8 ? ' …' : ''}</b></span>
          <Button size="sm" variant="primary" loading={making} onClick={makeMissing}>{t(missing.length === 1 ? 'p164.st.makeOne' : 'p164.st.makeAll')}</Button>
        </div>
      )}
      {skipped > 0 && <div className="no-print muted small kmqr-note">{t('u159.print.skipped', { n: skipped })}</div>}
      {!rows ? <div className="no-print muted" style={{ padding: 16 }}>{t('common.loading')}</div>
        : rows.length === 0 ? (!error && <div className="no-print" style={{ padding: 16 }}>{t('p164.st.none')}</div>) : (
          <div className={`kmqr-sheet ${size === '6' ? 'kmqr-big' : ''}`}>
            {rows.map((r) => (
              <div key={r.vehicle_id} className="kmqr-card">
                {r.paused_at && <span className="no-print kmqr-paused"><Badge color="amber">{t('p164.st.paused')}</Badge></span>}
                <div className="kmqr-plate">{r.plate}</div>
                <div className="kmqr-scan">{t('u158.print.scan')}</div>
                <img src={r.img} alt={`QR ${r.plate}`} />
                <div className="kmqr-steps">{t('u158.print.steps')}</div>
                <div className="kmqr-co">{[r.company, vehicleName(r)].filter(Boolean).join(' · ')}</div>
                <StickerContact shopName={shopName} />
              </div>
            ))}
          </div>
        )}
    </div>
  )
}

// The last line of a sticker: who to call at the workshop; while nobody is filled in, the workshop's name as before
function StickerContact({ shopName }) {
  const { t } = useT()
  const { settings } = useShop()
  const name = settings?.km_contact_name, phone = settings?.km_contact_phone
  if (!name && !phone) return shopName ? <div className="kmqr-shop">{shopName}</div> : null
  return (
    <div className="kmqr-contact">
      <div className="kmqr-who">{name ? t('p164.st.contact', { who: name }) : t('p164.st.contact', { who: '' }).trimEnd()}</div>
      {phone && <div className="kmqr-phone">{phone}</div>}
    </div>
  )
}

function ContactForm() {
  const { t } = useT()
  const toast = useToast()
  const { settings, setSettings } = useShop()
  const was = { name: settings?.km_contact_name || '', phone: settings?.km_contact_phone || '' }
  const [name, setName] = useState(null)      // null: as saved
  const [phone, setPhone] = useState(null)
  const [busy, setBusy] = useState(false)
  if (!settings) return null
  const now = { name: name ?? was.name, phone: phone ?? was.phone }
  const changed = now.name.trim() !== was.name || now.phone.trim() !== was.phone
  async function save(e) {
    e.preventDefault()
    setBusy(true)
    const { data, error } = await supabase.rpc('km_sticker_save', { p_name: now.name, p_phone: now.phone })
    setBusy(false)
    if (error) return toast(errorText(error, t), 'err')
    setSettings({ ...settings, km_contact_name: data.name, km_contact_phone: data.phone })
    setName(null); setPhone(null)
    toast(t('p164.st.saved'))
  }
  return (
    <form className="no-print kmqr-contactform" onSubmit={save}>
      <b className="small">{t('p164.st.edit')}</b>
      <input className="input" value={now.name} maxLength={60} onChange={(e) => setName(e.target.value)} placeholder={`${t('p164.st.name')} (${t('p164.st.empty')})`} aria-label={t('p164.st.name')} autoComplete="off" />
      <input className="input" value={now.phone} maxLength={30} inputMode="tel" onChange={(e) => setPhone(e.target.value)} placeholder={`${t('p164.st.phone')} (${t('p164.st.empty')})`} aria-label={t('p164.st.phone')} autoComplete="off" />
      <Button type="submit" size="sm" variant="primary" loading={busy} disabled={!changed}>{t('common.save')}</Button>
      <span className="muted small">{t('p164.st.hint')}</span>
    </form>
  )
}

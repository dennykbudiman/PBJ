import React, { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import QRCode from 'qrcode'
import { usePageTitle } from '../../lib/branding'
import { useShop } from '../../context/ShopContext'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { vehicleName } from '../../lib/customers'

// /print/km-qr (158): the QR stickers of every truck that can have one (active; not DA 0001 / DA 9999 SP), or one
// truck (?vehicle=<id>). Each sticker: the plate, "Scan untuk lapor km", the QR and the company. Trucks without a QR
// get one when this page is opened. 12 to an A4 page.
// 159: or the trucks ticked on Pelanggan → Kendaraan (?vehicles=<id>,<id>…); a size choice, 12 or 6 (large) to an A4
// page, remembered in this browser.
// The stickers are permanent: the address they open is the shop's fixed public address (VITE_PUBLIC_APP_URL), not
// whichever address this page happens to be opened on; shown on the print bar so a wrong one is noticed.
export const kmBase = () => (import.meta.env.VITE_PUBLIC_APP_URL || window.location.origin).replace(/\/+$/, '')
export const kmLink = (token) => `${kmBase()}/k/${token}`

const SIZE_KEY = 'axle.kmQrSize'
const readSize = () => { try { return localStorage.getItem(SIZE_KEY) === '6' ? '6' : '12' } catch { return '12' } }

export default function PrintKmQr() {
  const { t } = useT()
  const { shopName } = useShop()
  const params = new URLSearchParams(window.location.search)
  const vehicle = params.get('vehicle')
  const vehiclesParam = params.has('vehicles') ? params.get('vehicles') : null
  const [rows, setRows] = useState(null)
  const [skipped, setSkipped] = useState(0)
  const [error, setError] = useState(null)
  const [size, setSize] = useState(readSize)
  usePageTitle(t('u158.print.title'), { alone: true })

  const changeSize = (v) => { setSize(v); try { localStorage.setItem(SIZE_KEY, v) } catch { /* private window */ } }

  useEffect(() => {
    let live = true
    const wanted = vehiclesParam !== null ? new Set(vehiclesParam.split(',').filter(Boolean)) : null
    supabase.rpc('km_qr_list', { p_vehicle: vehicle || null }).then(async ({ data, error: err }) => {
      if (!live) return
      if (err) { setError(err); setRows([]); return }
      const list = wanted ? (data || []).filter((r) => wanted.has(r.vehicle_id)) : (data || [])
      setSkipped(wanted ? wanted.size - list.length : 0)
      const out = await Promise.all(list.map(async (r) => ({
        ...r, img: await QRCode.toDataURL(kmLink(r.token), { margin: 1, width: 600, errorCorrectionLevel: 'M' }),
      })))
      if (live) setRows(out)
    })
    return () => { live = false }
  }, [vehicle, vehiclesParam])

  return (
    <div className="kmqr-print">
      <div className="no-print kmqr-bar">
        {vehiclesParam !== null ? <Link to="/customers/vehicles" className="linkbtn">← {t('u159.print.back')}</Link>
          : <Link to="/" className="linkbtn">← {shopName || 'Axle'}</Link>}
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
      {error && <div className="no-print" style={{ padding: 16, color: 'var(--red)' }}>{errorText(error, t)}</div>}
      {skipped > 0 && <div className="no-print muted small" style={{ padding: '8px 16px 0' }}>{t('u159.print.skipped', { n: skipped })}</div>}
      {!rows ? <div className="no-print muted" style={{ padding: 16 }}>{t('common.loading')}</div>
        : rows.length === 0 ? <div style={{ padding: 16 }}>{t('u158.print.none')}</div> : (
          <div className={`kmqr-sheet ${size === '6' ? 'kmqr-big' : ''}`}>
            {rows.map((r) => (
              <div key={r.vehicle_id} className="kmqr-card">
                <div className="kmqr-plate">{r.plate}</div>
                <div className="kmqr-scan">{t('u158.print.scan')}</div>
                <img src={r.img} alt={`QR ${r.plate}`} />
                <div className="kmqr-steps">{t('u158.print.steps')}</div>
                <div className="kmqr-co">{[r.company, vehicleName(r)].filter(Boolean).join(' · ')}</div>
                {shopName && <div className="kmqr-shop">{shopName}</div>}
              </div>
            ))}
          </div>
        )}
    </div>
  )
}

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
// The stickers are permanent: the address they open is the shop's fixed public address (VITE_PUBLIC_APP_URL), not
// whichever address this page happens to be opened on; shown on the print bar so a wrong one is noticed.
export const kmBase = () => (import.meta.env.VITE_PUBLIC_APP_URL || window.location.origin).replace(/\/+$/, '')
export const kmLink = (token) => `${kmBase()}/k/${token}`

export default function PrintKmQr() {
  const { t } = useT()
  const { shopName } = useShop()
  const vehicle = new URLSearchParams(window.location.search).get('vehicle')
  const [rows, setRows] = useState(null)
  const [error, setError] = useState(null)
  usePageTitle(t('u158.print.title'), { alone: true })

  useEffect(() => {
    let live = true
    supabase.rpc('km_qr_list', { p_vehicle: vehicle || null }).then(async ({ data, error: err }) => {
      if (!live) return
      if (err) { setError(err); setRows([]); return }
      const out = await Promise.all((data || []).map(async (r) => ({
        ...r, img: await QRCode.toDataURL(kmLink(r.token), { margin: 1, width: 300, errorCorrectionLevel: 'M' }),
      })))
      if (live) setRows(out)
    })
    return () => { live = false }
  }, [vehicle])

  return (
    <div className="kmqr-print">
      <div className="no-print kmqr-bar">
        <Link to="/" className="linkbtn">← {shopName || 'Axle'}</Link>
        <b>{t('u158.print.title')}</b>
        {rows && <span className="muted small">{t('u158.print.count', { n: rows.length })}</span>}
        <span className="muted small">{t('u158.print.link', { url: kmBase() })}</span>
        <div className="spacer" />
        <button type="button" className="btn primary" onClick={() => window.print()} disabled={!rows || !rows.length}>{t('job.print')}</button>
      </div>
      {error && <div className="no-print" style={{ padding: 16, color: 'var(--red)' }}>{errorText(error, t)}</div>}
      {!rows ? <div className="no-print muted" style={{ padding: 16 }}>{t('common.loading')}</div>
        : rows.length === 0 ? <div style={{ padding: 16 }}>{t('u158.print.none')}</div> : (
          <div className="kmqr-sheet">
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

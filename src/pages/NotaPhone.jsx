import React, { useEffect, useRef, useState } from 'react'
import { Button, Notice } from '../components/ui'
import { useShop } from '../context/ShopContext'
import { translate } from '../lib/i18n'
import { compressNota } from '../lib/nota'
import { photoTakenAt } from '../lib/photo'
import PhotoViewer from '../components/PhotoViewer'

// Item 62 (update 154b): the phone page behind the QR in "Terima part". No sign-in: the token in the address lets this
// page add photos to ONE nota for 15 minutes, nothing else. It shows the PO number and the supplier, never prices.
const FN = `${import.meta.env.VITE_SUPABASE_URL}/functions/v1/nota-upload`
const KEY = import.meta.env.VITE_SUPABASE_ANON_KEY

// The phone usually has no sign-in, so no language setting: Indonesian, unless this browser chose English before.
const phoneLang = () => { try { return localStorage.getItem('axle.lang') === 'en' ? 'en' : 'id' } catch { return 'id' } }

export default function NotaPhone() {
  const lang = phoneLang()
  const t = (key, vars) => translate(lang, key, vars)
  const { shopName } = useShop()
  const token = window.location.pathname.replace(/^\/n\//, '').replace(/\/.*$/, '')
  const [info, setInfo] = useState(null)      // { po_number, supplier, pages, expires_at } | { code }
  const [shots, setShots] = useState([])      // [{ file, url }]
  const [busy, setBusy] = useState(null)      // { i, n }
  const [sent, setSent] = useState(0)
  const [fail, setFail] = useState(null)
  const [big, setBig] = useState(null)        // the photo over the whole screen (164)
  const cam = useRef(null)
  const gallery = useRef(null)

  useEffect(() => {
    document.title = t('u62.phone.title')
    fetch(`${FN}?t=${encodeURIComponent(token)}`, { headers: { apikey: KEY } })
      .then(async (r) => { const b = await r.json().catch(() => ({})); setInfo(r.ok ? b : { code: r.status === 410 ? 'EXPIRED' : 'FAILED' }) })
      .catch(() => setInfo({ code: 'NETWORK' }))
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
  // the previews are freed when they go (a phone tab holds little memory; review)
  const drop = (i) => setShots((x) => { if (x[i]?.url) URL.revokeObjectURL(x[i].url); return x.filter((_, j) => j !== i) })

  const add = (files) => {
    setFail(null)
    setShots((x) => [...x, ...files.map((file) => ({ file, url: file.type === 'application/pdf' ? null : URL.createObjectURL(file) }))].slice(0, 10))
  }
  async function send() {
    setFail(null)
    let done = 0
    for (let i = 0; i < shots.length; i++) {
      setBusy({ i: i + 1, n: shots.length })
      try {
        const taken = await photoTakenAt(shots[i].file)   // 164: before it is made smaller
        const { blob, ext } = await compressNota(shots[i].file)
        const form = new FormData()
        form.set('t', token)
        if (taken) form.set('taken', taken)
        form.set('file', blob, `nota.${ext}`)
        const r = await fetch(FN, { method: 'POST', body: form, headers: { apikey: KEY } })
        const body = await r.json().catch(() => ({}))
        if (!r.ok) {
          const key = `u62.phone.err.${body.code || 'FAILED'}`
          setFail(t(key) === key ? t('u62.phone.err.FAILED') : t(key))
          break
        }
        done++
      } catch (e) {
        setFail(t(e?.message === 'NOTA_BAD_TYPE' ? 'u62.phone.err.BAD_TYPE' : e instanceof TypeError ? 'u62.phone.err.NETWORK' : 'u62.phone.err.FAILED'))
        break
      }
    }
    setBusy(null)
    setSent((x) => x + done)
    setShots((x) => { x.slice(0, done).forEach((s) => s.url && URL.revokeObjectURL(s.url)); return x.slice(done) })
  }

  const expires = info?.expires_at
    ? new Date(info.expires_at).toLocaleTimeString(lang === 'en' ? 'en-GB' : 'id-ID', { hour: '2-digit', minute: '2-digit', timeZone: info.timezone || 'Asia/Makassar' })
    : null
  return (
    <div className="nota-phone">
      <div className="nota-phone-bar">{shopName ? `${shopName} · ` : ''}{t('u62.phone.title')}</div>
      <div style={{ padding: 16 }}>
        {!info ? <div className="muted">{t('common.loading')}</div> : info.code ? (
          <Notice kind="warn">{t(`u62.phone.err.${['NETWORK', 'FAILED'].includes(info.code) ? info.code : 'EXPIRED'}`)}</Notice>
        ) : (
          <>
            <div className="card" style={{ marginBottom: 12 }}>
              <div className="small muted">PO</div>
              <div style={{ fontSize: 20, fontWeight: 800 }}>{info.po_number || '—'}</div>
              <div>{info.supplier}</div>
              {expires && <div className="small muted" style={{ marginTop: 4 }}>{t('u62.phone.valid', { time: expires })}</div>}
              {Number(info.pages) > 0 && <div className="small" style={{ marginTop: 4 }}>{t('u62.phone.already', { n: info.pages })}</div>}
            </div>
            {fail && <Notice kind="err" style={{ marginBottom: 10 }}>{fail}</Notice>}
            {sent > 0 && shots.length === 0 && (
              <Notice kind="ok" style={{ marginBottom: 12, textAlign: 'center', fontSize: 15 }}>
                ✓ {t('u62.phone.sent', { n: sent })}<br /><span className="small">{t('u62.phone.continue')}</span>
              </Notice>
            )}
            {shots.length > 0 && (
              <div className="nota-phone-shots">
                {shots.map((s, i) => (
                  <div key={i} className="nota-phone-shot">
                    {s.url ? <img src={s.url} alt={t('p164.open')} role="button" tabIndex={0} onClick={() => setBig(s.url)} onKeyDown={(e) => { if (e.key === 'Enter') setBig(s.url) }} /> : <span className="small">PDF</span>}
                    {!busy && <button type="button" onClick={() => drop(i)} aria-label={t('u62.removePage')}>×</button>}
                  </div>
                ))}
                {!busy && shots.length < 10 && <button type="button" className="btn nota-phone-more" onClick={() => cam.current?.click()}>+ {t('u62.phone.morePage')}</button>}
              </div>
            )}
            {big && <PhotoViewer t={t} url={big} title={t('u62.page')} onClose={() => setBig(null)} />}
            {shots.length > 0 ? (
              <Button variant="primary" className="nota-phone-big" loading={!!busy} onClick={send}>
                {busy ? t('u62.phone.sending', { i: busy.i, n: busy.n }) : t('u62.phone.send', { n: shots.length })}
              </Button>
            ) : (
              <>
                <Button variant="primary" className="nota-phone-big" onClick={() => cam.current?.click()}>📷 {sent ? t('u62.phone.another') : t('u62.phone.take')}</Button>
                <div className="hint" style={{ textAlign: 'center', marginTop: 8 }}>{t('u62.phone.tip')}</div>
              </>
            )}
            <div style={{ textAlign: 'center', marginTop: 12 }}>
              <button type="button" className="linkbtn small" onClick={() => gallery.current?.click()}>{t('u62.phone.gallery')}</button>
            </div>
            <input ref={cam} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { add([...(e.target.files || [])]); e.target.value = '' }} />
            <input ref={gallery} type="file" accept="image/*,application/pdf" multiple hidden onChange={(e) => { add([...(e.target.files || [])]); e.target.value = '' }} />
          </>
        )}
      </div>
    </div>
  )
}

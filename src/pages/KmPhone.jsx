import React, { useEffect, useRef, useState } from 'react'
import { Button, Notice } from '../components/ui'
import { useShop } from '../context/ShopContext'
import { translate } from '../lib/i18n'
import { compressNota } from '../lib/nota'
import { phoneCode, photoTakenAt } from '../lib/photo'
import PhotoViewer from '../components/PhotoViewer'

// 158: the page behind the QR stuck in each truck's cab. No sign-in: the token in the address lets a driver send km
// readings for that one truck (photo of the odometer, km, name), nothing else. It shows the plate, the truck and its
// last km; never the company or money. The rules (lower km refused, a big rise asked again) are the database's.
// 164: also sent: a random code this browser keeps (a km from another phone is marked for the shop) and when the photo
// was taken, if the photo says so. A paused QR says so.
const FN = `${import.meta.env.VITE_SUPABASE_URL}/functions/v1/km-upload`
const KEY = import.meta.env.VITE_SUPABASE_ANON_KEY

// Drivers have no sign-in, so no language setting: Indonesian, unless this browser chose English before.
const phoneLang = () => { try { return localStorage.getItem('axle.lang') === 'en' ? 'en' : 'id' } catch { return 'id' } }
const NAME_KEY = 'axle.kmDriver'
const dots = (n) => (n == null || n === '' ? '' : Number(n).toLocaleString('id-ID'))

export default function KmPhone() {
  const lang = phoneLang()
  const t = (key, vars) => translate(lang, key, vars)
  const { shopName } = useShop()
  const token = window.location.pathname.replace(/^\/k\//, '').replace(/\/.*$/, '')
  const [info, setInfo] = useState(null)       // { plate, make, model, year, last_km, last_at, driver } | { code }
  const [shot, setShot] = useState(null)       // { file, url }
  const [kmText, setKmText] = useState('')
  const [name, setName] = useState('')
  const [busy, setBusy] = useState(false)
  const [fail, setFail] = useState(null)
  const [ask, setAsk] = useState(null)         // NEEDS_CONFIRM answer: { rise, last_km, days }
  const [done, setDone] = useState(null)       // { km, flagged }
  const [big, setBig] = useState(false)        // the photo over the whole screen
  const cam = useRef(null)

  useEffect(() => {
    document.title = t('u158.phone.title')
    fetch(`${FN}?t=${encodeURIComponent(token)}`, { headers: { apikey: KEY } })
      .then(async (r) => {
        const b = await r.json().catch(() => ({}))
        if (!r.ok) return setInfo({ code: r.status === 410 ? 'INVALID' : b.code === 'PAUSED' ? 'PAUSED' : 'FAILED' })
        setInfo(b)
        // the name typed last time on this phone, else the truck's driver
        let saved = ''
        try { saved = localStorage.getItem(NAME_KEY) || '' } catch { /* private window */ }
        setName(saved || b.driver || '')
      })
      .catch(() => setInfo({ code: 'NETWORK' }))
  }, []) // eslint-disable-line react-hooks/exhaustive-deps

  const pick = (file) => {
    if (!file) return
    setFail(null)
    setShot((old) => { if (old?.url) URL.revokeObjectURL(old.url); return { file, url: URL.createObjectURL(file) } })
  }
  const kmValue = kmText.replace(/\D/g, '')

  async function send(confirm) {
    setFail(null)
    if (!shot) return setFail(t('u158.phone.needPhoto'))
    if (!kmValue) return setFail(t('u158.phone.needKm'))
    if (!name.trim()) return setFail(t('u158.phone.needName'))
    setBusy(true)
    try {
      const taken = await photoTakenAt(shot.file)   // before it is made smaller
      const { blob, ext } = await compressNota(shot.file)
      const phone = phoneCode()
      const form = new FormData()
      form.set('t', token)
      form.set('km', kmValue)
      form.set('driver', name.trim())
      if (confirm) form.set('confirm', '1')
      if (phone) form.set('phone', phone)
      if (taken) form.set('taken', taken)
      form.set('file', blob, `odometer.${ext}`)
      const r = await fetch(FN, { method: 'POST', body: form, headers: { apikey: KEY } })
      const body = await r.json().catch(() => ({}))
      if (r.ok && body.ok) {
        try { localStorage.setItem(NAME_KEY, name.trim()) } catch { /* private window */ }
        setAsk(null)
        setDone({ km: body.km, flagged: body.flagged })
        setInfo((x) => ({ ...x, last_km: body.km, last_at: new Date().toISOString() }))
        return
      }
      if (body.code === 'NEEDS_CONFIRM') return setAsk({ rise: body.rise, last: body.from_km ?? body.last_km, days: body.days })
      setAsk(null)
      const key = `u158.phone.err.${body.code || 'FAILED'}`
      setFail(t(key, { last: dots(body.last_km) }) === key ? t('u158.phone.err.FAILED') : t(key, { last: dots(body.last_km) }))
    } catch (e) {
      setFail(t(e?.message === 'NOTA_BAD_TYPE' ? 'u158.phone.err.BAD_TYPE' : e instanceof TypeError ? 'u158.phone.err.NETWORK' : 'u158.phone.err.FAILED'))
    } finally {
      setBusy(false)
    }
  }
  function again() {
    if (shot?.url) URL.revokeObjectURL(shot.url)
    setShot(null); setKmText(''); setDone(null); setFail(null); setAsk(null)
  }

  const when = info?.last_at
    ? new Date(info.last_at).toLocaleDateString(lang === 'en' ? 'en-GB' : 'id-ID', { day: 'numeric', month: 'short', year: 'numeric', timeZone: info.timezone || 'Asia/Makassar' })
    : null
  const truck = info ? [info.year, info.make, info.model].filter(Boolean).join(' ') : ''
  return (
    <div className="nota-phone">
      <div className="nota-phone-bar">{shopName ? `${shopName} · ` : ''}{t('u158.phone.title')}</div>
      <div style={{ padding: 16 }}>
        {!info ? <div className="muted">{t('common.loading')}</div> : info.code ? (
          <Notice kind="warn">{t(`u158.phone.err.${['NETWORK', 'FAILED', 'PAUSED'].includes(info.code) ? info.code : 'INVALID'}`)}</Notice>
        ) : (
          <>
            <div className="card" style={{ marginBottom: 12 }}>
              <div style={{ fontSize: 22, fontWeight: 800 }}>{info.plate}</div>
              {truck && <div>{truck}</div>}
              <div className="small muted" style={{ marginTop: 4 }}>
                {Number(info.last_km) > 0 ? t('u158.phone.last', { km: dots(info.last_km), when: when || '—' }) : t('u158.phone.lastNone')}
              </div>
            </div>
            {done ? (
              <>
                <Notice kind="ok" style={{ marginBottom: 12, textAlign: 'center', fontSize: 15 }}>
                  ✓ {t('u158.phone.saved', { km: dots(done.km) })}
                  {done.flagged && <><br /><span className="small">{t('u158.phone.savedCheck')}</span></>}
                </Notice>
                <Button className="nota-phone-big" onClick={again}>{t('u158.phone.again')}</Button>
              </>
            ) : (
              <>
                <div className="fieldlabel" style={{ marginBottom: 6 }}>{t('u158.phone.photo')}</div>
                {shot ? (
                  <div className="km-phone-shot">
                    <button type="button" className="photo-open" onClick={() => setBig(true)} aria-label={t('p164.open')}><img src={shot.url} alt={t('u158.phone.photo')} /></button>
                    <button type="button" className="btn sm" onClick={() => cam.current?.click()} disabled={busy}>📷 {t('u158.phone.retake')}</button>
                  </div>
                ) : (
                  <Button className="nota-phone-big" onClick={() => cam.current?.click()}>📷 {t('u158.phone.take')}</Button>
                )}
                {big && shot && <PhotoViewer t={t} url={shot.url} title={t('u158.phone.photo')} onClose={() => setBig(false)} />}
                <input ref={cam} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { pick(e.target.files?.[0]); e.target.value = '' }} />
                <label className="field" style={{ marginTop: 14, display: 'block' }}>
                  <span className="fieldlabel">{t('u158.phone.km')}</span>
                  <input className="input km-phone-km" inputMode="numeric" autoComplete="off" value={kmText} disabled={busy}
                    onChange={(e) => { setAsk(null); setKmText(dots(e.target.value.replace(/\D/g, '').slice(0, 7))) }} placeholder="0" />
                </label>
                <label className="field" style={{ marginTop: 10, display: 'block' }}>
                  <span className="fieldlabel">{t('u158.phone.name')}</span>
                  <input className="input" value={name} maxLength={120} disabled={busy} autoComplete="name" onChange={(e) => setName(e.target.value)} />
                </label>
                {fail && <Notice kind="err" style={{ marginTop: 12 }}>{fail}</Notice>}
                {ask ? (
                  <div className="card km-phone-ask" role="alertdialog" aria-labelledby="km-ask-h" style={{ marginTop: 12 }}>
                    <b id="km-ask-h">{t('u158.phone.confirmTitle')}</b>
                    <div style={{ fontSize: 24, fontWeight: 800, margin: '6px 0' }}>{kmText} km</div>
                    <div className="small">{ask.days == null ? t('u158.phone.confirmTextNoDate', { rise: dots(ask.rise), last: dots(ask.last) })
                      : t('u158.phone.confirmText', { rise: dots(ask.rise), last: dots(ask.last), days: ask.days })}</div>
                    <div className="row" style={{ gap: 8, marginTop: 10 }}>
                      <Button variant="primary" loading={busy} onClick={() => send(true)}>{t('u158.phone.confirmYes')}</Button>
                      <Button disabled={busy} onClick={() => setAsk(null)}>{t('u158.phone.confirmFix')}</Button>
                    </div>
                  </div>
                ) : (
                  <Button variant="primary" className="nota-phone-big" style={{ marginTop: 14 }} loading={busy} onClick={() => send(false)}>
                    {busy ? t('u158.phone.sending') : t('u158.phone.send')}
                  </Button>
                )}
              </>
            )}
          </>
        )}
      </div>
    </div>
  )
}

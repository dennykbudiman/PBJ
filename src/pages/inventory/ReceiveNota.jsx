import React, { useEffect, useMemo, useRef, useState } from 'react'
import QRCode from 'qrcode'
import { Button, Input, Modal, Notice, Textarea } from '../../components/ui'
import NotaPages from '../../components/NotaPages'
import { useShop } from '../../context/ShopContext'
import { useOwnerAdmin } from '../../components/Paperwork'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { fmtDate, num, parseDecimal, readAmount, rp } from '../../lib/format'
import { shopToday } from '../../lib/customers'
import { openQty } from '../../lib/inventory'
import { addDays } from '../../lib/calendar'
import { addNotaPage, phoneLink, readNota, removeNotaPage } from '../../lib/nota'
import { payerBookLabel } from '../../lib/books'

// Item 62 (update 154b, Denny 1 Dec): "Terima part" needs a photo of the supplier's nota. The photo comes from this
// computer or from a phone (QR, no sign-in on the phone); Claude can read it and staff check what it read; Pemilik/Admin
// can receive without a photo, with a reason.

const qtyText = (v) => (v == null || v === '' ? '' : num(v, 2))
function useOnce() {
  const r = useRef(false)
  return async (fn) => { if (r.current) return; r.current = true; try { await fn() } finally { r.current = false } }
}

// The photo area: pages so far, the QR for a phone, a file from this computer. Polls for pages sent from the phone.
export function NotaCapture({ notaId, pages, onPages, disabled }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const hhmm = (ms) => new Intl.DateTimeFormat(lang === 'en' ? 'en-GB' : 'id-ID', { hour: '2-digit', minute: '2-digit', timeZone: timezone || 'Asia/Makassar' }).format(new Date(ms))
  const [qr, setQr] = useState(null)        // { img, link, expires }
  const [qrErr, setQrErr] = useState(null)
  const [busy, setBusy] = useState(false)
  const [fail, setFail] = useState(null)
  const fileRef = useRef(null)
  const camRef = useRef(null)
  // on a phone or tablet the QR would point at the same device: offer its camera instead
  const touch = typeof window !== 'undefined' && !!window.matchMedia?.('(pointer: coarse)').matches
  const [now, setNow] = useState(Date.now())
  const count = useRef(0)
  count.current = pages.length

  const reload = async () => {
    const { data } = await supabase.from('po_nota_pages').select('id, path, mime, via, created_at').eq('nota_id', notaId).order('created_at')
    if (data) onPages(data)
  }
  // pages sent from the phone show up within seconds
  useEffect(() => {
    if (!notaId) return undefined
    reload()
    const id = setInterval(() => { if (document.visibilityState === 'visible') reload() }, 2500)
    return () => clearInterval(id)
  }, [notaId]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { const id = setInterval(() => setNow(Date.now()), 15000); return () => clearInterval(id) }, [])

  async function makeQr() {
    setQrErr(null)
    const { data, error } = await supabase.rpc('nota_qr', { p_nota: notaId })
    if (error) return setQrErr(errorText(error, t))
    const link = phoneLink(data.token)
    const img = await QRCode.toDataURL(link, { margin: 1, width: 360, errorCorrectionLevel: 'M' })
    setQr({ img, link, expires: Date.now() + (Number(data.valid_seconds) || 900) * 1000 })
  }
  useEffect(() => { if (notaId && !disabled) makeQr() }, [notaId, disabled]) // eslint-disable-line react-hooks/exhaustive-deps

  async function pick(files) {
    setFail(null); setBusy(true)
    try {
      for (const f of files) {
        if (count.current >= 10) break
        await addNotaPage(notaId, f)
        await reload()
      }
    } catch (e) {
      setFail(e?.message === 'NOTA_BAD_TYPE' ? t('u62.badType') : e?.message === 'NOTA_TOO_BIG' ? t('u62.tooBig') : errorText(e, t))
    }
    setBusy(false)
  }
  async function remove(p) {
    try { await removeNotaPage(p.id); await reload() } catch (e) { setFail(errorText(e, t)) }
  }
  const expired = qr && qr.expires <= now

  return (
    <div className="nota-capture">
      {pages.length > 0 && (
        <>
          <NotaPages pages={pages} size={92} onRemove={disabled ? null : remove} />
          <div className="small ok-text" style={{ marginTop: 6 }}>{t('u62.photoIn', { n: pages.length })}</div>
        </>
      )}
      {!disabled && (
        <div className={`nota-qr ${pages.length ? 'small-qr' : ''}`}>
          {qr && !expired ? (
            <>
              <img src={qr.img} width={pages.length ? 110 : 170} height={pages.length ? 110 : 170} alt={t('u62.qrAlt')} />
              <div style={{ fontWeight: 800, marginTop: 4 }}>{pages.length ? t('u62.scanMore') : t('u62.scan')}</div>
              <div className="small muted">{t('u62.qrValid', { time: hhmm(qr.expires) })}</div>
            </>
          ) : (
            <Button size="sm" onClick={makeQr}>{expired ? t('u62.qrNew') : t('u62.qrMake')}</Button>
          )}
          {qrErr && <div className="error small">{qrErr}</div>}
          {touch && <Button size="sm" onClick={() => camRef.current?.click()} disabled={busy} style={{ marginTop: 6 }}>{t('u62.camera')}</Button>}
          <input ref={camRef} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { pick([...(e.target.files || [])]); e.target.value = '' }} />
          <div className="small" style={{ marginTop: 6 }}>
            {t('u62.orFile')} <button type="button" className="linkbtn small" disabled={busy} onClick={() => fileRef.current?.click()}>{t('u62.pickFile')}</button>
          </div>
          <input ref={fileRef} type="file" accept="image/jpeg,image/png,image/webp,application/pdf" multiple hidden
            onChange={(e) => { pick([...(e.target.files || [])]); e.target.value = '' }} />
          {busy && <div className="small muted">{t('u62.uploading')}</div>}
          {fail && <div className="error small">{fail}</div>}
        </div>
      )}
    </div>
  )
}

// What Claude read, line by line against the PO
const readLineFor = (read, lineId) => (read?.lines || []).filter((x) => x.po_line_id === lineId)

export function ReceiveModal({ open, onClose, po, supplier, lines, onDone }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const ownerAdmin = useOwnerAdmin()
  const once = useOnce()
  const today = shopToday(timezone)
  const [qty, setQty] = useState({})
  const [f, setF] = useState({})
  const [err, setErr] = useState({})
  const [fail, setFail] = useState(null)
  const [busy, setBusy] = useState(false)
  const [cfg, setCfg] = useState(null)           // nota_settings
  const [notaId, setNotaId] = useState(null)
  const [pages, setPages] = useState([])
  const [startErr, setStartErr] = useState(null)
  const [existing, setExisting] = useState(null) // a nota already confirmed for another PO of this supplier
  const [recent, setRecent] = useState(null)
  const [showRecent, setShowRecent] = useState(false)
  const [read, setRead] = useState(null)
  const [reading, setReading] = useState(false)
  const [readMsg, setReadMsg] = useState(null)
  const [readLoaded, setReadLoaded] = useState(false)
  const [readAt, setReadAt] = useState(null)
  const autoRead = useRef(false)
  const session = useRef(0)       // a new opening of the window: answers for an earlier one are ignored
  const warnSeq = useRef(0)
  const [warnings, setWarnings] = useState([])
  const [ack, setAck] = useState(false)
  const [override, setOverride] = useState(null)  // { reason, fault }
  const [askOverride, setAskOverride] = useState(false)
  // 155 (item 63): "Nota menyusul": the parts are here, the nota isn't; a photo of the stamped PO or surat jalan instead
  const [later, setLater] = useState(false)
  // 155 (item 65): drums made from the bulk oil received now, and the old drums of that oil closed
  const [dinfo, setDinfo] = useState(null)
  const [drumSel, setDrumSel] = useState({})      // line id → { mode: 'new' | 'none' | 'add:<drum>', count, opened, close: { drum: { on, adjust, split } } }

  useEffect(() => {
    if (!open) return
    setQty(Object.fromEntries(lines.map((l) => [l.id, qtyText(openQty(l))])))
    setF({ delivered: today, invoice_no: '', invoice_date: '', due: '', amount: '' })
    setErr({}); setFail(null); setPages([]); setNotaId(null); setStartErr(null); setExisting(null); setRecent(null); setShowRecent(false)
    setRead(null); setReadMsg(null); autoRead.current = false; setWarnings([]); setAck(false); setOverride(null)
    setReading(false); setReadLoaded(false); setReadAt(null); setLater(false); setDinfo(null); setDrumSel({})
    session.current += 1
    let live = true
    supabase.from('nota_settings').select('required, read_on, later_days').maybeSingle().then(({ data }) => { if (live) setCfg(data || { required: false, read_on: false, later_days: 7 }) })
    supabase.rpc('po_drum_info', { p_po: po.id }).then(({ data }) => {
      if (!live || !data) return
      setDinfo(data)
      // a line that has a drum from an earlier delivery: the rest goes into it; else a new drum when the PO has a paying PT
      setDrumSel(Object.fromEntries((data.lines || []).map((x) => {
        const last = (x.drums || [])[x.drums.length - 1]
        return [x.line_id, { mode: last ? `add:${last.id}` : data.payer && !x.no_drum ? 'new' : 'none', count: '1', opened: '', close: {} }]
      })))
    })
    supabase.rpc('nota_start', { p_po: po.id }).then(({ data, error }) => {
      if (!live) return
      if (error) setStartErr(errorText(error, t)); else setNotaId(data)
    })
    supabase.rpc('nota_recent', { p_supplier: po.supplier_id }).then(({ data }) => { if (live) setRecent(data || []) })
    return () => { live = false }
  }, [open]) // eslint-disable-line react-hooks/exhaustive-deps

  // what Claude read earlier for this nota (the window was reopened)
  useEffect(() => {
    if (!notaId) return
    supabase.from('po_notas').select('read, read_status, read_at, nota_no, nota_date, amount').eq('id', notaId).maybeSingle().then(({ data }) => {
      setReadLoaded(true)
      if (!data) return
      if (data.read_status !== 'none') autoRead.current = true    // read (or tried) before: no second automatic read
      if (data.read) { setRead(data.read); setReadAt(data.read_at) }
      setF((x) => ({ ...x, invoice_no: x.invoice_no || data.nota_no || '', invoice_date: x.invoice_date || data.nota_date || '', amount: x.amount || (data.amount != null ? num(data.amount) : '') }))
    })
  }, [notaId])

  async function doRead() {
    if (!notaId) return
    const mine = session.current
    setReading(true); setReadMsg(null)
    const r = await readNota(notaId)
    if (mine !== session.current) return
    setReading(false)
    if (r.read && r.read.readable === false) setReadMsg(t('u62.read.UNREADABLE'))
    else if (r.read) {
      setRead(r.read); setReadAt(new Date().toISOString())
      setF((x) => ({
        ...x,
        invoice_no: x.invoice_no || r.read.nota_no || '',
        invoice_date: x.invoice_date || (/^\d{4}-\d{2}-\d{2}$/.test(r.read.date || '') && r.read.date <= today ? r.read.date : ''),
        amount: x.amount || (Number(r.read.total) > 0 ? num(Math.round(r.read.total)) : ''),
      }))
    } else {
      const key = `u62.read.${r.code}`
      setReadMsg(t(key) === key ? t('u62.read.FAILED') : t(key))
    }
  }
  // Claude reads the nota once the pages stop coming (a few seconds after the last one), when switched on (review)
  useEffect(() => {
    if (!(cfg?.read_on && readLoaded && notaId && pages.length > 0 && !existing && !later && !autoRead.current)) return undefined
    const id = setTimeout(() => { autoRead.current = true; doRead() }, 7000)
    return () => clearTimeout(id)
  }, [cfg, readLoaded, notaId, pages.length, existing, later]) // eslint-disable-line react-hooks/exhaustive-deps
  const readStale = !!read && !!readAt && pages.some((p) => p.created_at > readAt)

  const take = useMemo(() => lines.map((l) => {
    const q = String(qty[l.id] ?? '').trim() === '' ? 0 : parseDecimal(qty[l.id])
    return { l, q }
  }), [lines, qty])
  const amount = String(f.amount || '').trim() === '' ? null : readAmount(f.amount)

  // what doesn't match: worked out by the database for the lines taken now
  useEffect(() => {
    if (!open || !notaId || existing || later || !pages.length) { setWarnings([]); return undefined }
    const seq = ++warnSeq.current
    const id = setTimeout(async () => {
      const p_lines = take.filter((x) => x.q > 0).map((x) => ({ id: x.l.id, qty: x.q }))
      const { data } = await supabase.rpc('nota_warnings', { p_nota: notaId, p_lines, p_nota_no: f.invoice_no || null, p_amount: amount })
      if (seq === warnSeq.current) setWarnings(Array.isArray(data) ? data : [])
    }, 400)
    return () => clearTimeout(id)
  }, [open, notaId, existing, later, pages.length, take, f.invoice_no, amount, read]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { setAck(false) }, [JSON.stringify(warnings)]) // eslint-disable-line react-hooks/exhaustive-deps

  const terms = po.payment_terms_days ?? supplier?.payment_terms_days ?? 0
  const autoDue = addDays((later ? '' : f.invoice_date) || f.delivered || today, Number(terms) || 0)
  const required = !!cfg?.required
  const hasNota = !later && (!!existing || pages.length > 0)
  const blocked = later ? !pages.length : required && !hasNota && !override
  const needAck = warnings.length > 0 && !ack
  const laterDays = Number(cfg?.later_days) || 7
  // the oil lines taken now that can become a drum (stock PO, bulk oil in litres)
  const drumLines = (dinfo?.stock_po ? dinfo.lines || [] : []).map((x) => ({ x, q: take.find((y) => y.l.id === x.line_id)?.q || 0 })).filter((y) => y.q > 0)
  const setDrum = (id, patch) => setDrumSel((s) => ({ ...s, [id]: { ...s[id], ...patch } }))

  const save = () => once(async () => {
    const e = {}
    const rows = []
    for (const { l, q } of take) {
      if (q == null || q < 0 || q > openQty(l)) e[l.id] = t('inv.err.receiveMax', { n: num(openQty(l), 2) })
      else if (q > 0) rows.push({ id: l.id, qty: q, expect: Number(l.qty_delivered) || 0 })
    }
    if (!f.delivered) e.delivered = t('inv.err.date')
    else if (f.delivered > today) e.delivered = t('inv.err.future')
    if (f.invoice_date && f.invoice_date > today) e.invoice_date = t('inv.err.future')
    if (amount != null && !(amount >= 0)) e.amount = t('u62.errAmount')
    if (!rows.length && !Object.keys(e).length) e.none = t('inv.receive.none')
    // the drums to make from the oil taken now (65)
    const drums = []
    for (const { x } of drumLines) {
      const d = drumSel[x.line_id] || {}
      if (!d.mode || d.mode === 'none') continue
      if (d.mode.startsWith('add:')) { drums.push({ line: x.line_id, add_to: d.mode.slice(4) }); continue }
      const cnt = Number(d.count)
      if (!Number.isInteger(cnt) || cnt < 1 || cnt > 10) e[`dc${x.line_id}`] = t('u155.errCount')
      const opened = d.opened || f.delivered
      if (opened && opened > today) e[`do${x.line_id}`] = t('inv.err.future')
      drums.push({ line: x.line_id, count: cnt, opened_on: opened,
        close: Object.entries(d.close || {}).filter(([, c]) => c.on).map(([drum, c]) => ({ drum, adjust: c.adjust !== false, split: c.split !== false })) })
    }
    setErr(e)
    if (Object.keys(e).length || blocked || needAck) return
    setBusy(true); setFail(null)
    const { data, error } = await supabase.rpc('po_receive_lines', {
      p_po: po.id, p_lines: rows, p_delivered: f.delivered, p_invoice_no: later ? null : f.invoice_no.trim() || null, p_invoice_date: later ? null : f.invoice_date || null,
      p_due: f.due || autoDue, p_nota: later ? notaId : existing ? existing.id : hasNota ? notaId : null, p_amount: later || existing ? null : amount,
      p_override: !later && !hasNota && override ? override.reason : null, p_advisor_fault: !later && !hasNota && override ? override.fault : false,
      p_nota_later: later, p_drums: drums.length ? drums : null,
    })
    setBusy(false)
    if (error) return setFail(errorText(error, t))
    onDone(data?.lines || rows.length, null, { drums: Number(data?.drums) || 0, later: later ? laterDays : null })
  })

  const W = (w) => {
    const what = w.what ? `"${w.what}"` : ''
    if (w.code === 'total') return t('u62.w.total', { nota: rp(w.nota), po: rp(w.po), diff: rp(Math.abs(Number(w.nota) - Number(w.po))) })
    if (w.code === 'price') return t('u62.w.price', { what, nota: rp(w.nota), po: rp(w.po) })
    if (w.code === 'qty') return t('u62.w.qty', { what, nota: num(w.nota, 2), po: num(w.po, 2) })
    if (w.code === 'supplier') return t('u62.w.supplier', { nota: w.nota || '?', po: w.po })
    if (w.code === 'dup_no') return t('u62.w.dup', { no: w.nota, po: w.po })
    return w.code
  }

  return (
    <Modal open={open} wide title={t('u62.receiveTitle', { no: po.po_number, supplier: supplier?.name || '' })} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button>
        <Button variant="primary" loading={busy} disabled={blocked || needAck || !cfg} onClick={save}>{t('inv.receive.save')}</Button></>}>
      {fail && <Notice kind="err" style={{ marginBottom: 10 }}>{fail}</Notice>}
      {err.none && <Notice kind="err" style={{ marginBottom: 10 }}>{err.none}</Notice>}
      <div className="rcv-layout">
        <div className="rcv-photo">
          <label className="rcv-later">
            <input type="checkbox" checked={later} onChange={(e) => { setLater(e.target.checked); if (e.target.checked) { setExisting(null); setOverride(null); setShowRecent(false) } }} />
            <span><b>{t('u155.later')}</b> <span className="small muted">· {t('u155.laterSub')}</span></span>
          </label>
          {later && <div className="small" style={{ margin: '4px 0 8px' }}>{t('u155.laterHint', { n: laterDays })}</div>}
          <div className="sectionlabel" style={{ marginTop: 0 }}>{later ? t('u155.proofLabel') : required ? t('u62.photoRequired') : t('u62.photoOptional')}</div>
          {existing ? (
            <div>
              <NotaPages pages={existing.first_page ? [{ path: existing.first_page, mime: /\.pdf$/.test(existing.first_page) ? 'application/pdf' : 'image/jpeg' }] : []} size={92} />
              <div className="small ok-text" style={{ marginTop: 6 }}>{t('u62.usingExisting', { no: existing.nota_no || '—', pos: (existing.pos || []).join(', ') })}</div>
              <button type="button" className="linkbtn small" onClick={() => {
                setF((x) => ({ ...x, invoice_no: x.invoice_no === (existing.nota_no || '') ? '' : x.invoice_no, invoice_date: x.invoice_date === existing.nota_date ? '' : x.invoice_date }))
                setExisting(null)
              }}>{t('u62.newPhotoInstead')}</button>
            </div>
          ) : startErr ? <Notice kind="err">{startErr}</Notice> : !notaId ? <div className="muted small">{t('common.loading')}</div> : (
            <NotaCapture notaId={notaId} pages={pages} onPages={setPages} />
          )}
          {!existing && !later && !pages.length && recent?.length > 0 && (
            <div style={{ marginTop: 10 }}>
              <button type="button" className="linkbtn small" onClick={() => setShowRecent((v) => !v)}>{t('u62.sameNota')}</button>
              {showRecent && (
                <div className="nota-recent">
                  {recent.map((n) => (
                    <button key={n.id} type="button" className="nota-recent-row" onClick={() => { setExisting(n); setF((x) => ({ ...x, invoice_no: n.nota_no || '', invoice_date: n.nota_date && n.nota_date <= today ? n.nota_date : x.invoice_date })) }}>
                      <b>{n.nota_no || '—'}</b> <span className="small muted">{n.nota_date ? fmtDate(n.nota_date, lang) : ''} · PO {(n.pos || []).join(', ')}</span>
                    </button>
                  ))}
                </div>
              )}
            </div>
          )}
        </div>

        <div className="rcv-main">
          {blocked && later && <Notice kind="warn" style={{ marginBottom: 10 }}>{t('u155.proofLocked')}</Notice>}
          {blocked && !later && (
            <Notice kind="warn" style={{ marginBottom: 10 }}>
              {t('u62.rcvLocked')}{' '}
              {ownerAdmin && <button type="button" className="linkbtn small" onClick={() => setAskOverride(true)}>{t('u62.overrideLink')}</button>}
            </Notice>
          )}
          {!later && !hasNota && override && (
            <Notice kind="info" style={{ marginBottom: 10 }}>
              {t('u62.overrideSet', { reason: override.reason })}{override.fault ? ` · ${t('u62.advisorFault')}` : ''}{' '}
              <button type="button" className="linkbtn small" onClick={() => setOverride(null)}>{t('common.cancel')}</button>
            </Notice>
          )}
          {!existing && !later && pages.length > 0 && cfg?.read_on && (
            <div className="row wrap" style={{ gap: 8, marginBottom: 6 }}>
              <span className="sectionlabel" style={{ margin: 0 }}>{t('u62.readBy')}</span>
              {reading ? <span className="small muted">{t('u62.reading')}</span>
                : read ? <span className="badge" style={{ background: '#e8f1fb', color: '#1e3a8a' }}>{t('u62.checkFirst')}</span> : null}
              <div className="spacer" />
              {!reading && <button type="button" className="linkbtn small" onClick={doRead}>{read ? t('u62.readAgain') : t('u62.readNow')}</button>}
            </div>
          )}
          {readMsg && <Notice kind="warn" style={{ marginBottom: 8 }}>{readMsg}</Notice>}
          {readStale && !reading && <Notice kind="warn" style={{ marginBottom: 8 }}>{t('u62.readStale')}</Notice>}
          {read?.notes && <div className="small muted" style={{ marginBottom: 6 }}>{t('u62.readNote', { note: read.notes })}</div>}

          <div className="row" style={{ gap: 10, marginBottom: 8 }}>
            <span className="small muted">{t('inv.receive.partialHint')}</span>
            <div className="spacer" />
            <button type="button" className="linkbtn small" onClick={() => setQty(Object.fromEntries(lines.map((l) => [l.id, qtyText(openQty(l))])))}>{t('inv.receive.allArrived')}</button>
            <button type="button" className="linkbtn small" onClick={() => setQty(Object.fromEntries(lines.map((l) => [l.id, ''])))}>{t('inv.receive.clear')}</button>
          </div>
          <div className="table compact">
            <table>
              <thead><tr><th>{t('inv.col.part')}</th><th className="num">{t('inv.col.ordered')}</th><th className="num">{t('inv.col.received')}</th><th className="num">{t('inv.receive.now')}</th>{read && <th>{t('u62.onNota')}</th>}</tr></thead>
              <tbody>
                {lines.map((l) => {
                  const rl = readLineFor(read, l.id)
                  const off = warnings.some((w) => (w.code === 'price' || w.code === 'qty') && w.what === l.name)
                  return (
                    <tr key={l.id}>
                      <td><b>{l.name}</b>{l.part_number && <span className="muted small"> · {l.part_number}</span>}</td>
                      <td className="num">{num(Number(l.qty_ordered) - Number(l.qty_cancelled), 2)}</td>
                      <td className="num">{num(l.qty_delivered, 2)}</td>
                      <td className="num">
                        <span className="rcv-qty">
                          <input className={`input cell num narrow boxed ${err[l.id] ? 'invalid' : ''}`} value={qty[l.id] ?? ''} inputMode="decimal" placeholder="0"
                            onFocus={(e) => e.target.select()} onChange={(e) => setQty((x) => ({ ...x, [l.id]: e.target.value }))} aria-label={t('inv.receive.qtyFor', { name: l.name })} />
                          <span className="muted small nowrap">{t('inv.receive.ofN', { n: num(openQty(l), 2) })}</span>
                        </span>
                        {err[l.id] && <div className="error small">{err[l.id]}</div>}
                      </td>
                      {read && <td className={`small ${off ? 'warn-text' : ''}`}>{rl.length ? rl.map((x) => `${x.qty != null ? num(x.qty, 2) : '?'} × ${x.price != null ? rp(x.price) : '?'}`).join(', ') + (off ? ' ⚠' : ' ✓') : <span className="muted">{t('u62.notOnNota')}</span>}</td>}
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
          {read && (read.lines || []).some((x) => !x.po_line_id) && (
            <div className="small muted" style={{ marginTop: 4 }}>{t('u62.extraLines', { list: read.lines.filter((x) => !x.po_line_id).map((x) => x.name).join(', ') })}</div>
          )}
          {drumLines.length > 0 && (
            <DrumBox info={dinfo} rows={drumLines} sel={drumSel} setDrum={setDrum} err={err} delivered={f.delivered || today} today={today} />
          )}
          <div className="formgrid" style={{ marginTop: 12 }}>
            <Input type="date" label={t('inv.receive.date')} value={f.delivered || ''} max={today} onChange={(e) => setF({ ...f, delivered: e.target.value })} error={err.delivered} />
            {!later && <Input label={t('u62.notaNo')} value={f.invoice_no || ''} maxLength={100} onChange={(e) => setF({ ...f, invoice_no: e.target.value })} placeholder={t('inv.receive.invoiceNoEx')} />}
            {!later && <Input type="date" label={t('u62.notaDate')} value={f.invoice_date || ''} max={today} onChange={(e) => setF({ ...f, invoice_date: e.target.value })} error={err.invoice_date} />}
            {!existing && !later && <Input label={t('u62.notaTotal')} value={f.amount || ''} prefix="Rp" inputMode="numeric" onChange={(e) => setF({ ...f, amount: e.target.value })} error={err.amount} hint={t('u62.notaTotalHint')} />}
            <Input type="date" label={t('inv.receive.due')} value={f.due || ''} onChange={(e) => setF({ ...f, due: e.target.value })}
              hint={f.due ? null : t('inv.receive.dueAuto', { date: fmtDate(autoDue, lang), n: terms })} />
          </div>
          {warnings.length > 0 && (
            <Notice kind="warn" style={{ marginTop: 10 }}>
              {warnings.map((w, i) => <div key={i}>⚠ {W(w)}</div>)}
              <label className="row small" style={{ gap: 6, marginTop: 6 }}><input type="checkbox" checked={ack} onChange={(e) => setAck(e.target.checked)} />{t('u62.ack')}</label>
            </Notice>
          )}
          <div className="hint">{t('inv.receive.hint')}</div>
        </div>
      </div>
      {askOverride && <OverrideModal po={po} supplier={supplier} n={take.filter((x) => x.q > 0).length}
        onClose={() => setAskOverride(false)} onOk={(o) => { setOverride(o); setAskOverride(false) }} />}
    </Modal>
  )
}

// 155 (item 65): the bulk oil received now becomes a drum (or goes into the drum made from an earlier delivery of the
// same line); the drums of that oil that ran out are closed on the day the new one is in use, with their difference.
function DrumBox({ info, rows, sel, setDrum, err, delivered, today }) {
  const { t, lang } = useT()
  const owner = info?.payer ? payerBookLabel(info.payer, info.book) : null
  // an old drum ticked on one line isn't offered on another (closing it twice would fail the receive)
  const tickedOn = (drumId) => rows.find(({ x }) => sel[x.line_id]?.mode === 'new' && sel[x.line_id]?.close?.[drumId]?.on)?.x.line_id
  return (
    <div className="rcv-drums">
      <div className="sectionlabel" style={{ marginTop: 0 }}>{t('u155.drumBox')}</div>
      {!owner && <Notice kind="warn" style={{ marginBottom: 8 }}>{t('u155.drumNeedsPayer')}</Notice>}
      {rows.map(({ x, q }) => {
        const d = sel[x.line_id] || { mode: 'none', count: '1', opened: '', close: {} }
        const unit = x.unit || 'L'
        const cnt = Number(d.count)
        const per = Number.isInteger(cnt) && cnt >= 1 && cnt <= 10 ? Math.round((q / cnt) * 100) / 100 : null
        const opened = d.opened || delivered
        const setClose = (id, patch) => setDrum(x.line_id, { close: { ...d.close, [id]: { ...(d.close?.[id] || { adjust: true, split: true }), ...patch } } })
        return (
          <div key={x.line_id} className="rcv-drum">
            <div className="row wrap" style={{ gap: 8 }}>
              <span>{t('u155.drumFor', { name: x.oil, qty: num(q, 2), unit })}</span>
              <div className="spacer" />
              <select className="select" style={{ width: 'auto' }} value={d.mode} onChange={(e) => setDrum(x.line_id, { mode: e.target.value })} aria-label={t('u155.drumBox')}>
                {owner && <option value="new">{t('u155.drumNew')}</option>}
                {(x.drums || []).map((y) => <option key={y.id} value={`add:${y.id}`}>{t('u155.drumAddTo', { date: fmtDate(y.opened_on, lang), litres: num(y.litres, 2), unit })}</option>)}
                <option value="none">{t('u155.drumNone')}</option>
              </select>
            </div>
            {d.mode.startsWith('add:') && <div className="small ok-text">{t('u155.drumAddSummary', { qty: num(q, 2), unit })}</div>}
            {d.mode === 'new' && (
              <>
                <div className="row wrap" style={{ gap: 10, marginTop: 6, alignItems: 'flex-end' }}>
                  <Input label={t('u155.drumCount')} value={d.count} inputMode="numeric" fieldClass="rcv-drumcount" onChange={(e) => setDrum(x.line_id, { count: e.target.value })} error={err[`dc${x.line_id}`]} />
                  <Input type="date" label={t('u155.drumOpened')} value={opened} max={today} onChange={(e) => setDrum(x.line_id, { opened: e.target.value })} error={err[`do${x.line_id}`]} />
                </div>
                <div className="small ok-text">{per == null ? null : t(x.cost_per_l == null ? 'u155.drumSummaryNoPrice' : 'u155.drumSummary', { count: cnt, litres: num(per, 2), unit, price: rp(x.cost_per_l), owner })}</div>
                {(x.open_drums || []).length > 0 && (
                  <div style={{ marginTop: 6 }}>
                    <div className="small muted">{t('u155.openDrums')}</div>
                    {x.open_drums.filter((o) => !tickedOn(o.id) || tickedOn(o.id) === x.line_id).map((o) => {
                      const c = d.close?.[o.id] || {}
                      const now = opened === today   // the numbers are as of today; closing earlier moves later oil off it
                      const used = Number(o.diff?.used) || 0
                      const size = Number(o.diff?.litres) || 0
                      const bought = Number(o.diff?.nominal) || size
                      return (
                        <div key={o.id} className="rcv-olddrum">
                          <label className="inlinecheck" style={{ display: 'flex' }}>
                            <input type="checkbox" checked={!!c.on} onChange={(e) => setClose(o.id, { on: e.target.checked })} />
                            <span>{t('u155.openDrumLine', { owner: payerBookLabel(o.payer, o.book), date: fmtDate(o.opened_on, lang), used: num(used, 2), size: num(bought, 2), unit })}
                              {' · '}<b>{t('u155.closeOld', { date: fmtDate(opened > o.opened_on ? opened : o.opened_on, lang) })}</b></span>
                          </label>
                          {c.on && (used > bought || !now) && (
                            <label className="inlinecheck small" style={{ display: 'flex', marginLeft: 24 }}>
                              <input type="checkbox" checked={c.adjust !== false} onChange={(e) => setClose(o.id, { adjust: e.target.checked })} />
                              <span>{now ? t('u155.adjust', { used: num(used, 2), size: num(bought, 2), unit }) : t('u155.adjustAny')}</span>
                            </label>
                          )}
                          {c.on && (used < size || !now) && (
                            <label className="inlinecheck small" style={{ display: 'flex', marginLeft: 24 }}>
                              <input type="checkbox" checked={c.split !== false} onChange={(e) => setClose(o.id, { split: e.target.checked })} />
                              <span>{now ? t('u155.split', { n: num(size - used, 2), unit }) : t('u155.splitAny')}</span>
                            </label>
                          )}
                        </div>
                      )
                    })}
                  </div>
                )}
              </>
            )}
          </div>
        )
      })}
      <div className="hint">{t('u155.drumHint')}</div>
    </div>
  )
}

// Pemilik/Admin: receive without a nota photo, with the reason (kept on the PO)
function OverrideModal({ po, supplier, n, onClose, onOk }) {
  const { t } = useT()
  const [reason, setReason] = useState('')
  const [fault, setFault] = useState(false)
  const [err, setErr] = useState(null)
  const ok = () => {
    if (reason.trim().length < 5) return setErr(t('u62.reasonNeeded'))
    onOk({ reason: reason.trim(), fault })
  }
  return (
    <Modal open title={t('u62.overrideTitle')} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" onClick={ok}>{t('u62.overrideOk')}</Button></>}>
      <div className="small" style={{ marginBottom: 10 }}>{t('u62.overrideText', { no: po.po_number, supplier: supplier?.name || '', n })}</div>
      <Textarea label={t('u62.reason')} rows={2} maxLength={300} value={reason} onChange={(e) => { setReason(e.target.value); setErr(null) }} error={err} autoFocus />
      <label className="row small" style={{ gap: 6 }}><input type="checkbox" checked={fault} onChange={(e) => setFault(e.target.checked)} />{t('u62.advisorFaultLong')}</label>
    </Modal>
  )
}

// PO page, "Berkas": a nota photo added later to parts received without one
export function NotaAttachModal({ open, po, receive, onClose, onDone }) {
  const { t, lang } = useT()
  const { timezone } = useShop()
  const today = shopToday(timezone)
  const [notaId, setNotaId] = useState(null)
  const [pages, setPages] = useState([])
  const [recent, setRecent] = useState([])
  const [existing, setExisting] = useState(null)   // the same nota, already photographed for another PO (review)
  const [f, setF] = useState({ no: '', date: '', amount: '' })
  const [err, setErr] = useState({})
  const [dup, setDup] = useState(null)
  const [fail, setFail] = useState(null)
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    if (!open) return
    setPages([]); setFail(null); setErr({}); setExisting(null); setDup(null); setF({ no: '', date: receive?.delivered_on || '', amount: '' })
    supabase.rpc('nota_start', { p_po: po.id }).then(({ data, error }) => { if (error) setFail(errorText(error, t)); else setNotaId(data) })
    supabase.rpc('nota_recent', { p_supplier: po.supplier_id }).then(({ data }) => setRecent(data || []))
  }, [open]) // eslint-disable-line react-hooks/exhaustive-deps
  // the same nota number already on another PO of this supplier
  useEffect(() => {
    if (!notaId || existing || !f.no.trim()) { setDup(null); return undefined }
    const id = setTimeout(async () => {
      const { data } = await supabase.rpc('nota_warnings', { p_nota: notaId, p_lines: [], p_nota_no: f.no.trim(), p_amount: null })
      setDup((data || []).find((w) => w.code === 'dup_no') || null)
    }, 400)
    return () => clearTimeout(id)
  }, [notaId, existing, f.no])
  async function save() {
    const e = {}
    const amount = f.amount.trim() === '' ? null : readAmount(f.amount)
    if (amount != null && !(amount >= 0)) e.amount = t('u62.errAmount')
    if (f.date && f.date > today) e.date = t('inv.err.future')
    setErr(e)
    if (Object.keys(e).length) return
    setBusy(true); setFail(null)
    const { error } = await supabase.rpc('nota_attach_receive', existing
      ? { p_receive: receive.receive_id, p_nota: existing.id }
      : { p_receive: receive.receive_id, p_nota: notaId, p_nota_no: f.no.trim() || null, p_nota_date: f.date || null, p_amount: amount })
    setBusy(false)
    if (error) return setFail(errorText(error, t))
    onDone()
  }
  return (
    <Modal open={open} wide title={t('u62.attachTitle', { no: po.po_number })} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" loading={busy} disabled={!pages.length && !existing} onClick={save}>{t('common.save')}</Button></>}>
      {fail && <Notice kind="err" style={{ marginBottom: 10 }}>{fail}</Notice>}
      <div className="small" style={{ marginBottom: 10 }}>{receive?.nota_later
        ? t('u155.attachText', { date: receive?.delivered_on ? fmtDate(receive.delivered_on, lang) : '—' })
        : t('u62.attachText', { date: receive?.delivered_on ? fmtDate(receive.delivered_on, lang) : '—', reason: receive?.reason || '—' })}</div>
      <div className="rcv-layout">
        <div className="rcv-photo">
          {existing ? (
            <div>
              <div className="small ok-text">{t('u62.usingExisting', { no: existing.nota_no || '—', pos: (existing.pos || []).join(', ') })}</div>
              <button type="button" className="linkbtn small" onClick={() => setExisting(null)}>{t('u62.newPhotoInstead')}</button>
            </div>
          ) : notaId && <NotaCapture notaId={notaId} pages={pages} onPages={setPages} />}
          {!existing && !pages.length && recent.length > 0 && (
            <div className="nota-recent" style={{ marginTop: 10 }}>
              <div className="small muted">{t('u62.sameNota')}</div>
              {recent.map((n) => (
                <button key={n.id} type="button" className="nota-recent-row" onClick={() => setExisting(n)}>
                  <b>{n.nota_no || '—'}</b> <span className="small muted">{n.nota_date ? fmtDate(n.nota_date, lang) : ''} · PO {(n.pos || []).join(', ')}</span>
                </button>
              ))}
            </div>
          )}
        </div>
        {!existing && (
          <div className="rcv-main">
            <div className="formgrid">
              <Input label={t('u62.notaNo')} value={f.no} maxLength={100} onChange={(e) => setF({ ...f, no: e.target.value })} />
              <Input type="date" label={t('u62.notaDate')} value={f.date} max={today} onChange={(e) => setF({ ...f, date: e.target.value })} error={err.date} />
              <Input label={t('u62.notaTotal')} value={f.amount} prefix="Rp" inputMode="numeric" onChange={(e) => setF({ ...f, amount: e.target.value })} error={err.amount} />
            </div>
            {dup && <Notice kind="warn" style={{ marginTop: 8 }}>⚠ {t('u62.w.dup', { no: dup.nota, po: dup.po })}</Notice>}
          </div>
        )}
      </div>
    </Modal>
  )
}

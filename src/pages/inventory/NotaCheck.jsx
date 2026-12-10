import React, { useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { Badge, Button, Modal, Notice, Select, Textarea, useToast } from '../../components/ui'
import { NotaThumb } from '../../components/NotaPages'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { fmtDate, rp } from '../../lib/format'
import { payerBookLabel } from '../../lib/books'

// Item 62 (update 154b): Tagihan PT → Cocokkan nota. At the end of the month the supplier brings its copies: each nota
// of the month (its photo, number, date, amount, POs) is ticked Cocok or Beda (with a note); totals per supplier at the
// bottom; what is still open (parts received without a photo, notas not ticked).
export default function NotaCheck({ month, canCheck }) {
  const { t, lang } = useT()
  const toast = useToast()
  const [d, setD] = useState(null)
  const [err, setErr] = useState(null)
  const [sup, setSup] = useState('')
  const [v, setV] = useState(0)
  const [beda, setBeda] = useState(null)
  useEffect(() => {
    let live = true
    setErr(null)
    supabase.rpc('pt_notas', { p_month: `${month}-01` }).then(({ data, error }) => { if (live) { setD(data); setErr(error) } })
    return () => { live = false }
  }, [month, v])
  const suppliers = useMemo(() => [...new Set([...(d?.notas || []).map((n) => n.supplier), ...(d?.missing || []).map((m) => m.supplier)])].sort(), [d])
  const notas = (d?.notas || []).filter((n) => !sup || n.supplier === sup)
  const missing = (d?.missing || []).filter((m) => !sup || m.supplier === sup)
  const groups = useMemo(() => {
    const m = new Map()
    for (const n of notas) { if (!m.has(n.supplier)) m.set(n.supplier, []); m.get(n.supplier).push(n) }
    return [...m.entries()]
  }, [notas])
  async function mark(n, status, note = null) {
    const { error } = await supabase.rpc('nota_set_check', { p_nota: n.id, p_status: status, p_note: note })
    if (error) { toast(errorText(error, t), 'err'); return false }
    setV((x) => x + 1)
    return true
  }
  if (err) return <Notice kind="err">{errorText(err, t)}</Notice>
  if (!d) return <div className="muted">{t('common.loading')}</div>
  const open = notas.filter((n) => !n.check_status).length
  return (
    <div className="nota-check">
      <div className="row wrap no-print" style={{ gap: 8, marginBottom: 10 }}>
        <Select value={sup} onChange={(e) => setSup(e.target.value)} aria-label={t('u154.col.supplier')}
          options={[{ value: '', label: t('u62.chk.allSuppliers') }, ...suppliers.map((s) => ({ value: s, label: s }))]} />
        <span className="small muted">{t('u62.chk.hint')}</span>
      </div>
      {notas.length === 0 && missing.length === 0 && <div className="card"><div className="muted">{t('u62.chk.none')}</div></div>}
      {groups.map(([name, list]) => {
        const total = list.reduce((a, n) => a + (Number(n.amount) || 0), 0)
        const poTotal = list.reduce((a, n) => a + (Number(n.po_amount) || 0), 0)
        return (
          <section key={name} className="card sup-card" style={{ marginBottom: 16 }}>
            <h2 style={{ margin: '0 0 8px' }}>{name}</h2>
            <div className="table compact flush print-table">
              <table>
                <thead><tr><th className="no-print" /><th>{t('u62.notaNo')}</th><th>{t('u62.notaDate')}</th><th>PO</th><th className="wide-only">{t('u62.chk.book')}</th>
                  <th className="num">{t('u62.chk.amount')}</th><th className="num">{t('u62.chk.poAmount')}</th><th>{t('u62.chk.match')}</th></tr></thead>
                <tbody>
                  {list.map((n) => (
                    <tr key={n.id}>
                      <td className="no-print">{n.first_page && <NotaThumb page={{ path: n.first_page, mime: /\.pdf$/.test(n.first_page) ? 'application/pdf' : 'image/jpeg' }} size={34} />}</td>
                      <td><b>{n.nota_no || '—'}</b>{n.pages > 1 && <span className="small muted"> · {t('u62.chk.pages', { n: n.pages })}</span>}</td>
                      <td className="nowrap">{n.nota_date ? fmtDate(n.nota_date, lang) : '—'}</td>
                      <td className="small">{(n.pos || []).map((p, i) => <span key={p.id}>{i > 0 && ', '}<Link to={`/inventory/purchase-orders/${p.id}`}>{p.po_number}</Link></span>)}</td>
                      <td className="wide-only small">{[...new Set((n.pos || []).map((p) => payerBookLabel(p.payer, p.book)).filter(Boolean))].join(', ') || '—'}</td>
                      <td className="num nowrap">{n.amount != null ? rp(n.amount) : '—'}</td>
                      <td className={`num nowrap ${n.amount != null && Math.abs(Number(n.amount) - Number(n.po_amount || 0)) >= 1 ? 'warn-text' : ''}`}>{rp(n.po_amount || 0)}</td>
                      <td>
                        {n.check_status ? (
                          <>
                            <Badge color={n.check_status === 'cocok' ? 'green' : 'red'}>{t(`u62.check.${n.check_status}`)}</Badge>
                            {n.check_note && <div className="small muted">{n.check_note}</div>}
                            {canCheck && <div className="no-print"><button type="button" className="linkbtn small" onClick={() => mark(n, null)}>{t('u62.chk.undo')}</button></div>}
                          </>
                        ) : canCheck ? (
                          <span className="row no-print" style={{ gap: 6 }}>
                            <Button size="sm" onClick={() => mark(n, 'cocok')}>{t('u62.check.cocok')}</Button>
                            <Button size="sm" onClick={() => setBeda(n)}>{t('u62.check.beda')}</Button>
                          </span>
                        ) : <span className="muted small">—</span>}
                      </td>
                    </tr>
                  ))}
                  <tr className="pt-total"><td className="no-print" /><td colSpan={3}>{t('u62.chk.total', { n: list.length })}</td><td className="wide-only" />
                    <td className="num nowrap">{rp(total)}</td><td className="num nowrap">{rp(poTotal)}</td><td /></tr>
                </tbody>
              </table>
            </div>
          </section>
        )
      })}
      {(missing.length > 0 || open > 0) && (
        <section className="card" style={{ marginBottom: 16 }}>
          <div className="sectionlabel" style={{ marginTop: 0 }}>{t('u62.chk.open')}</div>
          {missing.map((m) => (
            <div key={m.receive_id} className="small">• <Link to={`/inventory/purchase-orders/${m.po_id}`}>PO {m.po_number}</Link> · {m.supplier} · {m.nota_later ? t('u155.chkWaiting', { date: fmtDate(m.delivered_on, lang) }) : t('u62.chk.noPhoto', { date: fmtDate(m.delivered_on, lang), reason: m.reason || '—' })}</div>
          ))}
          {open > 0 && <div className="small">• {t('u62.chk.notTicked', { n: open })}</div>}
        </section>
      )}
      {beda && <BedaModal nota={beda} onClose={() => setBeda(null)} onSave={async (note) => { if (await mark(beda, 'beda', note)) setBeda(null) }} />}
    </div>
  )
}

function BedaModal({ nota, onClose, onSave }) {
  const { t } = useT()
  const [note, setNote] = useState('')
  const [err, setErr] = useState(null)
  return (
    <Modal open title={t('u62.chk.bedaTitle', { no: nota.nota_no || '—' })} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" onClick={() => (note.trim() ? onSave(note.trim()) : setErr(t('u62.chk.bedaNeeds')))}>{t('common.save')}</Button></>}>
      <Textarea label={t('u62.chk.bedaNote')} rows={2} maxLength={300} value={note} onChange={(e) => { setNote(e.target.value); setErr(null) }} error={err} autoFocus placeholder={t('u62.chk.bedaPh')} />
    </Modal>
  )
}

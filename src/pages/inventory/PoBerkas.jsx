import React, { useEffect, useState } from 'react'
import { Badge, Button } from '../../components/ui'
import NotaPages from '../../components/NotaPages'
import { useT } from '../../lib/i18n'
import { supabase } from '../../lib/supabase'
import { fmtDate, rp } from '../../lib/format'
import { NotaAttachModal } from './ReceiveNota'

// Item 62: the PO page's "Berkas" box — the supplier's notas for this PO, and parts received without one
// ("Nota belum ada", with the reason) that can get their photo later.
export default function PoBerkas({ po, canAdd, version, onChanged }) {
  const { t, lang } = useT()
  const [b, setB] = useState(null)
  const [adding, setAdding] = useState(null)
  const [mine, setMine] = useState(0)
  useEffect(() => {
    let live = true
    supabase.rpc('po_berkas', { p_po: po.id }).then(({ data }) => { if (live) setB(data || null) })
    return () => { live = false }
  }, [po.id, version, mine])
  if (!b || (!b.notas.length && !b.missing.length && !(b.proofs || []).length)) return null
  const days = Number(b.later_days) || 7
  return (
    <section className="card po-berkas" style={{ marginTop: 16 }}>
      <h2 style={{ margin: '0 0 8px' }}>{t('u62.berkas')}</h2>
      {b.missing.map((m) => m.nota_later ? (
        // 155 (item 63): received with a proof photo, the nota still to come
        <div key={m.receive_id} className={`notice ${m.late ? 'err' : 'warn'}`} style={{ marginBottom: 8 }}>
          <div className="row wrap" style={{ gap: 8 }}>
            <b>{t('u155.waiting')}</b>
            <span className="small">{t('u155.waitingRow', { date: fmtDate(m.delivered_on, lang), by: m.by || '—', days: m.days })}</span>
            {m.late ? <Badge color="red">{t('u155.late', { n: days })}</Badge> : <span className="small muted">{t('u155.dueIn', { n: Math.max(days - Number(m.days || 0), 0) })}</span>}
            <div className="spacer" />
            {canAdd && <Button size="sm" onClick={() => setAdding(m)}>{t('u155.addNota')}</Button>}
          </div>
          {(m.proof || []).length > 0 && <div style={{ marginTop: 6 }}><NotaPages pages={m.proof} size={56} /></div>}
        </div>
      ) : (
        <div key={m.receive_id} className="notice warn row wrap" style={{ gap: 8, marginBottom: 8 }}>
          <b>{t('u62.noNotaYet')}</b>
          <span className="small">{t('u62.missingRow', { date: fmtDate(m.delivered_on, lang), n: m.lines, by: m.by || '—', reason: m.reason || '—' })}</span>
          {m.advisor_fault && <Badge color="red">{t('u62.advisorFault')}</Badge>}
          <div className="spacer" />
          {canAdd && <Button size="sm" onClick={() => setAdding(m)}>{t('u62.addPhoto')}</Button>}
        </div>
      ))}
      {b.notas.map((n) => (
        <div key={n.id} className="row wrap nota-row" style={{ gap: 12, alignItems: 'flex-start', marginBottom: 10 }}>
          <NotaPages pages={n.pages || []} size={64} />
          <div className="small" style={{ minWidth: 0 }}>
            <div><b>{t('u62.notaNoShort', { no: n.nota_no || '—' })}</b>{n.nota_date && ` · ${fmtDate(n.nota_date, lang)}`}{n.amount != null && ` · ${rp(n.amount)}`}</div>
            <div className="muted">{t('u62.confirmedBy', { by: n.by || '—', date: fmtDate(n.finalized_at, lang) })}</div>
            {n.other_pos?.length > 0 && <div className="muted">{t('u62.alsoFor', { pos: n.other_pos.join(', ') })}</div>}
            {n.check_status && <Badge color={n.check_status === 'cocok' ? 'green' : 'red'}>{t(`u62.check.${n.check_status}`)}</Badge>}
            {(n.warnings || []).length > 0 && <div className="warn-text">{t('u62.warnedN', { n: n.warnings.length })}</div>}
          </div>
        </div>
      ))}
      {/* the proof photo of a receive whose nota came later stays with the PO */}
      {(b.proofs || []).map((p) => (
        <div key={p.receive_id} className="berkas-proof">
          <NotaPages pages={p.pages || []} size={48} />
          <div className="small" style={{ minWidth: 0 }}>
            <div><b>{t('u155.proofHead')}</b></div>
            <div className="muted">{t('u155.proofRow', { date: fmtDate(p.delivered_on, lang), at: p.attached_at ? fmtDate(p.attached_at, lang) : '—' })}</div>
            {p.late && <Badge color="red">{t('u155.proofLate')}</Badge>}
          </div>
        </div>
      ))}
      {adding && <NotaAttachModal open po={po} receive={adding} onClose={() => setAdding(null)}
        onDone={() => { setAdding(null); setMine((x) => x + 1); onChanged?.() }} />}
    </section>
  )
}

import React, { useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { Badge, Button, Input, Modal, Notice, PageHead, Select, Toggle, useConfirm, useToast } from '../../components/ui'
import { useAuth } from '../../context/AuthContext'
import { useShop } from '../../context/ShopContext'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { fmtDate, fmtDateTime, newId, parseDecimal, qtyU } from '../../lib/format'
import { shopToday } from '../../lib/customers'
import { addDays, dayLabel } from '../../lib/calendar'
import { DAYS } from '../../lib/hours'

// Part & stok → Hitung bahan (166; Denny, 1–2 Jan 2027): the weekly count of shop supplies. Whoever keeps the stock types
// what is left; used = left last time + bought − left now, worked out by the database (supply_page). Purchases only have a
// receipt total (154), so what was in them is filled in here or in "Tambah belanja". Quantities only, no prices.
// The Owner or an Admin chooses the items.
const QUICK = [['Majun', 'kg'], ['Gemuk', 'pail'], ['Brake cleaner', 'kaleng'], ['WD-40', 'kaleng'], ['Sarung tangan', 'pasang'], ['Lem gasket', 'tube']]
const n2 = (v) => Math.round(Number(v) * 100) / 100
// a typed quantity: null when empty, NaN when it isn't one
const readQty = (s) => {
  if (!String(s ?? '').trim()) return null
  if (!/^[\d.,\s]+$/.test(String(s))) return NaN
  const v = parseDecimal(s)
  return v == null || v < 0 || v > 1000000 || Math.abs(v - n2(v)) > 1e-9 ? NaN : v
}
export const countDayName = (key, lang) => dayLabel(addDays('2027-01-04', Math.max(DAYS.indexOf(key), 0)), lang, { weekday: 'long' })

// What an item's history says: last period, the average before it, how long what is left lasts
export function usageOf(item) {
  const h = item.history || []
  const last = h[0]
  const done = h.filter((x) => x.used != null && Number(x.days) > 0)
  const known = done.filter((x) => Number(x.used) >= 0)
  const perWeek = (list) => { const d = list.reduce((a, x) => a + Number(x.days), 0); return d ? (list.reduce((a, x) => a + Number(x.used), 0) / d) * 7 : null }
  const before = known.filter((x) => x !== last).slice(0, 8)
  const avg = before.length ? perWeek(before) : null
  const all = perWeek(known.slice(0, 8))
  const missing = last?.used != null && Number(last.used) < 0
  const fast = before.length >= 2 && !missing && last?.used != null && Number(last.used) > 0 && (Number(last.used) / Number(last.days)) * 7 > avg * 1.5
  const now = last ? Number(last.left) + Number(item.since || 0) : null
  return { last, avg, now, missing, fast, weeks: all > 0 && now != null ? now / all : null }
}

export default function SuppliesCount() {
  const { t, lang } = useT()
  const toast = useToast()
  const [confirm, confirmEl] = useConfirm()
  const { roleName } = useAuth()
  const ownerAdmin = roleName === 'Owner' || roleName === 'Admin'
  const { timezone } = useShop()
  const [d, setD] = useState(null)
  const [error, setError] = useState(null)
  const [form, setForm] = useState(null)   // {} a new count, { count } a change
  const [fill, setFill] = useState(null)   // a purchase to fill in
  const [open, setOpen] = useState(null)   // the item whose history shows
  const [seen, setSeen] = useState(null)   // the count that shows
  const [sorted, setSorted] = useState(false)
  const [n, setN] = useState(0)
  const reload = () => setN((x) => x + 1)
  useEffect(() => {
    let live = true
    supabase.rpc('supply_page').then(({ data, error: err }) => { if (live) { if (data) setD(data); setError(err || null) } })
    return () => { live = false }
  }, [n])

  const items = d?.items || []
  const byId = useMemo(() => Object.fromEntries(items.map((x) => [x.id, x])), [d]) // eslint-disable-line react-hooks/exhaustive-deps
  const q = (v, id) => qtyU(v, byId[id]?.unit)
  const active = items.filter((x) => x.counted)
  const due = d?.due || {}
  const date = (v) => fmtDate(v, lang)
  const todayCount = (d?.counts || []).find((c) => c.day === due.today)
  const fillList = (d?.purchases || []).filter((x) => !x.sorted)
  const filled = (d?.purchases || []).filter((x) => x.sorted)

  async function remove(c) {
    const ok = await confirm({ title: t('c166.del.title'), text: t('c166.del.text', { date: date(c.day) }), yes: t('common.delete'), danger: true })
    if (ok !== true) return
    const { error: err } = await supabase.rpc('supply_count_delete', { p_id: c.id })
    if (err) toast(errorText(err, t), 'err'); else { toast(t('c166.del.done')); reload() }
  }

  if (error && !d) return <Notice kind="err">{errorText(error, t)}</Notice>
  if (!d) return <div className="muted">{t('common.loading')}</div>
  if (form) return <CountForm d={d} count={form.count} items={items} onClose={() => setForm(null)} onSaved={() => { setForm(null); toast(t('c166.saved')); reload() }} />

  const status = !active.length ? ['info', t(ownerAdmin ? 'c166.status.noItems' : 'c166.status.noItemsStaff')]
    : due.done ? ['ok', t('c166.status.done', { date: date(due.last) })]
    : due.late > 0 ? ['warn', t('c166.status.late', { date: date(due.due_on), n: active.length })]
    : !due.last ? ['info', t('c166.status.first')]
    : ['warn', t('c166.status.due', { n: active.length })]
  const shown = items.filter((x) => x.history.length)
  return (
    <>
      <PageHead title={t('c166.title')} sub={t('c166.sub', { day: countDayName(due.day, lang) })}
        actions={active.length > 0 && !(todayCount && !todayCount.can_edit) && (
          <Button variant={due.done ? undefined : 'primary'} icon="clipboard" onClick={() => setForm(todayCount ? { count: todayCount } : {})}>{t(due.done && !todayCount ? 'c166.again' : todayCount ? 'c166.list.edit' : 'c166.start')}</Button>
        )} />
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{errorText(error, t)}</Notice>}
      <Notice kind={status[0]} style={{ marginBottom: 12 }}>{status[1]}</Notice>

      {fillList.length > 0 && active.length > 0 && (
        <section className="card" style={{ marginBottom: 12, borderColor: 'var(--amber)' }}>
          <b>{t('c166.buy.title')}</b>
          <div className="small muted" style={{ margin: '2px 0 8px' }}>{t('c166.buy.sub')}</div>
          {fillList.map((p) => (
            <div key={p.line_id} className="trow">
              <div><span className="nowrap">{date(p.day)}</span> <b>{p.name}</b><span className="muted small"> · {p.shop} · <Link to={`/inventory/purchase-orders/${p.po_id}`}>{p.po_number}</Link></span></div>
              <Button size="sm" onClick={() => setFill(p)} aria-label={`${t('c166.buy.fill')} ${p.po_number}`}>{t('c166.buy.fill')}</Button>
            </div>
          ))}
        </section>
      )}

      {shown.length > 0 && (
        <section className="card" style={{ marginBottom: 12 }}>
          <b>{t('c166.use.title')}</b>
          <div className="cntuse">
            <div className="cntuse-row cntuse-head small muted"><span>{t('c166.use.item')}</span><span>{t('c166.use.left')}</span><span>{t('c166.use.used')}</span><span>{t('c166.use.avg')}</span><span>{t('c166.use.lasts')}</span></div>
            {shown.map((x) => {
              const u = usageOf(x)
              const isOpen = open === x.id
              return (
                <div key={x.id} className="cntuse-item">
                  <div className="cntuse-row">
                    <span className="cntuse-name"><button type="button" className="linkbtn" aria-expanded={isOpen} title={t(isOpen ? 'c166.use.hide' : 'c166.use.history')} onClick={() => setOpen(isOpen ? null : x.id)}>{x.name}</button>
                      {u.fast && <> <Badge color="amber">{t('c166.use.fast')}</Badge></>}{u.missing && <> <Badge color="red">{t('c166.use.missing')}</Badge></>}</span>
                    <span data-l={t('c166.use.left')}><b>{qtyU(u.last.left, x.unit)}</b>{Number(x.since) > 0 && <span className="muted small"> {t('c166.use.since', { qty: qtyU(x.since, x.unit) })}</span>}</span>
                    <span data-l={t('c166.use.used')}>{u.last.used == null ? <span className="muted">—</span> : <>{qtyU(u.last.used, x.unit)}<span className="muted small"> {t('c166.use.days', { n: u.last.days })}</span></>}</span>
                    <span data-l={t('c166.use.avg')}>{u.avg == null ? <span className="muted">—</span> : qtyU(n2(u.avg), x.unit)}</span>
                    <span data-l={t('c166.use.lasts')}>{u.now <= 0 ? <Badge color="red">{t('c166.use.out')}</Badge> : u.weeks == null ? <span className="muted">—</span> : u.weeks < 1 ? <b>{t('c166.use.under1')}</b> : t('c166.use.weeks', { n: Math.floor(u.weeks) })}</span>
                  </div>
                  {isOpen && (
                    <div className="table compact flush" style={{ margin: '4px 0 10px' }}>
                      <table>
                        <thead><tr><th>{t('c166.use.h.day')}</th><th className="num">{t('c166.use.h.bought')}</th><th className="num">{t('c166.use.h.used')}</th><th className="num">{t('c166.use.h.left')}</th></tr></thead>
                        <tbody>{x.history.map((h) => (
                          <tr key={h.count_id}><td className="nowrap">{date(h.day)}</td><td className="num">{h.used == null ? '—' : qtyU(h.bought, x.unit)}</td><td className="num">{h.used == null ? '—' : qtyU(h.used, x.unit)}</td><td className="num">{qtyU(h.left, x.unit)}</td></tr>
                        ))}</tbody>
                      </table>
                    </div>
                  )}
                </div>
              )
            })}
          </div>
          <div className="hint">{t('c166.use.hint')}</div>
        </section>
      )}

      {d.counts.length > 0 && (
        <section className="card" style={{ marginBottom: 12 }}>
          <b>{t('c166.list.title')}</b>
          {d.counts.map((c) => (
            <div key={c.id} className="cntlist">
              <div className="trow">
                <div><b className="nowrap">{date(c.day)}</b><span className="muted small"> {t('c166.list.by', { who: c.by || t('c166.list.someone') })} · {t(c.lines.length === 1 ? 'c166.list.n1' : 'c166.list.n', { n: c.lines.length })}</span>{c.changes.length > 0 && <> <Badge>{t('c166.list.changed')}</Badge></>}</div>
                <span className="row" style={{ gap: 10 }}>
                  <button type="button" className="linkbtn small" aria-expanded={seen === c.id} onClick={() => setSeen(seen === c.id ? null : c.id)}>{t(seen === c.id ? 'c166.use.hide' : 'c166.list.view')}</button>
                  {c.can_edit && <button type="button" className="linkbtn small" onClick={() => setForm({ count: c })}>{t('c166.list.edit')}</button>}
                  {ownerAdmin && <button type="button" className="linkbtn small" onClick={() => remove(c)}>{t('common.delete')}</button>}
                </span>
              </div>
              {seen === c.id && (
                <div className="cntlist-body small">
                  {c.lines.map((l) => ({ ...l, name: byId[l.item_id]?.name || '' })).sort((a, b) => a.name.localeCompare(b.name)).map((l) => {
                    const i = c.ins.find((x) => x.item_id === l.item_id)
                    return <div key={l.item_id}>{l.name}: <b>{q(l.left, l.item_id)}</b>{i && <span className="muted"> · {t('c166.list.in', { qty: q(i.qty, i.item_id) })}</span>}</div>
                  })}
                  {c.note && <div className="muted">{c.note}</div>}
                  {c.changes.map((g, i) => (
                    <div key={i} className="muted">{t(`c166.list.change.${g.kind}`, { item: g.item, was: g.was == null ? t('c166.list.empty') : qtyU(g.was, g.unit), now: g.now == null ? t('c166.list.empty') : qtyU(g.now, g.unit), who: g.by || t('c166.list.someone'), when: fmtDateTime(g.at, lang, timezone) })}</div>
                  ))}
                </div>
              )}
            </div>
          ))}
        </section>
      )}

      {filled.length > 0 && (
        <section className="card" style={{ marginBottom: 12 }}>
          <button type="button" className="linkbtn" aria-expanded={sorted} onClick={() => setSorted((x) => !x)}>{t('c166.buy.sorted', { n: filled.length })}</button>
          {sorted && filled.map((p) => (
            <div key={p.line_id} className="trow">
              <div><span className="nowrap">{date(p.day)}</span> <b>{p.name}</b><span className="muted small"> · {p.rows.length ? p.rows.map((r) => `${byId[r.item_id]?.name} ${q(r.qty, r.item_id)}`).join(', ') : t('c166.buy.nothing')}</span></div>
              <button type="button" className="linkbtn small" onClick={() => setFill(p)}>{t('c166.list.edit')}</button>
            </div>
          ))}
        </section>
      )}

      {ownerAdmin && <ItemList items={items} onChanged={reload} />}
      {fill && <FillModal line={fill} onClose={() => setFill(null)} onSaved={() => { setFill(null); toast(t('c166.buy.saved')); reload() }} />}
      {confirmEl}
    </>
  )
}

// One line per item: what is left, and (when asked for) what came in without a PO. `count`: a count being corrected.
function CountForm({ d, count, items, onClose, onSaved }) {
  const { t, lang } = useT()
  const [confirm, confirmEl] = useConfirm()
  const { timezone } = useShop()
  const { roleName } = useAuth()
  const ownerAdmin = roleName === 'Owner' || roleName === 'Admin'
  const today = shopToday(timezone)
  const [id] = useState(() => count?.id || newId())   // saved twice after a lost reply: still one count
  const [day, setDay] = useState(count?.day || today)
  const [note, setNote] = useState(count?.note || '')
  const [fail, setFail] = useState(null)
  const [busy, setBusy] = useState(false)
  const str = (v) => (v == null ? '' : String(n2(v)).replace('.', ','))
  const list = useMemo(() => items.filter((x) => x.counted || count?.lines.some((l) => l.item_id === x.id) || count?.ins.some((l) => l.item_id === x.id)), [items, count])
  const [v, setV] = useState(() => Object.fromEntries(list.map((x) => {
    const i = count?.ins.find((l) => l.item_id === x.id)
    return [x.id, { left: str(count?.lines.find((l) => l.item_id === x.id)?.left), in: str(i?.qty), open: !!i }]
  })))
  const put = (x, k, val) => setV((o) => ({ ...o, [x]: { ...o[x], [k]: val } }))
  const last = d.counts[0]?.day

  // what there should be before counting: what was left last time + the purchases filled in
  const before = (x) => {
    if (!count) { const h = x.history[0]; return h ? { day: h.day, left: Number(h.left), bought: Number(x.since || 0) } : null }
    const h = x.history.find((y) => y.count_id === count.id)
    if (!h || h.used == null) return null
    const own = Number(count.ins.find((l) => l.item_id === x.id)?.qty || 0)
    return { day: h.prev_day, left: n2(Number(h.used) + Number(h.left) - Number(h.bought)), bought: n2(Number(h.bought) - own) }
  }
  async function save() {
    const bad = list.some((x) => Number.isNaN(readQty(v[x.id].left)) || Number.isNaN(readQty(v[x.id].in)))
    if (bad) return setFail(t('c166.form.bad'))
    const blank = list.filter((x) => readQty(v[x.id].left) == null)
    if (blank.length === list.length) return setFail(t('c166.form.none'))
    setFail(null)
    if (blank.length) {
      const ok = await confirm({ title: t('c166.blank.title', { n: blank.length }), text: t('c166.blank.text', { items: blank.map((x) => x.name).join(', ') }), yes: t('c166.blank.yes') })
      if (ok !== true) return
    }
    setBusy(true)
    const { error } = await supabase.rpc('supply_count_save', { p_id: id, p_day: day, p_note: note.trim() || null,
      p_lines: list.map((x) => ({ item_id: x.id, left: readQty(v[x.id].left) })), p_ins: list.map((x) => ({ item_id: x.id, qty: readQty(v[x.id].in) })) })
    setBusy(false)
    if (error) return setFail(errorText(error, t))
    onSaved()
  }
  return (
    <>
      <PageHead title={count ? t('c166.form.edit', { date: fmtDate(count.day, lang) }) : t('c166.form.title')} actions={
        <div className="row" style={{ gap: 8 }}><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('common.save')}</Button></div>} />
      {fail && <Notice kind="err" style={{ marginBottom: 12 }}>{fail}</Notice>}
      <div className="card cntform">
        {!count && <Input label={t('c166.form.day')} type="date" value={day} min={ownerAdmin ? undefined : last && last > addDays(today, -7) ? addDays(last, 1) : addDays(today, -7)} max={today} onChange={(e) => setDay(e.target.value)} fieldClass="cntform-day" />}
        {list.map((x) => {
          const b = before(x)
          const left = readQty(v[x.id].left), inn = readQty(v[x.id].in)
          const used = b && left != null && !Number.isNaN(left) && !Number.isNaN(inn) ? n2(b.left + b.bought + (inn || 0) - left) : null
          return (
            <div key={x.id} className="cntform-row">
              <div className="cntform-item">
                <b>{x.name}</b>
                <div className="small muted">{b ? [t('c166.form.last', { qty: qtyU(b.left, x.unit), date: fmtDate(b.day, lang) }), b.bought > 0 ? t('c166.form.bought', { qty: qtyU(b.bought, x.unit) }) : null].filter(Boolean).join(' · ') : t('c166.form.new')}</div>
                {used != null && used >= 0 && <div className="small">{t('c166.form.used', { qty: qtyU(used, x.unit) })}</div>}
                {used != null && used < 0 && <div className="small cntform-over">{t('c166.form.over')}</div>}
                {b && !v[x.id].open && <button type="button" className="linkbtn small" onClick={() => put(x.id, 'open', true)}>{t('c166.form.addIn')}</button>}
              </div>
              {b && v[x.id].open && <Input label={t('c166.form.in')} aria-label={t('c166.form.inAria', { item: x.name })} value={v[x.id].in} onChange={(e) => put(x.id, 'in', e.target.value)} inputMode="decimal" suffix={x.unit} error={Number.isNaN(inn) ? t('c166.form.bad') : null} />}
              <Input label={t('c166.form.left')} aria-label={t('c166.form.leftAria', { item: x.name })} value={v[x.id].left} onChange={(e) => put(x.id, 'left', e.target.value)} inputMode="decimal" suffix={x.unit} error={Number.isNaN(left) ? t('c166.form.bad') : null} />
            </div>
          )
        })}
        <Input label={t('c166.form.note')} value={note} onChange={(e) => setNote(e.target.value)} maxLength={300} />
        <div className="row" style={{ gap: 8, justifyContent: 'flex-end', marginTop: 10 }}><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('common.save')}</Button></div>
      </div>
      {confirmEl}
    </>
  )
}

// The items in a purchase: rows of item + quantity (also used by "Tambah belanja"). rows: [{ item_id, qty (text) }]
export function SupplyRows({ items, rows, onChange }) {
  const { t } = useT()
  const set = (i, k, v) => onChange(rows.map((r, j) => (j === i ? { ...r, [k]: v } : r)))
  return (
    <>
      {rows.map((r, i) => (
        <div key={i} className="cntrows">
          <Select aria-label={`${t('c166.rows.item')} ${i + 1}`} value={r.item_id} onChange={(e) => set(i, 'item_id', e.target.value)}
            options={[{ value: '', label: t('c166.rows.pick') }, ...items.filter((x) => x.id === r.item_id || !rows.some((y) => y.item_id === x.id)).map((x) => ({ value: x.id, label: x.name }))]} />
          <Input aria-label={`${t('c166.rows.qty')} ${i + 1}`} placeholder={t('c166.rows.qty')} value={r.qty} inputMode="decimal" onChange={(e) => set(i, 'qty', e.target.value)} suffix={items.find((x) => x.id === r.item_id)?.unit} />
          <button type="button" className="linkbtn small" aria-label={`${t('common.remove')} ${i + 1}`} onClick={() => onChange(rows.filter((_, j) => j !== i))}>{t('common.remove')}</button>
        </div>
      ))}
      {rows.length < items.length && <button type="button" className="linkbtn small" onClick={() => onChange([...rows, { item_id: '', qty: '' }])}>{t('c166.rows.add')}</button>}
    </>
  )
}
// null when a row isn't complete; empty rows are left out
export function readRows(rows) {
  const out = []
  for (const r of rows) {
    if (!r.item_id && !String(r.qty).trim()) continue
    const v = readQty(r.qty)
    if (!r.item_id || !(v > 0)) return null
    out.push({ item_id: r.item_id, qty: v })
  }
  return out
}
export const rowsOf = (rows) => (rows || []).map((r) => ({ item_id: r.item_id, qty: String(n2(r.qty)).replace('.', ',') }))

function FillModal({ line, onClose, onSaved }) {
  const { t, lang } = useT()
  const [d, setD] = useState(null)
  const [rows, setRows] = useState([])
  const [after, setAfter] = useState(false)
  const [fail, setFail] = useState(null)
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    let live = true
    supabase.rpc('supply_line_get', { p_line: line.line_id }).then(({ data, error }) => {
      if (!live) return
      if (error) return setFail(errorText(error, t))
      setD(data); setAfter(!!data.after_count)
      setRows(data.rows.length ? rowsOf(data.rows) : [{ item_id: '', qty: '' }])
    })
    return () => { live = false }
  }, [line]) // eslint-disable-line react-hooks/exhaustive-deps
  async function save(list) {
    if (!list || (!list.length && list !== NONE)) return setFail(t('c166.rows.need'))
    setBusy(true); setFail(null)
    const { error } = await supabase.rpc('supply_line_set', { p_line: line.line_id, p_rows: list, p_after_count: after })
    setBusy(false)
    if (error) return setFail(errorText(error, t))
    onSaved()
  }
  return (
    <Modal open title={t('c166.rows.title')} onClose={onClose}
      footer={<><Button onClick={() => save(NONE)} disabled={!d || busy}>{t('c166.rows.none')}</Button><Button variant="primary" loading={busy} disabled={!d} onClick={() => save(readRows(rows))}>{t('common.save')}</Button></>}>
      {fail && <Notice kind="err" style={{ marginBottom: 10 }}>{fail}</Notice>}
      <div style={{ marginBottom: 10 }}>{fmtDate(line.day, lang)} · <b>{line.name}</b><span className="muted"> · {line.shop} · {line.po_number}</span></div>
      {d && <SupplyRows items={d.items} rows={rows} onChange={setRows} />}
      {d?.count_days.includes(line.day) && <div style={{ marginTop: 12 }}><Toggle checked={after} onChange={setAfter} label={t('c166.rows.after')} /></div>}
      <div className="hint">{t('c166.rows.hint')}</div>
    </Modal>
  )
}
const NONE = []

// The list of items, kept by the Owner and the Admins: tick what is counted
function ItemList({ items, onChanged }) {
  const { t } = useT()
  const toast = useToast()
  const [f, setF] = useState({ name: '', unit: '' })
  const [edit, setEdit] = useState(null)
  const [busy, setBusy] = useState(false)
  async function run(p) {
    setBusy(true)
    const { error } = await p
    setBusy(false)
    if (error) { toast(errorText(error, t), 'err'); return false }
    onChanged(); return true
  }
  const save = (id, name, unit, counted) => run(supabase.rpc('supply_item_save', { p_id: id, p_name: name, p_unit: unit, p_counted: counted }))
  const quick = QUICK.filter(([name]) => !items.some((x) => x.name.toLowerCase() === name.toLowerCase()))
  return (
    <section className="card" id="items">
      <b>{t('c166.items.title')}</b>
      <div className="small muted" style={{ margin: '2px 0 8px' }}>{t('c166.items.sub')}</div>
      {items.map((x) => edit?.id === x.id ? (
        <form key={x.id} className="cntrows" onSubmit={async (e) => { e.preventDefault(); if (await save(x.id, edit.name, edit.unit, x.counted)) setEdit(null) }}>
          <Input aria-label={t('c166.items.name')} value={edit.name} maxLength={80} onChange={(e) => setEdit({ ...edit, name: e.target.value })} />
          <Input aria-label={t('c166.items.unit')} value={edit.unit} maxLength={20} onChange={(e) => setEdit({ ...edit, unit: e.target.value })} />
          <span className="row" style={{ gap: 8 }}><Button size="sm" type="submit" variant="primary" disabled={busy}>{t('common.save')}</Button><Button size="sm" onClick={() => setEdit(null)}>{t('common.cancel')}</Button></span>
        </form>
      ) : (
        <div key={x.id} className="trow">
          <label className="row" style={{ gap: 8 }}><input type="checkbox" checked={x.counted} disabled={busy} aria-label={t('c166.items.countedAria', { item: x.name })} onChange={(e) => save(x.id, x.name, x.unit, e.target.checked)} /><span>{x.name}<span className="muted small"> · {x.unit}</span></span></label>
          <span className="row" style={{ gap: 10 }}>
            <button type="button" className="linkbtn small" onClick={() => setEdit({ id: x.id, name: x.name, unit: x.unit })}>{t('c166.items.rename')}</button>
            {!x.used_before && <button type="button" className="linkbtn small" onClick={() => run(supabase.rpc('supply_item_delete', { p_id: x.id }))}>{t('common.delete')}</button>}
          </span>
        </div>
      ))}
      <form className="cntrows" style={{ marginTop: 10 }} onSubmit={async (e) => { e.preventDefault(); if (await save(null, f.name, f.unit, true)) setF({ name: '', unit: '' }) }}>
        <Input label={t('c166.items.name')} placeholder={t('c166.items.namePh')} value={f.name} maxLength={80} onChange={(e) => setF({ ...f, name: e.target.value })} />
        <Input label={t('c166.items.unit')} placeholder={t('c166.items.unitPh')} value={f.unit} maxLength={20} onChange={(e) => setF({ ...f, unit: e.target.value })} />
        <Button type="submit" icon="plus" disabled={busy}>{t('c166.items.add')}</Button>
      </form>
      {quick.length > 0 && (
        <div className="row wrap small" style={{ gap: 6, marginTop: 8 }}>
          <span className="muted">{t('c166.items.quick')}</span>
          {quick.map(([name, unit]) => <Button key={name} size="sm" disabled={busy} onClick={() => save(null, name, unit, true)}>{`${name} (${unit})`}</Button>)}
        </div>
      )}
    </section>
  )
}

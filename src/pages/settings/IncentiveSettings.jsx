import React, { useEffect, useState } from 'react'
import { Button, Card, Input, Notice, Select, Toggle, useToast } from '../../components/ui'
import { supabase, errorText } from '../../lib/supabase'
import { useShop } from '../../context/ShopContext'
import { useT } from '../../lib/i18n'
import { fmtDate, num, readAmount, rp } from '../../lib/format'
import { shopToday } from '../../lib/customers'

// Settings → Insentif staf & foto nota (item 62, update 154b; Pemilik/Admin): who is on the incentive, the rules and
// amounts (they apply to every month not locked), and the nota photo: required when receiving, read by Claude.
const MODELS = [['claude-haiku-5-5', 'Claude Haiku 5.5'], ['claude-sonnet-5-5', 'Claude Sonnet 5.5'], ['claude-opus-5-5', 'Claude Opus 5.5']]
const n0 = (v) => (v == null ? '' : num(v))
const dec = (v) => { const x = Number(String(v).replace(',', '.')); return Number.isFinite(x) ? x : NaN }

export default function IncentiveSettings({ id }) {
  const { t, lang } = useT()
  const toast = useToast()
  const { timezone } = useShop()
  const [staff, setStaff] = useState(null)
  const [s, setS] = useState(null)       // incentive_settings
  const [n, setN] = useState(null)       // nota_settings
  const [f, setF] = useState(null)
  const [err, setErr] = useState({})
  const [busy, setBusy] = useState(false)
  const [loadErr, setLoadErr] = useState(null)
  const [spent, setSpent] = useState(null)

  async function load() {
    const [a, b, c, p, r] = await Promise.all([
      supabase.from('incentive_settings').select('*').maybeSingle(),
      supabase.from('nota_settings').select('*').maybeSingle(),
      supabase.from('profiles').select('id, name, status, roles(name)').eq('status', 'active').order('name'),
      supabase.from('incentive_people').select('user_id, active'),
      supabase.from('nota_reads').select('cost_usd, created_at').gte('created_at', new Date(Date.now() - 31 * 864e5).toISOString()),
    ])
    const e = a.error || b.error || c.error || p.error
    if (e) return setLoadErr(errorText(e, t))
    const on = Object.fromEntries((p.data || []).map((x) => [x.user_id, x.active]))
    setStaff((c.data || []).filter((x) => x.roles?.name !== 'Fleet manager').map((x) => ({ id: x.id, name: x.name, role: x.roles?.name, on: !!on[x.id] })))
    setS(a.data); setN(b.data)
    const month = shopToday(timezone).slice(0, 7)
    const inShop = (iso) => new Date(iso).toLocaleDateString('en-CA', { timeZone: timezone || 'Asia/Makassar' }).slice(0, 7)
    setSpent((r.data || []).filter((x) => inShop(x.created_at) === month).reduce((sum, x) => sum + Number(x.cost_usd || 0), 0))
    setF({
      booking_amount: n0(a.data.booking_amount), booking_cap: n0(a.data.booking_cap), booking_uncapped: a.data.booking_uncapped,
      booking_min_hours: String(a.data.booking_min_hours), clean_amount: n0(a.data.clean_amount), clean_max_rate: String(a.data.clean_max_rate).replace('.', ','),
      spike_multiplier: String(a.data.spike_multiplier).replace('.', ','), price_watch_pct: String(a.data.price_watch_pct).replace('.', ','), paper_mode: a.data.paper_mode,
      required: b.data.required, read_on: b.data.read_on, model: b.data.model, monthly_cap_idr: n0(b.data.monthly_cap_idr), idr_per_usd: n0(b.data.idr_per_usd),
      later_days: String(b.data.later_days ?? 7),
    })
  }
  useEffect(() => { load() }, []) // eslint-disable-line react-hooks/exhaustive-deps

  async function person(p, on) {
    const { error } = await supabase.rpc('incentive_set_person', { p_user: p.id, p_on: on })
    if (error) return toast(errorText(error, t), 'err')
    setStaff((x) => x.map((y) => (y.id === p.id ? { ...y, on } : y)))
    toast(on ? t('u62.set.personOn', { name: p.name }) : t('u62.set.personOff', { name: p.name }))
  }
  async function save() {
    const e = {}
    const amt = (k) => { const v = readAmount(f[k]); if (!(v >= 0)) e[k] = t('u62.set.errAmount'); return v }
    const p = {
      booking_amount: amt('booking_amount'), booking_cap: amt('booking_cap'), booking_uncapped: f.booking_uncapped,
      booking_min_hours: dec(f.booking_min_hours), clean_amount: amt('clean_amount'), clean_max_rate: dec(f.clean_max_rate),
      spike_multiplier: dec(f.spike_multiplier), price_watch_pct: dec(f.price_watch_pct), paper_mode: f.paper_mode,
    }
    if (!(p.booking_min_hours >= 0 && p.booking_min_hours <= 72)) e.booking_min_hours = t('u62.set.errRange', { a: 0, b: 72 })
    if (!(p.clean_max_rate >= 0 && p.clean_max_rate <= 100)) e.clean_max_rate = t('u62.set.errRange', { a: 0, b: 100 })
    if (!(p.spike_multiplier >= 1 && p.spike_multiplier <= 20)) e.spike_multiplier = t('u62.set.errRange', { a: 1, b: 20 })
    if (!(p.price_watch_pct >= 0 && p.price_watch_pct <= 1000)) e.price_watch_pct = t('u62.set.errRange', { a: 0, b: 1000 })
    const q = { required: f.required, read_on: f.read_on, model: f.model, monthly_cap_idr: amt('monthly_cap_idr'), idr_per_usd: amt('idr_per_usd') }
    // 155 (item 63): "Nota menyusul" counts as a mistake after this many days
    const ld = Number(String(f.later_days || '').trim())
    if (!Number.isInteger(ld) || ld < 1 || ld > 60) e.later_days = t('u155.errLaterDays'); else q.later_days = ld
    setErr(e)
    if (Object.keys(e).length) return
    setBusy(true)
    const r1 = await supabase.rpc('incentive_save_settings', { p })
    const r2 = r1.error ? r1 : await supabase.rpc('nota_save_settings', { p: q })
    setBusy(false)
    if (r2.error) return toast(errorText(r2.error, t), 'err')
    toast(t('settings.saved'))
    load()
  }

  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e?.target ? e.target.value : e }))
  return (
    <Card title={t('settings.nav.incentive')} id={id}>
      {loadErr ? <Notice kind="err">{loadErr}</Notice> : !f ? <div className="muted">{t('common.loading')}</div> : (
        <>
          <div className="small muted" style={{ marginBottom: 8 }}>{t('u62.set.sub')}</div>
          <div className="sectionlabel" style={{ marginTop: 0 }}>{t('u62.set.who')}</div>
          <div className="kvlist" style={{ maxWidth: 560 }}>
            {staff.map((p) => (
              <div key={p.id}><span>{p.name} <span className="small muted">· {p.role}</span></span>
                <Toggle checked={p.on} onChange={(v) => person(p, v)} label={t('u62.set.on')} /></div>
            ))}
          </div>

          <div className="sectionlabel">{t('u62.set.bookings')}</div>
          <div className="formgrid" style={{ maxWidth: 720 }}>
            <Input label={t('u62.set.perBooking')} prefix="Rp" inputMode="numeric" value={f.booking_amount} onChange={set('booking_amount')} error={err.booking_amount} />
            <Input label={t('u62.set.cap')} prefix="Rp" inputMode="numeric" value={f.booking_cap} onChange={set('booking_cap')} error={err.booking_cap} disabled={f.booking_uncapped} />
            <div className="field"><label>&nbsp;</label><Toggle checked={f.booking_uncapped} onChange={(v) => setF((x) => ({ ...x, booking_uncapped: v }))} label={t('u62.noCap')} /></div>
            <Input label={t('u62.set.minHours')} suffix={t('u62.set.hours')} inputMode="decimal" value={f.booking_min_hours} onChange={set('booking_min_hours')} error={err.booking_min_hours} />
          </div>
          <div className="hint">{t('u62.set.bookingsHint', { hours: f.booking_min_hours })}</div>

          <div className="sectionlabel">{t('u62.set.clean')}</div>
          <div className="formgrid" style={{ maxWidth: 720 }}>
            <Input label={t('u62.set.cleanAmount')} prefix="Rp" inputMode="numeric" value={f.clean_amount} onChange={set('clean_amount')} error={err.clean_amount} />
            <Input label={t('u62.set.maxRate')} suffix="%" inputMode="decimal" value={f.clean_max_rate} onChange={set('clean_max_rate')} error={err.clean_max_rate} />
          </div>
          <div className="hint">{t('u62.set.cleanHint')}</div>

          <div className="sectionlabel">{t('u62.set.watch')}</div>
          <div className="formgrid" style={{ maxWidth: 720 }}>
            <Input label={t('u62.set.spike')} suffix={t('u62.set.spikeSuffix')} inputMode="decimal" value={f.spike_multiplier} onChange={set('spike_multiplier')} error={err.spike_multiplier} />
            <Input label={t('u62.set.priceWatch')} suffix="%" inputMode="decimal" value={f.price_watch_pct} onChange={set('price_watch_pct')} error={err.price_watch_pct} />
            <div className="field"><label>&nbsp;</label><Toggle checked={f.paper_mode} onChange={(v) => setF((x) => ({ ...x, paper_mode: v }))} label={t('u62.set.paper')} /></div>
          </div>

          <div className="sectionlabel">{t('u62.set.nota')}</div>
          <div className="formgrid" style={{ maxWidth: 720 }}>
            <div className="field"><label>&nbsp;</label><Toggle checked={f.required} onChange={(v) => setF((x) => ({ ...x, required: v }))} label={t('u62.set.required')} /></div>
            <div className="field"><label>&nbsp;</label><Toggle checked={f.read_on} onChange={(v) => setF((x) => ({ ...x, read_on: v }))} label={t('u62.set.readOn')} /></div>
            <Select label={t('u62.set.model')} value={f.model} onChange={set('model')} options={MODELS.map(([value, label]) => ({ value, label }))} />
            <Input label={t('u62.set.monthCap')} prefix="Rp" inputMode="numeric" value={f.monthly_cap_idr} onChange={set('monthly_cap_idr')} error={err.monthly_cap_idr} />
            <Input label={t('u62.set.rate')} prefix="Rp" inputMode="numeric" value={f.idr_per_usd} onChange={set('idr_per_usd')} error={err.idr_per_usd} />
            <Input label={t('u155.laterDays')} inputMode="numeric" value={f.later_days || ''} onChange={set('later_days')} error={err.later_days} hint={t('u155.laterDaysHint')} />
          </div>
          <div className="hint">{t('u62.set.notaHint', { spent: rp(Math.round((spent || 0) * Number(n?.idr_per_usd || 16500))) })}</div>

          <Notice kind="info" style={{ marginTop: 12 }}>{t('u62.set.applies', { date: s?.updated_at ? fmtDate(s.updated_at, lang, timezone) : '—' })}</Notice>
          <div className="row" style={{ marginTop: 12 }}><div className="spacer" /><Button variant="primary" loading={busy} onClick={save}>{t('common.save')}</Button></div>
        </>
      )}
    </Card>
  )
}

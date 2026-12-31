import React, { useEffect, useRef, useState } from 'react'
import { Link, useLocation, useNavigate } from 'react-router-dom'
import { Page } from '../../components/Layout'
import { Badge, Button, Card, Empty, Input, Modal, Notice, SubTabs, useConfirm, usePopover, useToast } from '../../components/ui'
import { confirmKm } from '../../lib/mileage'
import Icon from '../../components/Icon'
import { useAuth } from '../../context/AuthContext'
import { useShop } from '../../context/ShopContext'
import { useT } from '../../lib/i18n'
import { supabase, errorText } from '../../lib/supabase'
import { invoiceNo, jobNo, km, num, rp } from '../../lib/format'
import { usePageTitle } from '../../lib/branding'
import { DriverText } from '../../components/DriverText'
import LastService from '../../components/LastService'
import { plateDriver, vehicleName } from '../../lib/customers'
import { PRIORITY_COLOR, WORKFLOW_COLOR, splitConcerns } from '../../lib/jobs'
import { useCatalogData } from '../catalog/useCatalogData'
import { useJobData, useStaff } from './useJobData'
import { BlurInput, MoreMenu, useRun } from './common'
import ServicesTab from './ServicesTab'
import JobInspections from './JobInspections'
import JobActivity from './JobActivity'
import { AppointmentsCard, ApprovalsCard, AttachmentsCard, ProfitCard, StatusCard, TotalsCard } from './JobSide'
import { DeferredBanner } from './Deferred'
import { PaperworkCard, useOwnerAdmin } from '../../components/Paperwork'
import DueBanner from './DueWork'
import { addBundleService } from './ServicesTab'
import AppointmentModal from '../calendar/AppointmentModal'
import OrderModal from '../inventory/OrderModal'
import AddToJobModal from '../inventory/AddToJobModal'
import { poLinesNotOnJob } from '../../lib/inventory'
import { jobListPath } from '../../lib/nav'
import { PartsOrdersCard, partCandidates } from './JobParts'
import { ApprovalModal, CreditModal, DiscountModal, FeeModal, FleetDecisionModal, InvoiceModal, PayBackCreditModal, PaymentModal, ReasonModal } from './JobModals'

const TABS = ['services', 'concerns', 'inspections', 'activity']

export default function JobPage({ id }) {
  const { t } = useT()
  const navigate = useNavigate()
  const { can, isFleet } = useAuth()
  // a fleet login without "Setujui servis" doesn't decide (150, item 51)
  const [fleetDecide, setFleetDecide] = useState(true)
  useEffect(() => {
    if (isFleet) supabase.rpc('fleet_can', { p_what: 'decide' }).then(({ data }) => setFleetDecide(data !== false))
  }, [isFleet])
  const { settings } = useShop()
  // catalog parts with a drum (bulk oil): never ticked by themselves in Pesan part (152, item 55)
  const [drumItems, setDrumItems] = useState(null)
  useEffect(() => {
    let live = true
    supabase.from('oil_drums').select('catalog_item_id').then(({ data }) => { if (live) setDrumItems(new Set((data || []).map((d) => d.catalog_item_id))) })
    return () => { live = false }
  }, [])
  const { job, error, missing, reload } = useJobData(id)
  const { data: cat, reload: reloadCat } = useCatalogData()
  const staff = useStaff()
  const ownerAdmin = useOwnerAdmin() // item 47: Berkas diterima
  const { run, busy } = useRun(reload)
  // A driver typed here is also saved as the vehicle's driver (Nov 4, Denny), unless the tick is cleared for a one-off
  // substitute. Clearing the job's driver never clears the vehicle's.
  const [keepDriver, setKeepDriver] = useState(true)
  const saveDriver = (field, val) => run(async () => {
    const patch = { [field]: val.trim() || null }
    const r = await supabase.from('repair_orders').update(patch).eq('id', job.ro.id).select('driver_name, driver_phone').single()
    const v = job.vehicle
    if (r.error || !keepDriver || !can('edit_customers') || !v) return r
    // what the job has now; empty fields don't clear the vehicle's
    const next = {}
    if (r.data?.driver_name && r.data.driver_name !== v.driver_name) next.driver_name = r.data.driver_name
    if (r.data?.driver_phone && r.data.driver_phone !== v.driver_phone) next.driver_phone = r.data.driver_phone
    if (!Object.keys(next).length) return r
    return supabase.from('vehicles').update(next).eq('id', v.id)
  })
  // Invoicing and voiding move stock, so the catalog (stock badges) is reloaded after those.
  const runStock = async (fn, okText) => { const ok = await run(fn, okText); reloadCat(); return ok }
  const [tab, setTab] = useState('services')
  const [modal, setModal] = useState(null) // { kind, ...}
  // "Start job" from a service schedule arrives as ?addSchedule=<id>: add that service once, then tidy the address.
  const location = useLocation()
  const addSched = new URLSearchParams(location.search).get('addSchedule')
  const addedSched = useRef(false)
  useEffect(() => {
    if (!addSched || !job || !cat || addedSched.current) return
    addedSched.current = true
    navigate(`/jobs/${id}`, { replace: true })
    const x = (job.schedules || []).find((sc) => sc.id === addSched)
    if (!x || !can('edit_jobs') || job.ro.order_status === 'invoice' || job.ro.closed_at || job.services.some((sv) => sv.service_schedule_id === x.id && sv.approval_status !== 'declined' && sv.approval_status !== 'deferred')) return
    const tp = x.template_id ? cat.templates.find((tt) => tt.id === x.template_id) : null
    run(() => addBundleService({ job, cat, tp, name: x.name, scheduleId: x.id }), t('job.serviceAdded', { name: tp ? tp.name : x.name }))
  }, [addSched, job, cat]) // eslint-disable-line react-hooks/exhaustive-deps
  const [confirm, confirmEl] = useConfirm()
  const [kmAsk, setKmAsk] = useState(null) // "km tidak terbaca": asking why (143)
  const toast = useToast()

  // Tab title: "DA 8130 BN · #100001" (Nov 3, Denny: tell many open job tabs apart).
  usePageTitle(job ? [plateDriver(job.vehicle, job.ro.driver_name || job.vehicle?.driver_name), `#${jobNo(job.ro.job_number)}`].filter(Boolean).join(' · ') : null)
  if (missing) return <Page><Card><Empty icon="info" title={t('job.notFound')} action={<Link className="btn" to={jobListPath(isFleet)}>{t('job.backToList')}</Link>} /></Card></Page>
  if (!job || !cat) return <Page><div className="muted">{error ? errorText(error, t) : t('common.loading')}</div></Page>

  const ro = job.ro
  const canEdit = can('edit_jobs')
  const invoiced = ro.order_status === 'invoice'
  const closed = !!ro.closed_at
  const editable = canEdit && !invoiced && !closed
  const workEditable = canEdit && !closed
  const showCost = can('view_costs')
  const canPay = can('record_payments')
  const canVoid = can('void_invoices')
  const canIssue = can('issue_credits')
  const canRefund = can('refund_payments')
  // Parts are ordered from an open estimate by whoever manages inventory; deliveries land on the shelf.
  const canOrder = can('manage_inventory') && !invoiced && !closed
  const candidates = canOrder ? partCandidates(job, cat, t, { showCost, markup: settings?.default_markup_pct, drumItems }) : []
  // PO lines not on the job yet can be put on it by whoever edits jobs and orders parts (141)
  const canAddFromPo = canOrder && canEdit
  const open = (kind, extra = {}) => setModal({ kind, ...extra })
  const close = () => setModal(null)
  const v = job.vehicle
  const c = job.customer
  const primary = job.contacts.find((x) => x.is_primary) || job.contacts[0]

  const moneyOnJob = job.payments.reduce((a, p) => a + (p.kind === 'refund' ? -1 : 1) * Number(p.amount), 0) !== 0 || job.appliedCredits.length > 0
  const menu = [
    // close_job refuses a job with money on it; say so (and who can refund) instead of opening the form.
    editable && { label: t('job.closeNoInvoice'), icon: 'lock', onClick: () => (moneyOnJob ? toast(t('job.closeHasMoney'), 'err') : open('close')) },
    closed && canEdit && { label: t('job.reopen'), icon: 'edit', onClick: () => run(() => supabase.rpc('reopen_job', { p_ro: ro.id }), t('job.reopened')) },
    // Jobs with money or invoice history are kept (the database refuses to delete them).
    !invoiced && can('delete_jobs') && !job.payments.length && !job.voids.length && !job.appliedCredits.length
      && { label: t('job.deleteEstimate'), icon: 'trash', danger: true, onClick: () => open('delete') },
  ]

  // "Km tidak terbaca" (143): ticking it asks why (the database needs a reason); unticking clears it.
  async function setKmUnreadable(on) {
    if (!on) return run(() => supabase.from('repair_orders').update({ km_unreadable: false, km_unreadable_note: null }).eq('id', ro.id))
    setKmAsk({ why: '' })
  }
  async function saveKmUnreadable() {
    const why = (kmAsk?.why || '').trim()
    if (!why) return setKmAsk((x) => ({ ...x, err: t('u143.kmUnreadableNeedWhy') }))
    const ok = await run(() => supabase.from('repair_orders').update({ km_unreadable: true, km_unreadable_note: why }).eq('id', ro.id))
    if (ok) setKmAsk(null)
  }

  // Odometer readings: a reading lower than anything known for this vehicle (or out below in) is checked first.
  async function saveOdo(field, val, reset) {
    const n = String(val).trim() ? Number(String(val).replace(/[.\s]/g, '')) : null
    if (n !== null && (!Number.isInteger(n) || n < 0 || n > 9999999)) { reset(); return false }
    if (n !== null && !(await confirmKm({ value: n, vehicleId: ro.vehicle_id, excludeRo: ro.id, ownKm: [ro.odometer_in, ro.odometer_out], confirm, t, fmt: km, jobNo }))) { reset(); return false }
    return run(() => supabase.from('repair_orders').update({ [field]: n }).eq('id', ro.id))
  }

  // A fleet manager sees the work, concerns and inspections; the shop's activity log stays internal.
  const tabs = <SubTabs tabs={TABS.filter((x) => !(isFleet && x === 'activity')).map((x) => ({ value: x, label: t(`job.tab.${x}`) + (x === 'concerns' && job.concerns.length ? ` (${job.concerns.length})` : '') }))} active={tab} onChange={setTab} />

  return (
    <Page>
      <div className="jobgrid">
        <div className="jobmain">
          <section className="card jobhead">
            <div className="row wrap" style={{ gap: 10, alignItems: 'flex-start' }}>
              <div style={{ minWidth: 0, flex: '1 1 320px' }}>
                <h1 className="jobtitle">
                  {t('job.jobNo', { no: jobNo(ro.job_number) })} <span className="muted">({invoiced ? invoiceNo(ro.invoice_number) : closed ? t('job.closed') : t('job.estimate')})</span>
                  {' — '}<Link to={`/customers/${c?.id}`} className="plainlink">{c?.display_name}</Link>
                </h1>
                <div className="row wrap" style={{ gap: 6, marginTop: 6 }}>
                  <Badge color={PRIORITY_COLOR[ro.priority]}>{t(`job.pri.${ro.priority}`)}</Badge>
                  <Badge color={WORKFLOW_COLOR[ro.workflow_status]}>{t(`job.wf.${ro.workflow_status}`)}</Badge>
                  {closed && <Badge color="gray">{t('job.closed')}</Badge>}
                  {ro.archived_at && invoiced && <Badge color="gray">{t('job.pickedUpBadge')}</Badge>}
                </div>
              </div>
              <div className="row" style={{ gap: 8 }}>
                <PrintButton invoiced={invoiced} onPrint={(doc) => navigate(`/print/jobs/${ro.id}?doc=${doc}`)} />
                <MoreMenu label={t('job.more')} items={menu} />
              </div>
            </div>
            {closed && <Notice kind="warn" style={{ marginTop: 12 }}>{t(isFleet ? 'fleet.closedNotice' : 'job.closedNotice', { reason: ro.close_reason || '' })}</Notice>}
            {invoiced && !isFleet && <Notice kind="info" style={{ marginTop: 12 }}>{t('job.invoicedNotice')}</Notice>}
            <div className="jobhead-grid">
              <div className="jobhead-who">
                <div className="muted small">{t('job.customer')}</div>
                <div><b>{c?.display_name}</b>{primary && <span className="muted"> · {t('job.attn', { name: primary.name })}</span>}</div>
                <div className="muted small" style={{ marginTop: 8 }}>{t('job.vehicle')}</div>
                <div><Link to={`/customers/vehicles/${v?.id}`} className="plainlink"><b>{v?.plate}</b></Link> · {vehicleName(v) || '—'}{v?.mileage_km != null && <span className="muted"> · {km(v.mileage_km)}</span>}</div>
                <div className="row" style={{ gap: 8, marginTop: 8 }}>
                  <label className="mini">{t('job.odoIn')}
                    <BlurInput className="input cell num" style={{ width: 110 }} disabled={!editable} value={ro.odometer_in != null ? num(ro.odometer_in) : ''} placeholder="km" aria-label={t('job.odometerIn')}
                      onCommit={(val, reset) => saveOdo('odometer_in', val, reset)} />
                  </label>
                  {/* Km out was dropped (Denny, Nov 5, migration 139): only the km in is recorded. */}
                  {/* No km to read (towed in, broken odometer): "km tidak terbaca" with a reason lets it be invoiced (143) */}
                  {ro.odometer_in == null && (editable || ro.km_unreadable) && (
                    <label className="row small" style={{ gap: 6, alignSelf: 'flex-end', marginBottom: 6 }}>
                      <input type="checkbox" checked={!!ro.km_unreadable} disabled={!editable} onChange={(e) => setKmUnreadable(e.target.checked)} />
                      {t('u143.kmUnreadable')}
                    </label>
                  )}
                </div>
                {ro.odometer_in == null && ro.km_unreadable && (
                  editable ? (
                    <label className="mini" style={{ marginTop: 6 }}>{t('u143.kmUnreadableWhy')}
                      <BlurInput className="input cell" style={{ width: 260 }} value={ro.km_unreadable_note || ''} maxLength={200} placeholder={t('u143.kmUnreadableEx')} aria-label={t('u143.kmUnreadableWhy')}
                        onCommit={(val, reset) => { if (!val.trim()) { toast(t('u143.kmUnreadableNeedWhy'), 'err'); reset(); return false } return run(() => supabase.from('repair_orders').update({ km_unreadable_note: val.trim() }).eq('id', ro.id)) }} />
                    </label>
                  ) : ro.km_unreadable_note && <div className="small muted" style={{ marginTop: 4 }}>{t('u143.kmUnreadableShown', { why: ro.km_unreadable_note })}</div>
                )}
                {v?.id && <LastService vehicleId={v.id} excludeRo={ro.id} />}
                {/* Who brought it in (migration 136): printed on the estimate and invoice; locked once invoiced. */}
                {editable ? (
                  <div className="row wrap" style={{ gap: 8, marginTop: 8 }}>
                    <label className="mini">{t('drv.broughtBy')}
                      <BlurInput className="input cell" style={{ width: 170 }} value={ro.driver_name || ''} maxLength={120} placeholder={t('drv.name')} aria-label={t('drv.broughtBy')}
                        onCommit={(val) => saveDriver('driver_name', val)} />
                    </label>
                    <label className="mini">{t('drv.phone')}
                      <BlurInput className="input cell" style={{ width: 140 }} value={ro.driver_phone || ''} maxLength={40} inputMode="tel" placeholder="0812-…" aria-label={t('drv.phone')}
                        onCommit={(val) => saveDriver('driver_phone', val)} />
                    </label>
                    {can('edit_customers') && job.vehicle && (
                      <label className="inlinecheck small" style={{ alignSelf: 'flex-end' }}>
                        <input type="checkbox" checked={keepDriver} onChange={(e) => setKeepDriver(e.target.checked)} />
                        <span>{t('drv138.keepOnVehicle', { plate: job.vehicle.plate })}</span>
                      </label>
                    )}
                  </div>
                ) : (ro.driver_name || ro.driver_phone) ? (
                  <div style={{ marginTop: 8 }}><span className="muted small">{t('drv.broughtBy')}:</span> <DriverText name={ro.driver_name} phone={ro.driver_phone} /></div>
                ) : null}
              </div>
              <div className="notebox">
                <div className="sectionlabel" style={{ marginTop: 0 }}>{t('job.customerConcern')}</div>
                {job.concerns.length === 0 ? <div className="muted small">{t('job.noConcerns')}</div> : (
                  <ul className="concernlist">{job.concerns.map((x) => <li key={x.id}>{x.text}</li>)}</ul>
                )}
                {editable && <button type="button" className="linkbtn small" onClick={() => setTab('concerns')}>{job.concerns.length ? t('job.editConcerns') : t('job.addConcern')}</button>}
              </div>
              {!isFleet && <div className="notebox">
                <div className="sectionlabel" style={{ marginTop: 0 }}>{t('job.shopNotes')}</div>
                <BlurInput multiline rows={3} className="textarea bare" disabled={!canEdit} value={ro.shop_notes || ''} placeholder={t('job.shopNotesHint')} aria-label={t('job.shopNotes')}
                  onCommit={(val) => run(() => supabase.from('repair_orders').update({ shop_notes: val.trim() || null }).eq('id', ro.id))} />
              </div>}
            </div>
          </section>

          <DueBanner job={job} cat={cat} editable={editable} run={run} busy={busy} />
          <DeferredBanner job={job} editable={editable} onCarried={reload} />

          <div className="card tabcard">{tabs}</div>

          {tab === 'services' && (
            <ServicesTab reloadCat={reloadCat} job={job} cat={cat} staff={staff} editable={editable} workEditable={workEditable} showCost={showCost}
              run={run} busy={busy} openApproval={(ids) => open('approval', { preselect: ids })} />
          )}
          {tab === 'concerns' && <ConcernsTab job={job} editable={editable} run={run} busy={busy} />}
          {tab === 'inspections' && <JobInspections job={job} cat={cat} staff={staff} editable={editable} run={run} busy={busy} />}
          {tab === 'activity' && <JobActivity job={job} cat={cat} staff={staff} showCost={showCost} />}

          {isFleet ? ro.recommendations && (
            <section className="card" style={{ marginTop: 16 }}>
              <div className="sectionlabel" style={{ marginTop: 0 }}>{t('job.recommendations')}</div>
              <div style={{ whiteSpace: 'pre-wrap' }}>{ro.recommendations}</div>
            </section>
          ) : (editable || invoiced) && (
            <section className="card" style={{ marginTop: 16 }}>
              <div className="sectionlabel" style={{ marginTop: 0 }}>{t('job.recommendations')}</div>
              <BlurInput multiline rows={2} disabled={!editable} value={ro.recommendations || ''} placeholder={t('job.recommendationsHint')} aria-label={t('job.recommendations')}
                onCommit={(val) => run(() => supabase.from('repair_orders').update({ recommendations: val.trim() || null }).eq('id', ro.id))} />
            </section>
          )}
        </div>

        <aside className="jobside">
          {/* approvals hidden while work is approved automatically (150, item 52); fleet logins without "Setujui servis" don't decide */}
          {!settings?.auto_approve && (
            <ApprovalsCard job={job} editable={editable} onRecord={() => open('approval')}
              fleetCanDecide={isFleet && fleetDecide && !invoiced && !closed} onFleetDecide={() => open('fleet')} />
          )}
          <AppointmentsCard job={job} staff={staff} canBook={editable} onOpen={(a) => open('appt', { appointment: a })} onNew={() => open('appt', {})} />
          {!isFleet && <PartsOrdersCard job={job} cat={cat} canOrder={canOrder} candidates={candidates} onOrder={() => open('order')}
            canAdd={canAddFromPo} onAddFromPo={() => open('addFromPo')} />}
          <StatusCard job={job} staff={staff} settings={settings} canEdit={canEdit} canFaktur={canEdit || canPay} editable={editable} canVoid={canVoid && invoiced}
            run={run} onInvoice={() => open('invoice')} onVoid={() => open('void')} />
          {ownerAdmin && invoiced && <PaperworkCard job={job} staff={staff} />}
          <TotalsCard job={job} settings={settings} editable={editable} canPay={canPay} canRefund={canRefund} canFixPaid={canVoid} canCredit={canPay || canIssue || canRefund}
            run={run} onPayment={() => open('payment')} onCredit={() => open('credit')} onFee={() => open('fee')} onDiscount={() => open('discount')} />
          {showCost && <ProfitCard job={job} />}
          {!isFleet && <AttachmentsCard job={job} canGeneral={canEdit && !closed} canSlip={canPay && !closed} run={run} />}
        </aside>
      </div>

      {confirmEl}
      <Modal open={!!kmAsk} title={t('u143.kmUnreadableTitle')} onClose={() => setKmAsk(null)}
        footer={<><Button onClick={() => setKmAsk(null)}>{t('common.cancel')}</Button><Button variant="primary" loading={busy} onClick={saveKmUnreadable}>{t('common.save')}</Button></>}>
        <Input label={t('u143.kmUnreadableWhy')} value={kmAsk?.why || ''} maxLength={200} placeholder={t('u143.kmUnreadableEx')} error={kmAsk?.err}
          onChange={(e) => setKmAsk((x) => ({ ...x, why: e.target.value, err: null }))} autoFocus />
        <div className="hint">{t('u143.kmUnreadableHint')}</div>
      </Modal>
      <AppointmentModal open={modal?.kind === 'appt'} onClose={close} appointment={modal?.appointment}
        defaults={{ ro_id: ro.id, customer_id: ro.customer_id, vehicle_id: ro.vehicle_id }}
        onSaved={() => { close(); reload() }} onDeleted={() => { close(); reload() }} />
      <OrderModal open={modal?.kind === 'order'} onClose={close} title={t('job.po.orderTitle', { no: jobNo(ro.job_number) })} intro={t('job.po.orderIntro')}
        candidates={candidates} suppliers={cat.suppliers} roId={ro.id} taxRate={settings?.tax_rate} showCost={showCost}
        onDone={(made, partial) => {
          close(); reload(); reloadCat()
          if (partial) toast(partial, 'err')
          else toast(made.length === 1 ? t('inv.order.madeOne', { no: made[0].po_number || '' }) : t('inv.order.madeMany', { n: made.length }))
        }} />
      <AddToJobModal open={modal?.kind === 'addFromPo'} onClose={close} jobNoText={jobNo(ro.job_number)} showCost={showCost}
        entries={modal?.kind === 'addFromPo' ? poLinesNotOnJob(job.pos, job.poLines, job.items, job.services, job.poLineLinks || {}) : []}
        services={job.services} items={job.items} poNoOf={(l) => job.pos.find((p) => p.id === l.po_id)?.po_number || '—'}
        catName={(id) => cat.items.find((x) => x.id === id)?.name}
        onDone={(n, partial) => { close(); reload(); if (partial) toast(partial, 'err'); else toast(t('u141.done', { n })) }} />
      <ApprovalModal open={modal?.kind === 'approval'} onClose={close} job={job} preselect={modal?.preselect} run={run} busy={busy} />
      {isFleet && <FleetDecisionModal open={modal?.kind === 'fleet'} onClose={close} job={job} run={run} busy={busy} />}
      <InvoiceModal open={modal?.kind === 'invoice'} onClose={close} job={job} settings={settings} staff={staff} run={runStock} busy={busy} />
      <PaymentModal open={modal?.kind === 'payment'} onClose={close} job={job} canRefund={!invoiced || canRefund} run={run} busy={busy} />
      <CreditModal open={modal?.kind === 'credit'} onClose={close} job={job} canApply={canPay} canIssue={canIssue} canUnapplyInvoiced={canVoid}
        canPayBack={canRefund} onPayBack={() => open('payback')} run={run} busy={busy} />
      <PayBackCreditModal open={modal?.kind === 'payback'} customer={c} onClose={close} onDone={(amount) => { close(); toast(t('credit.paidBack', { amount: rp(amount) })); reload() }} />
      <FeeModal open={modal?.kind === 'fee'} onClose={close} job={job} cat={cat} run={run} busy={busy} />
      <DiscountModal open={modal?.kind === 'discount'} onClose={close} job={job} cat={cat} run={run} busy={busy} />
      <ReasonModal open={modal?.kind === 'close'} onClose={close} title={t('job.closeNoInvoice')} text={t('job.closeText')} label={t('job.reason')}
        confirm={t('job.closeYes')} busy={busy} onConfirm={(reason) => run(() => supabase.rpc('close_job', { p_ro: ro.id, p_reason: reason }), t('job.closedToast')).then((ok) => ok && close())} />
      <ReasonModal open={modal?.kind === 'void'} onClose={close} title={t('job.voidInvoice')} text={t('job.voidText', { no: invoiceNo(ro.invoice_number) })} label={t('job.reason')}
        confirm={t('job.voidYes')} danger busy={busy} onConfirm={(reason) => runStock(() => supabase.rpc('void_invoice', { p_ro: ro.id, p_reason: reason }), t('job.voidedToast')).then((ok) => ok && close())} />
      <Modal open={modal?.kind === 'delete'} title={t('job.deleteEstimate')} onClose={close}
        footer={<><Button onClick={close}>{t('common.cancel')}</Button>
          <Button variant="danger" className="solid" loading={busy} onClick={async () => {
            const { error: err } = await supabase.from('repair_orders').delete().eq('id', ro.id)
            if (err) { close(); return run(async () => ({ error: err })) }
            navigate(jobListPath(isFleet), { replace: true })
          }}>{t('job.deleteYes')}</Button></>}>
        {t('job.deleteText', { no: jobNo(ro.job_number) })}
      </Modal>
    </Page>
  )
}

function ConcernsTab({ job, editable, run, busy }) {
  const { t } = useT()
  const [text, setText] = useState('')
  const concerns = job.concerns
  // Several lines (pasted from a message or a list) become one concern each.
  const add = async (value = text) => {
    const lines = splitConcerns(value)
    if (!lines.length) return
    const pos = concerns.reduce((m, c) => Math.max(m, c.position), -1) + 1
    if (await run(() => supabase.from('ro_concerns').insert(lines.map((x, i) => ({ ro_id: job.ro.id, text: x, position: pos + i }))))) setText('')
  }
  const swap = (i, d) => {
    const a = concerns[i]; const b = concerns[i + d]
    if (!b) return
    run(() => Promise.all([
      supabase.from('ro_concerns').update({ position: i + d }).eq('id', a.id),
      supabase.from('ro_concerns').update({ position: i }).eq('id', b.id),
    ]))
  }
  return (
    <section className="card">
      <h2>{t('job.concerns')}</h2>
      <div className="hint" style={{ marginTop: -6, marginBottom: 12 }}>{t('job.concernsHint')}</div>
      {concerns.length === 0 && <div className="muted small" style={{ marginBottom: 10 }}>{t('job.noConcerns')}</div>}
      <div className="lines">
        {concerns.map((c, i) => (
          <div key={c.id} className="line">
            <span className="line-no">{i + 1}</span>
            {editable ? (
              <BlurInput className="input line-grow" value={c.text} aria-label={t('job.concernN', { n: i + 1 })}
                onCommit={(v, reset) => (v.trim() ? run(() => supabase.from('ro_concerns').update({ text: v.trim() }).eq('id', c.id)) : reset())} />
            ) : <span className="line-grow">{c.text}</span>}
            {editable && (
              <span className="rowbtns">
                <button type="button" className="btn ghost sm" disabled={i === 0} onClick={() => swap(i, -1)} aria-label={t('cat.moveUp', { name: i + 1 })}><Icon name="chevronUp" size={14} /></button>
                <button type="button" className="btn ghost sm" disabled={i === concerns.length - 1} onClick={() => swap(i, 1)} aria-label={t('cat.moveDown', { name: i + 1 })}><Icon name="chevronDown" size={14} /></button>
                <button type="button" className="btn ghost sm" onClick={() => run(() => supabase.from('ro_concerns').delete().eq('id', c.id))} aria-label={t('cat.removeRow', { name: i + 1 })}><Icon name="x" size={14} /></button>
              </span>
            )}
          </div>
        ))}
      </div>
      {editable && (
        <div className="row" style={{ gap: 8, marginTop: 10 }}>
          <input className="input" value={text} onChange={(e) => setText(e.target.value)} placeholder={t('job.concernExample')} aria-label={t('job.addConcern')}
            onKeyDown={(e) => e.key === 'Enter' && add()}
            onPaste={(e) => {
              // a one-line box would run pasted lines together: add them as separate concerns instead
              const pasted = e.clipboardData?.getData('text') || ''
              if (!/[\r\n]/.test(pasted.trim())) return
              e.preventDefault()
              add(text.trim() ? `${text}\n${pasted}` : pasted)
            }} />
          <Button onClick={() => add()} loading={busy}>{t('job.add')}</Button>
        </div>
      )}
    </section>
  )
}

// Print: an estimate any time; once invoiced, the invoice (or the estimate again).
function PrintButton({ invoiced, onPrint }) {
  const { t } = useT()
  const pop = usePopover()
  if (!invoiced) return <Button icon="print" onClick={() => onPrint('estimate')}>{t('job.print')}</Button>
  return (
    <div style={{ position: 'relative' }} ref={pop.ref}>
      <Button icon="print" onClick={pop.toggle} aria-expanded={pop.open}>{t('job.print')}</Button>
      {pop.open && (
        <div className="popover" style={{ minWidth: 180 }}>
          <button type="button" className="menuitem" onClick={() => onPrint('invoice')}>{t('pr.invoiceUi')}</button>
          <button type="button" className="menuitem" onClick={() => onPrint('estimate')}>{t('pr.estimateUi')}</button>
        </div>
      )}
    </div>
  )
}

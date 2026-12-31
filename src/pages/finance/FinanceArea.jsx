import React from 'react'
import { Navigate, useLocation, useNavigate } from 'react-router-dom'
import AreaTabs from '../../components/AreaTabs'
import { Page } from '../../components/Layout'
import { Card, Empty, Notice, PageHead } from '../../components/ui'
import { StatementForm } from '../../components/StatementMenu'
import { useAuth } from '../../context/AuthContext'
import { useT } from '../../lib/i18n'
import { errorText } from '../../lib/supabase'
import { tabOf, tabsFor } from '../../lib/nav'
import { useInventoryData } from '../inventory/useInventoryData'
import BillsTab from '../inventory/BillsTab'
import PtBillsTab from '../inventory/PtBillsTab'
import SuppliesTab from '../inventory/SuppliesTab'
import JobLists from '../jobs/JobLists'
import IncentivePage from '../IncentivePage'
import CloseReport from '../reports/CloseReport'
import { ReportSheet } from '../reports/ReportsArea'
import CashBook from './CashBook'

// Keuangan (update 162): everything about money in one area. Each tab is the screen it was, moved here from Pelanggan,
// Inventaris, Laporan, the Dasbor and Insentif, plus the new Buku kas.
export default function FinanceArea() {
  const { t } = useT()
  const auth = useAuth()
  const { pathname } = useLocation()
  const mine = tabsFor('finance', auth)
  const tab = tabOf('finance', pathname)
  const bar = mine.length ? <AreaTabs area="finance" /> : null
  if (!mine.length) return <Page><Card><Empty icon="lock" title={t('m162.noAccess')}>{t('m162.noAccessText')}</Empty></Card></Page>
  if (!tab) return <Navigate to={mine[0].path} replace />
  if (!mine.includes(tab)) return <Page tabs={bar}><Card><Empty icon="lock" title={t('m162.noAccess')}>{t(tab.path === '/finance/cash' ? 'k162.ownerOnly' : 'm162.noAccessText')}</Empty></Card></Page>
  switch (tab.path) {
    case '/finance/cash': return <Page tabs={bar}><CashBook /></Page>
    case '/finance/payments': return <Page tabs={bar}><JobLists tab="payments" /></Page>
    case '/finance/statements': return <Page tabs={bar}><Statements /></Page>
    case '/finance/incentive': return <>{bar}<IncentivePage /></>
    case '/finance/close': return <Page tabs={bar}><ReportSheet name={t('rep.tab.close')}><CloseReport /></ReportSheet></Page>
    default: return <Page tabs={bar}><Bills tab={tab.path} /></Page>
  }
}

// Tagihan PT, Tagihan supplier and Bahan bengkel work from the same purchase data as Part & stok.
function Bills({ tab }) {
  const { t } = useT()
  const navigate = useNavigate()
  const { can } = useAuth()
  const { data, error, reload } = useInventoryData()
  if (!data) return <div className="muted">{error ? errorText(error, t) : t('common.loading')}</div>
  const props = { data, reload, go: (path) => navigate(path), canEdit: can('manage_inventory') && !error, canAdjust: can('adjust_stock'),
    showCost: can('view_costs') || can('pay_supplier_bills'), canPay: can('pay_supplier_bills') && !error }
  return (
    <>
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{t('inv.loadFailed', { error: errorText(error, t) })}</Notice>}
      {tab === '/finance/pt-bills' ? <PtBillsTab {...props} /> : tab === '/finance/supplies' ? <SuppliesTab {...props} /> : <BillsTab {...props} />}
    </>
  )
}

// "Tagihan bulanan": was a button on the Dasbor
function Statements() {
  const { t } = useT()
  return (
    <>
      <PageHead title={t('m162.tab.statements')} sub={t('m162.stSub')} />
      <Card style={{ maxWidth: 560 }}><StatementForm back="/finance/statements" /></Card>
    </>
  )
}

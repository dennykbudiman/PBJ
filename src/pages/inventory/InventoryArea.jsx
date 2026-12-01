import React from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { Page } from '../../components/Layout'
import { Notice, SubTabs } from '../../components/ui'
import { useAuth } from '../../context/AuthContext'
import { useT } from '../../lib/i18n'
import { errorText } from '../../lib/supabase'
import { useInventoryData } from './useInventoryData'
import StockTab from './StockTab'
import StockCard from './StockCard'
import PurchaseOrdersTab from './PurchaseOrdersTab'
import PoPage from './PoPage'
import ReturnsTab from './ReturnsTab'
import CoresTab from './CoresTab'
import BillsTab from './BillsTab'
import PtBillsTab from './PtBillsTab'
import DrumsTab from './DrumsTab'
import SuppliesTab from './SuppliesTab'

export const INVENTORY_TABS = ['stock', 'purchase-orders', 'returns', 'cores', 'bills', 'pt-bills', 'drums', 'supplies']

// /inventory → Stock, /inventory/<tab>, /inventory/purchase-orders/<id>
export function parseInventoryPath(pathname) {
  const parts = pathname.split('/').filter(Boolean).slice(1).map(decodeURIComponent)
  if (!parts.length || !INVENTORY_TABS.includes(parts[0])) return { tab: 'stock', id: null }
  return { tab: parts[0], id: parts[1] || null }
}

export default function InventoryArea() {
  const { t } = useT()
  const navigate = useNavigate()
  const location = useLocation()
  const { can } = useAuth()
  // Supplier money (PO costs, bills, returns and cores) is shown to people who see costs or pay supplier bills (the
  // Cashier); catalog costs only to people who see costs. The database blanks the rest either way.
  const showCost = can('view_costs')
  const showSupplierMoney = showCost || can('pay_supplier_bills')
  const { tab: asked, id } = parseInventoryPath(location.pathname)
  const tabs = INVENTORY_TABS.filter((x) => !['bills', 'pt-bills', 'supplies'].includes(x) || showSupplierMoney)
  const tab = tabs.includes(asked) ? asked : 'stock'
  const { data, error, reload } = useInventoryData()
  const go = (path) => navigate(path)

  const tabBar = <SubTabs tabs={tabs.map((x) => ({ value: x, label: t(`inv.tab.${x}`) }))} active={tab} onChange={(x) => go(`/inventory/${x}`)} />
  if (!data) return <Page tabs={tabBar}><div className="muted">{error ? errorText(error, t) : t('common.loading')}</div></Page>

  // After a partial load failure, changes are paused so nothing is worked out from rows that didn't load.
  const props = { data, reload, go, canEdit: can('manage_inventory') && !error, canAdjust: can('adjust_stock'), showCost: showSupplierMoney,
    canPay: can('pay_supplier_bills') && !error }
  let body
  if (tab === 'purchase-orders') body = id ? <PoPage key={id} id={id} {...props} /> : <PurchaseOrdersTab {...props} />
  else if (tab === 'returns') body = <ReturnsTab {...props} />
  else if (tab === 'cores') body = <CoresTab {...props} />
  else if (tab === 'bills') body = <BillsTab {...props} />
  else if (tab === 'pt-bills') body = <PtBillsTab {...props} />
  else if (tab === 'drums') body = <DrumsTab {...props} />
  else if (tab === 'supplies') body = <SuppliesTab {...props} />
  else body = id ? <StockCard key={id} id={id} /> : <StockTab {...props} showCost={showCost} />

  return (
    <Page tabs={tabBar}>
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{t('inv.loadFailed', { error: errorText(error, t) })}</Notice>}
      {body}
    </Page>
  )
}

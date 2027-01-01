import React from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { Page } from '../../components/Layout'
import { Notice } from '../../components/ui'
import AreaTabs from '../../components/AreaTabs'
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
import DrumsTab from './DrumsTab'
import SuppliesCount from './SuppliesCount'
import SuppliersTab from '../catalog/SuppliersTab'
import { useCatalogData } from '../catalog/useCatalogData'

// Part & stok (162): the bills moved to Keuangan, the suppliers came from Katalog
export const INVENTORY_TABS = ['stock', 'purchase-orders', 'count', 'returns', 'cores', 'drums', 'suppliers']

// /inventory → Stock, /inventory/<tab>, /inventory/purchase-orders/<id>
export function parseInventoryPath(pathname) {
  const parts = pathname.split('/').filter(Boolean).slice(1).map(decodeURIComponent)
  if (!parts.length || !INVENTORY_TABS.includes(parts[0])) return { tab: 'stock', id: null }
  return { tab: parts[0], id: parts[1] || null }
}

export default function InventoryArea() {
  const location = useLocation()
  const { tab, id } = parseInventoryPath(location.pathname)
  if (tab === 'count') return <Page tabs={<AreaTabs area="parts" />}><SuppliesCount /></Page>   // 166: reads its own figures
  return tab === 'suppliers' ? <Suppliers id={id} /> : <Inventory tab={tab} id={id} />
}

// Suppliers are kept with the catalog's data
function Suppliers({ id }) {
  const { t } = useT()
  const navigate = useNavigate()
  const { can } = useAuth()
  const { data, error, reload } = useCatalogData()
  return (
    <Page tabs={<AreaTabs area="parts" />}>
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{t('cat.loadFailed', { error: errorText(error, t) })}</Notice>}
      {!data ? <div className="muted">{t('common.loading')}</div>
        : <SuppliersTab tab="suppliers" data={data} id={id} canEdit={can('edit_catalog') && !error} showCost={can('view_costs')} canAdjust={can('adjust_stock')} reload={reload} go={(path) => navigate(path)} />}
    </Page>
  )
}

function Inventory({ tab, id }) {
  const { t } = useT()
  const navigate = useNavigate()
  const { can } = useAuth()
  // Supplier money (PO costs, bills, returns and cores) is shown to people who see costs or pay supplier bills (the
  // Cashier); catalog costs only to people who see costs. The database blanks the rest either way.
  const showCost = can('view_costs')
  const showSupplierMoney = showCost || can('pay_supplier_bills')
  const { data, error, reload } = useInventoryData()
  const go = (path) => navigate(path)

  const tabBar = <AreaTabs area="parts" />
  if (!data) return <Page tabs={tabBar}><div className="muted">{error ? errorText(error, t) : t('common.loading')}</div></Page>

  // After a partial load failure, changes are paused so nothing is worked out from rows that didn't load.
  const props = { data, reload, go, canEdit: can('manage_inventory') && !error, canAdjust: can('adjust_stock'), showCost: showSupplierMoney,
    canPay: can('pay_supplier_bills') && !error }
  let body
  if (tab === 'purchase-orders') body = id ? <PoPage key={id} id={id} {...props} /> : <PurchaseOrdersTab {...props} />
  else if (tab === 'returns') body = <ReturnsTab {...props} />
  else if (tab === 'cores') body = <CoresTab {...props} />
  else if (tab === 'drums') body = <DrumsTab {...props} />
  else body = id ? <StockCard key={id} id={id} /> : <StockTab {...props} showCost={showCost} />

  return (
    <Page tabs={tabBar}>
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{t('inv.loadFailed', { error: errorText(error, t) })}</Notice>}
      {body}
    </Page>
  )
}

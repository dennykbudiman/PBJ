import React from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { Page } from '../../components/Layout'
import { Notice, SubTabs } from '../../components/ui'
import { useAuth } from '../../context/AuthContext'
import { useT } from '../../lib/i18n'
import { errorText } from '../../lib/supabase'
import { useCatalogData } from './useCatalogData'
import ItemsTab from './ItemsTab'
import TemplatesTab from './TemplatesTab'
import DiscountsTab from './DiscountsTab'
import InspectionsTab from './InspectionsTab'
import ChecklistsTab from './ChecklistsTab'
import CategoriesTab from './CategoriesTab'
import PartWordsTab from './PartWordsTab'

// 162: the everyday lists have a tab each; the ones that are set up once (kategori, nama part, daftar periksa) share "Data master".
// The suppliers are under Part & stok.
export const CATALOG_TABS = ['parts', 'labor', 'bundles', 'flat-rate', 'fees', 'discounts', 'inspections', 'categories', 'names', 'checklists']
const MASTER = ['categories', 'names', 'checklists']

// /catalog → Parts, /catalog/<tab>, /catalog/<tab>/<id>, /catalog/<tab>/new
export function parseCatalogPath(pathname) {
  const parts = pathname.split('/').filter(Boolean).slice(1).map(decodeURIComponent)
  if (!parts.length || !CATALOG_TABS.includes(parts[0])) return { tab: 'parts', id: null }
  return { tab: parts[0], id: parts[1] || null }
}

export default function CatalogArea() {
  const { t } = useT()
  const navigate = useNavigate()
  const location = useLocation()
  const { can } = useAuth()
  const canEdit = can('edit_catalog')
  const { tab, id } = parseCatalogPath(location.pathname)
  const { data, error, reload } = useCatalogData()
  const go = (path) => navigate(path)

  const master = MASTER.includes(tab)
  const tabs = <SubTabs tabs={[...CATALOG_TABS.filter((x) => !MASTER.includes(x)).map((x) => ({ value: x, label: t(`cat.tab.${x}`) })), { value: 'master', label: t('m162.tab.master') }]}
    active={master ? 'master' : tab} onChange={(x) => go(`/catalog/${x === 'master' ? MASTER[0] : x}`)} />
  if (!data) return <Page tabs={tabs}><div className="muted">{t('common.loading')}</div></Page>

  // After a partial load failure, editing is paused so child lists aren't saved over rows that didn't load.
  const props = { tab, data, id, canEdit: canEdit && !error, showCost: can('view_costs'), canAdjust: can('adjust_stock'), reload, go }
  let body
  if (['labor', 'parts', 'fees'].includes(tab)) body = <ItemsTab key={tab} {...props} />
  else if (tab === 'flat-rate' || tab === 'bundles') body = <TemplatesTab key={tab} {...props} />
  else if (tab === 'discounts') body = <DiscountsTab {...props} />
  else if (tab === 'inspections') body = <InspectionsTab {...props} />
  else if (tab === 'checklists') body = <ChecklistsTab {...props} />
  else if (tab === 'categories') body = <CategoriesTab {...props} />
  else body = <PartWordsTab />

  return (
    <Page tabs={tabs}>
      {error && <Notice kind="err" style={{ marginBottom: 12 }}>{t('cat.loadFailed', { error: errorText(error, t) })}</Notice>}
      {master && (
        <div className="seg" role="group" aria-label={t('m162.tab.master')} style={{ marginBottom: 14 }}>
          {MASTER.map((x) => <button key={x} type="button" className={`seg-btn ${tab === x ? 'on' : ''}`} aria-pressed={tab === x} onClick={() => go(`/catalog/${x}`)}>{t(`cat.tab.${x}`)}</button>)}
        </div>
      )}
      {body}
    </Page>
  )
}

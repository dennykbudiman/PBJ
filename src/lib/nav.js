// The app's menu (update 162; the menu review of 16 Dec 2026, stage 2): seven areas by kind of work instead of nine by
// kind of data. One place says which tabs each area has, who sees them, and where a screen that moved to another area
// now lives. A screen that stayed in its area kept its address (/customers, /customers/vehicles, /inventory/stock …);
// records keep theirs too (/jobs/<id>, /inventory/purchase-orders/<id>).
//
// A tab: path, the text key of its label, and optionally who sees it (`when`, given useAuth()). A person sees an area
// when they see at least one of its tabs. `drop`: what the list under the menu item shows, where that isn't the tabs.

const ownerAdmin = (a) => a.roleName === 'Owner' || a.roleName === 'Admin'
const supplierMoney = (a) => a.can('view_costs') || a.can('pay_supplier_bills')
const seesPayments = (a) => a.can('view_reports') || a.can('record_payments')

export const AREAS = [
  { key: 'dashboard', label: 'nav.dashboard', icon: 'layout-dashboard', tabs: [
    { path: '/', key: 'm162.tab.overview' },
    { path: '/today', key: 'nav.today' },
  ] },
  { key: 'work', label: 'nav.jobs', icon: 'wrench', tabs: [
    { path: '/work/board', key: 'm162.tab.board' },
    { path: '/work/calendar', key: 'nav.calendar' },
    { path: '/work/repair-orders', key: 'cust.area.repair-orders' },
    { path: '/work/invoices', key: 'cust.area.invoices' },
    { path: '/work/deferred', key: 'cust.area.deferred' },
    { path: '/work/km-check', key: 'm162.tab.km', when: (a) => a.can('edit_jobs') },
  ], also: ['/work', '/jobs'] },
  { key: 'fleet', label: 'm162.fleet', icon: 'truck', tabs: [
    { path: '/customers', key: 'm162.tab.companies' },
    { path: '/customers/vehicles', key: 'cust.area.vehicles' },
    { path: '/customers/call', key: 'm162.tab.call' },
  ], also: ['/vehicles'] },
  { key: 'parts', label: 'm162.parts', icon: 'packages', tabs: [
    { path: '/inventory/stock', key: 'inv.tab.stock' },
    { path: '/inventory/purchase-orders', key: 'inv.tab.purchase-orders' },
    { path: '/inventory/count', key: 'm166.tab', when: (a) => a.can('manage_inventory') },
    { path: '/inventory/returns', key: 'inv.tab.returns' },
    { path: '/inventory/cores', key: 'inv.tab.cores' },
    { path: '/inventory/drums', key: 'inv.tab.drums' },
    { path: '/inventory/suppliers', key: 'cat.tab.suppliers' },
  ], also: ['/inventory'] },
  { key: 'finance', label: 'm162.finance', icon: 'wallet', tabs: [
    { path: '/finance/cash', key: 'm162.tab.cash', when: (a) => a.isOwner },
    { path: '/finance/pt-bills', key: 'inv.tab.pt-bills', when: supplierMoney },
    { path: '/finance/supplier-bills', key: 'inv.tab.bills', when: supplierMoney },
    { path: '/finance/statements', key: 'm162.tab.statements', when: ownerAdmin },
    { path: '/finance/supplies', key: 'inv.tab.supplies', when: supplierMoney },
    { path: '/finance/payments', key: 'cust.area.payments', when: seesPayments },
    { path: '/finance/incentive', key: 'nav.incentive', when: ownerAdmin },
    { path: '/finance/close', key: 'rep.tab.close', when: ownerAdmin },
  ], also: ['/finance'] },
  { key: 'reports', label: 'nav.reports', icon: 'chart-bar', tabs: [{ path: '/reports', key: 'nav.reports', when: (a) => a.can('view_reports') }] },
  { key: 'catalog', label: 'nav.catalog', icon: 'book', tabs: [{ path: '/catalog', key: 'nav.catalog' }],
    drop: ['parts', 'labor', 'bundles', 'flat-rate', 'fees', 'discounts', 'inspections', 'categories', 'names', 'checklists'].map((x) => ({ path: `/catalog/${x}`, key: `cat.tab.${x}` })) },
]

export const tabsFor = (area, auth) => (AREAS.find((x) => x.key === area)?.tabs || []).filter((x) => !x.when || x.when(auth))
export const areasFor = (auth) => AREAS.map((x) => ({ ...x, tabs: x.tabs.filter((y) => !y.when || y.when(auth)) })).filter((x) => x.tabs.length)

const under = (pathname, base) => (base === '/' ? pathname === '/' : pathname === base || pathname.startsWith(`${base}/`))

// Which area an address belongs to, and which tab of it (the longest one that fits)
export function areaOf(pathname) {
  return AREAS.find((x) => x.tabs.some((y) => under(pathname, y.path)) || (x.also || []).some((p) => under(pathname, p))) || null
}
export function tabOf(area, pathname) {
  const fits = (AREAS.find((x) => x.key === area)?.tabs || []).filter((y) => under(pathname, y.path))
  return fits.sort((a, b) => b.path.length - a.path.length)[0] || null
}

// Screens that moved to another area: the old address leads to the new one, with whatever follows it (an id, ?month=…),
// so bookmarks, notifications and links in old messages keep working. Staff only: a Fleet manager's menu didn't change.
export const MOVED = [
  ['/board', '/work/board'],
  ['/calendar', '/work/calendar'],
  ['/km-check', '/work/km-check'],
  ['/customers/repair-orders', '/work/repair-orders'],
  ['/customers/invoices', '/work/invoices'],
  ['/customers/deferred', '/work/deferred'],
  ['/customers/payments', '/finance/payments'],
  ['/customers/service-due', '/customers/call'],
  ['/inventory/pt-bills', '/finance/pt-bills'],
  ['/inventory/bills', '/finance/supplier-bills'],
  ['/inventory/supplies', '/finance/supplies'],
  ['/catalog/suppliers', '/inventory/suppliers'],
  ['/insentif', '/finance/incentive'],
  ['/reports/close', '/finance/close'],
]
export function movedTo(pathname) {
  const hit = MOVED.find(([from]) => under(pathname, from))
  return hit ? hit[1] + pathname.slice(hit[0].length) : null
}

// The list of open jobs, for "back to the list" on pages staff and Fleet managers share
export const jobListPath = (isFleet) => (isFleet ? '/customers/repair-orders' : '/work/repair-orders')

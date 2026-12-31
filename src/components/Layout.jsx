import React, { useEffect, useRef, useState } from 'react'
import { Link, NavLink, Outlet, useLocation, useNavigate } from 'react-router-dom'
import Icon from './Icon'
import TanyaClaude from './TanyaClaude'
import NotificationBell from './NotificationBell'
import ProfileModal from './ProfileModal'
import { usePopover } from './ui'
import { useAuth } from '../context/AuthContext'
import { useShop } from '../context/ShopContext'
import { useT } from '../lib/i18n'
import { initials } from '../lib/format'
import { setRouteTitle } from '../lib/branding'
import { areaOf, areasFor, tabOf } from '../lib/nav'

// The "+" quick-create menu. Each entry switches on as its screen is built.
const CREATE = [
  { key: 'create.job', icon: 'wrench', to: '/jobs/new', perm: 'edit_jobs' },
  { key: 'create.customer', icon: 'users', to: '/customers?new=1', perm: 'edit_customers' },
  { key: 'create.vehicle', icon: 'car', to: '/customers/vehicles?new=1', perm: 'edit_customers' },
  { key: 'create.part', icon: 'book', to: '/catalog/parts/new', perm: 'edit_catalog' },
  { key: 'create.appointment', icon: 'calendar', to: '/work/calendar?new=1', perm: 'edit_jobs' },
  { key: 'create.po', icon: 'packages', to: '/inventory/purchase-orders?new=1', perm: 'manage_inventory' },
]

function Brand() {
  const { shopName, logoUrl } = useShop()
  return (
    <Link to="/" className="brand" title={shopName}>
      <span className="brand-mark">{logoUrl ? <img src={logoUrl} alt="" /> : initials(shopName)}</span>
      <span className="brand-name">{shopName}</span>
    </Link>
  )
}

function SearchBox() {
  const { t } = useT()
  const navigate = useNavigate()
  const [q, setQ] = useState('')
  return (
    <form className="topsearch" role="search" onSubmit={(e) => { e.preventDefault(); navigate(`/search?q=${encodeURIComponent(q.trim())}`) }}>
      <Icon name="search" size={14} color="var(--muted)" />
      <input value={q} onChange={(e) => setQ(e.target.value)} placeholder={t('nav.search')} aria-label={t('nav.search')} />
    </form>
  )
}

function CreateMenu() {
  const { t } = useT()
  const { can } = useAuth()
  const navigate = useNavigate()
  const pop = usePopover()
  // Nothing to create for this role (Cashier, Technician, Viewer): no "+" at all.
  if (!CREATE.some((c) => c.to && can(c.perm))) return null
  return (
    <div className="popwrap" ref={pop.ref}>
      <button className="plusbtn" onClick={pop.toggle} aria-label={t('create.title')} title={t('create.title')}>
        <Icon name="plus" size={16} stroke={2.6} />
      </button>
      {pop.open && (
        <div className="popover">
          <div className="menuhead small muted" style={{ fontWeight: 700 }}>{t('create.title')}</div>
          {CREATE.map((c) => {
            const ready = Boolean(c.to)
            const allowed = ready && can(c.perm)
            return (
              <button key={c.key} className="menuitem" disabled={!allowed}
                onClick={() => { pop.setOpen(false); navigate(c.to) }}
                title={ready && !allowed ? t('err.permission') : undefined}>
                <Icon name={c.icon} size={16} />
                {t(c.key)}
                {!ready && <span className="soon">{t('common.soon')}</span>}
              </button>
            )
          })}
        </div>
      )}
    </div>
  )
}

function LangToggle() {
  const { lang, setLang, t } = useT()
  return (
    <div className="langtoggle" role="group" aria-label={t('nav.language')}>
      <button className={lang === 'en' ? 'on' : ''} onClick={() => setLang('en')}>EN</button>
      <button className={lang === 'id' ? 'on' : ''} onClick={() => setLang('id')}>ID</button>
    </div>
  )
}

function UserMenu() {
  const { t } = useT()
  const { profile, roleName, signOut } = useAuth()
  const pop = usePopover()
  const [editing, setEditing] = useState(false)
  return (
    <div className="popwrap" ref={pop.ref}>
      <button className="avatarbtn" onClick={pop.toggle} aria-label={t('nav.account')} title={profile?.name}>
        {initials(profile?.name)}
      </button>
      {pop.open && (
        <div className="popover">
          <div className="menuhead">
            <div style={{ fontWeight: 800 }}>{profile?.name}</div>
            <div className="muted small">@{profile?.username || '—'} · {roleName ? t(`role.${roleName}`) : ''}</div>
          </div>
          <button className="menuitem" onClick={() => { pop.setOpen(false); setEditing(true) }}>
            <Icon name="user" size={16} />{t('profile.title')}
          </button>
          <div className="menusep" />
          <button className="menuitem" onClick={() => signOut()}>
            <Icon name="logout" size={16} />{t('auth.signOut')}
          </button>
        </div>
      )}
      <ProfileModal open={editing} onClose={() => setEditing(false)} />
    </div>
  )
}

// A Fleet manager sees its own fleet only: the dashboard and its companies (vehicles, work orders, invoices).
const FLEET_NAV = [
  { to: '/', key: 'nav.dashboard', icon: 'layout-dashboard', end: true },
  { to: '/customers', key: 'nav.myFleet', icon: 'users' },
]

// With a mouse, resting on a menu item lists its tabs, so Kalender or Hari ini is still one click from anywhere, as when
// they were in the top bar themselves. By touch or keyboard the item opens its area and the tabs are right under it.
function NavItem({ tabs, children }) {
  const { t } = useT()
  const [at, setAt] = useState(null) // where the list hangs (fixed, as the bar itself scrolls sideways)
  const timer = useRef(null)
  useEffect(() => () => clearTimeout(timer.current), [])
  const close = () => { clearTimeout(timer.current); setAt(null) }
  function enter(e) {
    if (!tabs || e.pointerType !== 'mouse') return
    const box = e.currentTarget.getBoundingClientRect()
    clearTimeout(timer.current)
    timer.current = setTimeout(() => setAt({ left: Math.round(box.left), top: Math.round(box.bottom) }), 120)
  }
  return (
    <div className="navitem" onPointerEnter={enter} onPointerLeave={close} onClick={close}>
      {children}
      {at && (
        <div className="navdrop" style={at}>
          <div className="navdrop-list">{tabs.map((x) => <Link key={x.path} to={x.path} tabIndex={-1}>{t(x.key)}</Link>)}</div>
        </div>
      )}
    </div>
  )
}

// The tab title for list pages, from the address: "Part & stok – Purchase order". Pages showing one record (a job,
// vehicle, company, purchase order) set their own, more specific title (usePageTitle).
const AREA_TABS = { customers: 'cust.area', catalog: 'cat.tab', reports: 'rep.tab' }
export function routeTitleFor(pathname, t, isFleet) {
  const [first, sub] = pathname.split('/').filter(Boolean)
  if (first === 'search') return t('title.search')
  if (first === 'settings') return t('nav.settings')
  if (first === 'jobs') return sub === 'new' ? t('title.newJob') : t('nav.jobs')
  const area = areaOf(pathname)
  if (!area) return ''
  const main = t(isFleet && first === 'customers' ? 'nav.myFleet' : area.label)
  // a Fleet manager's own tabs, the catalog's and the reports' come from their pages; the rest from the menu
  const inner = isFleet || first === 'catalog' || first === 'reports' ? AREA_TABS[first] && sub && `${AREA_TABS[first]}.${sub}` : null
  const tab = inner ? null : tabOf(area.key, pathname)
  const label = inner ? (t(inner) === inner ? '' : t(inner)) : tab && tab !== area.tabs[0] && area.tabs.length > 1 && !isFleet ? t(tab.key) : ''
  return label ? `${main} – ${label}` : main
}

export default function Layout() {
  const { t } = useT()
  const auth = useAuth()
  const { isFleet } = auth
  const { pathname } = useLocation()
  useEffect(() => { setRouteTitle(routeTitleFor(pathname, t, isFleet)) }, [pathname, t, isFleet])
  useEffect(() => () => setRouteTitle(''), []) // signed out: the sign-in page shows just the shop name
  // an area opens on the first of its tabs this person sees; it stays lit on every address of the area (a job, a PO …)
  const here = areaOf(pathname)?.key
  const nav = isFleet ? FLEET_NAV : areasFor(auth).map((a) => ({ to: a.tabs[0].path, key: a.label, icon: a.icon, on: a.key === here, tabs: a.drop || (a.tabs.length > 1 ? a.tabs : null) }))
  // On a narrow screen the menu scrolls sideways: keep the current area in view.
  const navRef = useRef(null)
  useEffect(() => {
    const box = navRef.current
    const el = box?.querySelector('.navlink.active')
    if (el && box.scrollWidth > box.clientWidth) box.scrollLeft = Math.max(0, el.offsetLeft - box.offsetLeft - (box.clientWidth - el.offsetWidth) / 2)
  }, [here, nav.length])
  return (
    <div className="app">
      <header className="topnav">
        <Brand />
        <nav className="mainnav" aria-label={t('nav.main')} ref={navRef}>
          {nav.map((n) => (
            <NavItem key={n.key} tabs={n.tabs}>
            <NavLink to={n.to} end={n.end} aria-current={n.on ? 'page' : undefined} className={({ isActive }) => `navlink ${(n.on ?? isActive) ? 'active' : ''}`}>
              <Icon name={n.icon} size={19} color="#fff" stroke={1.9} />
              {t(n.key)}
            </NavLink>
            </NavItem>
          ))}
        </nav>
        <div className="topright">
          <SearchBox />
          <NavLink to="/search" className="iconbtn mobile-only" aria-label={t('nav.search')} title={t('nav.search')}>
            <Icon name="search" size={20} color="#fff" />
          </NavLink>
          <CreateMenu />
          <TanyaClaude />
          {!isFleet && (
            <NavLink to="/settings" className="iconbtn" aria-label={t('nav.settings')} title={t('nav.settings')}>
              <Icon name="gear" size={20} color="#fff" />
            </NavLink>
          )}
          {!isFleet && <NotificationBell />}
          <LangToggle />
          <UserMenu />
        </div>
      </header>
      <Outlet />
    </div>
  )
}

// Standard page body with padding; pages with sub-tabs render the tabs above it.
export function Page({ children, tabs }) {
  return (
    <>
      {tabs}
      <main className="content">{children}</main>
    </>
  )
}

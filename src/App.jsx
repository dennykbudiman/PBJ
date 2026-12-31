import React from 'react'
import { Navigate, Route, Routes, useLocation } from 'react-router-dom'
import Layout from './components/Layout'
import { FullPageSpinner } from './components/ui'
import { useAuth } from './context/AuthContext'
import Login from './pages/Login'
import SetPassword from './pages/SetPassword'
import OffHours from './pages/OffHours'
import AccountPending from './pages/AccountPending'
import ConnectionProblem from './pages/ConnectionProblem'
import { NotFound } from './pages/ComingSoon'
import Dashboard from './pages/Dashboard'
import ReportsArea from './pages/reports/ReportsArea'
import Settings from './pages/settings/Settings'
import CustomersArea from './pages/customers/CustomersArea'
import SearchPage from './pages/SearchPage'
import CatalogArea from './pages/catalog/CatalogArea'
import JobsArea from './pages/jobs/JobsArea'
import PrintJob from './pages/print/PrintJob'
import TodayPage from './pages/TodayPage'
import WorkArea from './pages/WorkArea'
import FinanceArea from './pages/finance/FinanceArea'
import AreaTabs from './components/AreaTabs'
import { movedTo } from './lib/nav'
import InventoryArea from './pages/inventory/InventoryArea'
import PrintPo from './pages/print/PrintPo'
import PrintHistory from './pages/print/PrintHistory'
import PrintDrums from './pages/print/PrintDrums'
import PrintTalangan from './pages/print/PrintTalangan'
import PrintRekap from './pages/print/PrintRekap'
import PrintStatement from './pages/print/PrintStatement'
import FleetDashboard from './pages/FleetDashboard'
import NotaPhone from './pages/NotaPhone'
import KmPhone from './pages/KmPhone'
import PrintKmQr from './pages/print/PrintKmQr'

// Old-style links (/vehicles/<id>, e.g. from notifications) open the vehicle under Customers.
function VehiclesRedirect() {
  const rest = useLocation().pathname.replace(/^\/vehicles/, '')
  return <Navigate to={`/customers/vehicles${rest}`} replace />
}

// Screens that moved to another part of the menu (update 162): the old address, with what follows it, opens the new one.
function Moved({ children }) {
  const { pathname, search, hash } = useLocation()
  const to = movedTo(pathname)
  return to ? <Navigate to={`${to}${search}${hash}`} replace /> : children
}

export default function App() {
  const { session, loading, needsPasswordSetup, isStaff, isFleet, offHours, connError } = useAuth()
  // item 62: the phone page behind the nota QR needs no sign-in (the token in its address is the check)
  if (window.location.pathname.startsWith('/n/')) return <NotaPhone />
  // 158: the page behind the QR in each truck's cab (the token in its address is the check)
  if (window.location.pathname.startsWith('/k/')) return <KmPhone />

  if (loading) return <FullPageSpinner />
  if (!session) return <Login />
  if (connError) return <ConnectionProblem />
  if (needsPasswordSetup) return <SetPassword />
  if (offHours) return <OffHours />
  if (isFleet) return <FleetRoutes />
  if (!isStaff) return <AccountPending />

  const tabs = <AreaTabs area="dashboard" />
  return (
    <Moved>
    <Routes>
      <Route path="print/po/*" element={<PrintPo />} />
      <Route path="print/history" element={<PrintHistory />} />
      <Route path="print/drums" element={<PrintDrums />} />
      <Route path="print/talangan/*" element={<PrintTalangan />} />
      <Route path="print/rekap" element={<PrintRekap />} />
      <Route path="print/km-qr" element={<PrintKmQr />} />
      <Route path="print/statement" element={<PrintStatement />} />
      <Route path="print/*" element={<PrintJob />} />
      <Route element={<Layout />}>
        <Route index element={<>{tabs}<Dashboard /></>} />
        <Route path="today" element={<>{tabs}<TodayPage /></>} />
        <Route path="work/*" element={<WorkArea />} />
        <Route path="customers/*" element={<CustomersArea />} />
        <Route path="vehicles/*" element={<VehiclesRedirect />} />
        <Route path="catalog/*" element={<CatalogArea />} />
        <Route path="jobs/*" element={<JobsArea />} />
        <Route path="inventory/*" element={<InventoryArea />} />
        <Route path="reports/*" element={<ReportsArea />} />
        <Route path="search" element={<SearchPage />} />
        <Route path="finance/*" element={<FinanceArea />} />
        <Route path="settings" element={<Settings />} />
        <Route path="set-password" element={<Navigate to="/" replace />} />
        <Route path="*" element={<NotFound />} />
      </Route>
    </Routes>
    </Moved>
  )
}

// A customer's fleet manager: their companies, vehicles, work orders and invoices, read-only, plus approving waiting
// work on the job page. Everything else of the shop (board, calendar, catalog, stock, reports, settings) isn't there.
function FleetRoutes() {
  return (
    <Routes>
      <Route path="print/history" element={<PrintHistory />} />
      <Route path="print/rekap" element={<PrintRekap />} />
      <Route path="print/statement" element={<PrintStatement />} />
      <Route path="print/po/*" element={<Navigate to="/" replace />} />
      <Route path="print/*" element={<PrintJob />} />
      <Route element={<Layout />}>
        <Route index element={<FleetDashboard />} />
        <Route path="customers/*" element={<CustomersArea />} />
        <Route path="vehicles/*" element={<VehiclesRedirect />} />
        <Route path="jobs/*" element={<JobsArea />} />
        <Route path="search" element={<SearchPage />} />
        <Route path="set-password" element={<Navigate to="/" replace />} />
        <Route path="*" element={<Navigate to="/" replace />} />
      </Route>
    </Routes>
  )
}

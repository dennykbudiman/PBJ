import React from 'react'
import { Navigate, Route, Routes } from 'react-router-dom'
import AreaTabs from '../components/AreaTabs'
import { Page } from '../components/Layout'
import BoardPage from './board/BoardPage'
import CalendarPage from './calendar/CalendarPage'
import JobLists from './jobs/JobLists'
import KmCheck from './KmCheck'

// Pekerjaan (update 162): the board, the calendar and every list of jobs in one area. A job itself stays at /jobs/<id>.
export default function WorkArea() {
  return (
    <>
      <AreaTabs area="work" />
      <Routes>
        <Route path="board" element={<BoardPage />} />
        <Route path="calendar" element={<CalendarPage />} />
        <Route path="repair-orders" element={<Page><JobLists tab="repair-orders" /></Page>} />
        <Route path="invoices" element={<Page><JobLists tab="invoices" /></Page>} />
        <Route path="deferred" element={<Page><JobLists tab="deferred" /></Page>} />
        <Route path="km-check" element={<KmCheck />} />
        <Route path="*" element={<Navigate to="/work/board" replace />} />
      </Routes>
    </>
  )
}

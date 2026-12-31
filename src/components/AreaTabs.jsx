import React from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { SubTabs } from './ui'
import { useAuth } from '../context/AuthContext'
import { useT } from '../lib/i18n'
import { tabOf, tabsFor } from '../lib/nav'

// The row of tabs under the top bar for one area of the menu (update 162); only the tabs this person may open.
export default function AreaTabs({ area }) {
  const { t } = useT()
  const auth = useAuth()
  const navigate = useNavigate()
  const { pathname } = useLocation()
  const tabs = tabsFor(area, auth)
  return <SubTabs tabs={tabs.map((x) => ({ value: x.path, label: t(x.key) }))} active={tabOf(area, pathname)?.path} onChange={(p) => navigate(p)} />
}

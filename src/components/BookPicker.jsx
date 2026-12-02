import React, { useMemo, useState } from 'react'
import { Button, Modal } from './ui'
import { useT } from '../lib/i18n'
import { nameKey } from '../lib/books'

// The key a book is chosen by (153): a PT's own drum without a book and its lines without a book are one choice
export const selKey = (payer, book) => `${nameKey(payer)}|${nameKey(book) || nameKey(payer)}`
// a whole PT ticked: kept as "payer|*", so a book it gets in another month is in too (153, review)
export const ptKey = (payer) => `${nameKey(payer)}|*`
// is a PT · book in the choice (null = all)
export const inChoice = (sel, payer, book) => !sel || sel.has(selKey(payer, book)) || sel.has(ptKey(payer))

// Choose the books to show and print (153): per PT a tick for all its books, and each book on its own
export default function BookPicker({ options, isOn, onClose, onPick }) {
  const { t } = useT()
  // a choice made in another month: only this month's books count (a book missing here stays out of the count)
  const [on, setOn] = useState(() => new Set(options.filter(isOn).map((o) => o.key)))
  const byPayer = useMemo(() => {
    const m = new Map()
    for (const o of options) {
      const k = nameKey(o.payer)
      if (!m.has(k)) m.set(k, { payer: o.payer, books: [] })
      m.get(k).books.push(o)
    }
    return [...m.values()].sort((a, b) => a.payer.localeCompare(b.payer))
  }, [options])
  const flip = (keys, v) => setOn((s) => { const n = new Set(s); for (const k of keys) { if (v) n.add(k); else n.delete(k) } return n })
  // a PT with all its books ticked is kept as the whole PT; otherwise the books one by one
  const apply = () => {
    if (on.size === options.length) return onPick(null)
    const out = new Set()
    for (const g of byPayer) {
      if (g.books.every((b) => on.has(b.key))) out.add(ptKey(g.payer))
      else for (const b of g.books) if (on.has(b.key)) out.add(b.key)
    }
    onPick(out)
  }
  return (
    <Modal open title={t('u153.pickTitle')} onClose={onClose}
      footer={<><Button onClick={onClose}>{t('common.cancel')}</Button><Button variant="primary" disabled={on.size === 0} onClick={apply}>{t('u153.show', { n: on.size })}</Button></>}>
      <div className="row" style={{ gap: 10, marginBottom: 10 }}>
        <button type="button" className="linkbtn small" onClick={() => setOn(new Set(options.map((o) => o.key)))}>{t('u153.all')}</button>
        <button type="button" className="linkbtn small" onClick={() => setOn(new Set())}>{t('u153.none')}</button>
      </div>
      {byPayer.map((g) => {
        const keys = g.books.map((b) => b.key)
        const n = keys.filter((k) => on.has(k)).length
        return (
          <div key={g.payer} style={{ marginBottom: 10 }}>
            <label className="row" style={{ gap: 6, fontWeight: 700 }}>
              <input type="checkbox" checked={n === keys.length} ref={(el) => { if (el) el.indeterminate = n > 0 && n < keys.length }}
                onChange={(e) => flip(keys, e.target.checked)} />{g.payer || '—'}
            </label>
            {g.books.length > 1 || nameKey(g.books[0].book) !== nameKey(g.payer) ? g.books.map((b) => (
              <label key={b.key} className="row small" style={{ gap: 6, marginLeft: 22 }}>
                <input type="checkbox" checked={on.has(b.key)} onChange={(e) => flip([b.key], e.target.checked)} />{b.book || t('u143.noBook')}
              </label>
            )) : null}
          </div>
        )
      })}
      <div className="hint">{t('u153.pickHint')}</div>
    </Modal>
  )
}

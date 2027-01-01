import React, { useEffect, useState } from 'react'
import Icon from './Icon'
import PhotoViewer from './PhotoViewer'
import { PhotoTaken } from './KmReadings'
import { supabase } from '../lib/supabase'
import { notaUrl } from '../lib/nota'
import { useT } from '../lib/i18n'

// Item 62: a nota's pages as small pictures; a click shows the page large, with zoom (164; a PDF opens in a new tab).
export function NotaThumb({ page, size = 96, onRemove }) {
  const { t } = useT()
  const [url, setUrl] = useState(null)
  const [big, setBig] = useState(false)
  const [taken, setTaken] = useState(undefined)   // 164: when a nota photo was taken; asked for when it is opened
  useEffect(() => {
    let live = true
    notaUrl(page.path).then((u) => { if (live) setUrl(u) })
    return () => { live = false }
  }, [page.path])
  const pdf = page.mime === 'application/pdf'
  const open = (e) => {
    e.stopPropagation()
    if (pdf) { if (url) window.open(url, '_blank', 'noopener'); return }
    setBig(true)
    if (taken === undefined && /^notas\//.test(page.path)) {
      supabase.from('po_nota_pages').select('taken_at').eq('path', page.path).maybeSingle().then(({ data }) => { if (data) setTaken(data.taken_at) })
    }
  }
  return (
    <div className="nota-thumb" style={{ width: size, height: Math.round(size * 1.33) }}>
      <button type="button" className="nota-thumb-btn" onClick={open} aria-label={t('u62.openPage')}>
        {pdf ? <span className="nota-pdf"><Icon name="paperclip" size={22} />PDF</span>
          : url ? <img src={url} alt="" loading="lazy" /> : <span className="muted small">…</span>}
      </button>
      {page.via === 'phone' && <span className="nota-thumb-tag">{t('u62.fromPhone')}</span>}
      {onRemove && <button type="button" className="nota-thumb-x" onClick={() => onRemove(page)} aria-label={t('u62.removePage')} title={t('u62.removePage')}>×</button>}
      {big && (
        <PhotoViewer t={t} url={url} title={page.name || t('u62.page')} onClose={() => setBig(false)}
          caption={taken !== undefined ? <PhotoTaken at={taken} /> : null} />
      )}
    </div>
  )
}

export default function NotaPages({ pages, size, onRemove, children }) {
  return (
    <div className="nota-pages">
      {(pages || []).map((p) => <NotaThumb key={p.id || p.path} page={p} size={size} onRemove={onRemove} />)}
      {children}
    </div>
  )
}

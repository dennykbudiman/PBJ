import React, { useEffect, useState } from 'react'
import { Modal } from './ui'
import Icon from './Icon'
import { notaUrl } from '../lib/nota'
import { useT } from '../lib/i18n'

// Item 62: a nota's pages as small pictures; a click shows the page large (a PDF opens in a new tab).
export function NotaThumb({ page, size = 96, onRemove }) {
  const { t } = useT()
  const [url, setUrl] = useState(null)
  const [big, setBig] = useState(false)
  useEffect(() => {
    let live = true
    notaUrl(page.path).then((u) => { if (live) setUrl(u) })
    return () => { live = false }
  }, [page.path])
  const pdf = page.mime === 'application/pdf'
  const open = () => { if (pdf) { if (url) window.open(url, '_blank', 'noopener') } else setBig(true) }
  return (
    <div className="nota-thumb" style={{ width: size, height: Math.round(size * 1.33) }}>
      <button type="button" className="nota-thumb-btn" onClick={open} aria-label={t('u62.openPage')}>
        {pdf ? <span className="nota-pdf"><Icon name="paperclip" size={22} />PDF</span>
          : url ? <img src={url} alt="" loading="lazy" /> : <span className="muted small">…</span>}
      </button>
      {page.via === 'phone' && <span className="nota-thumb-tag">{t('u62.fromPhone')}</span>}
      {onRemove && <button type="button" className="nota-thumb-x" onClick={() => onRemove(page)} aria-label={t('u62.removePage')} title={t('u62.removePage')}>×</button>}
      {big && (
        <Modal open wide title={t('u62.page')} onClose={() => setBig(false)}>
          <div style={{ textAlign: 'center' }}>{url && <img src={url} alt="" style={{ maxWidth: '100%', maxHeight: '75vh' }} />}</div>
        </Modal>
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

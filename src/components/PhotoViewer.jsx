import React, { useCallback, useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { useEscape } from './ui'
import Icon from './Icon'

// 164: every picture opened in the app opens here, over the whole screen, and can be enlarged: two fingers, a double
// tap, the mouse wheel, or + and −; then dragged around. Works with no sign-in too (t comes from the caller).
const MAX = 8
const dist = (a, b) => Math.hypot(a.x - b.x, a.y - b.y)

export default function PhotoViewer({ url, title, caption, onClose, t }) {
  const stage = useRef(null)
  const img = useRef(null)
  const view = useRef({ s: 1, x: 0, y: 0 })
  const fingers = useRef(new Map())
  const grip = useRef(null)       // where a drag or pinch started
  const tap = useRef({ at: 0, x: 0, y: 0 })
  const moved = useRef(false)
  const [v, setV] = useState(view.current)
  useEscape(true, onClose)

  // kept inside the screen: the picture never leaves it when it is bigger, and sits in the middle when it isn't
  const put = useCallback((s, x, y) => {
    const box = stage.current, pic = img.current
    const k = Math.min(MAX, Math.max(1, s))
    const mx = box && pic ? Math.max(0, (pic.offsetWidth * k - box.clientWidth) / 2) : 0
    const my = box && pic ? Math.max(0, (pic.offsetHeight * k - box.clientHeight) / 2) : 0
    view.current = { s: k, x: Math.min(mx, Math.max(-mx, x)), y: Math.min(my, Math.max(-my, y)) }
    setV(view.current)
  }, [])
  // zoom keeping the point under the finger or mouse where it is
  const zoomAt = useCallback((s, cx, cy) => {
    const r = stage.current?.getBoundingClientRect()
    const px = r ? cx - r.left - r.width / 2 : 0, py = r ? cy - r.top - r.height / 2 : 0
    const o = view.current
    const k = Math.min(MAX, Math.max(1, s)) / o.s
    put(s, px - (px - o.x) * k, py - (py - o.y) * k)
  }, [put])
  const middle = () => { const r = stage.current?.getBoundingClientRect(); return r ? [r.left + r.width / 2, r.top + r.height / 2] : [0, 0] }

  // the wheel (the page behind must not scroll, so not a React handler)
  useEffect(() => {
    const el = stage.current
    if (!el) return undefined
    const wheel = (e) => { e.preventDefault(); zoomAt(view.current.s * Math.exp(-e.deltaY * (e.deltaMode === 1 ? 0.05 : 0.002)), e.clientX, e.clientY) }
    el.addEventListener('wheel', wheel, { passive: false })
    const fit = () => put(view.current.s, view.current.x, view.current.y)
    window.addEventListener('resize', fit)
    return () => { el.removeEventListener('wheel', wheel); window.removeEventListener('resize', fit) }
  }, [zoomAt, put])
  useEffect(() => { put(1, 0, 0) }, [url, put])

  const regrip = () => {
    const p = [...fingers.current.values()]
    const o = view.current
    grip.current = p.length === 2 ? { d: dist(p[0], p[1]) || 1, s: o.s, x: o.x, y: o.y, cx: (p[0].x + p[1].x) / 2, cy: (p[0].y + p[1].y) / 2 }
      : p.length === 1 ? { x: o.x, y: o.y, cx: p[0].x, cy: p[0].y } : null
  }
  const down = (e) => {
    if (e.button > 0) return
    try { stage.current?.setPointerCapture?.(e.pointerId) } catch { /* gone already */ }
    if (!fingers.current.size) moved.current = false
    fingers.current.set(e.pointerId, { x: e.clientX, y: e.clientY })
    regrip()
  }
  const move = (e) => {
    if (!fingers.current.has(e.pointerId)) return
    fingers.current.set(e.pointerId, { x: e.clientX, y: e.clientY })
    const p = [...fingers.current.values()], g = grip.current
    if (!g) return
    if (p.length === 2 && g.d) {
      moved.current = true
      const r = stage.current.getBoundingClientRect()
      const cx = (p[0].x + p[1].x) / 2, cy = (p[0].y + p[1].y) / 2
      const s = Math.min(MAX, Math.max(1, g.s * dist(p[0], p[1]) / g.d)), k = s / g.s
      const sx = g.cx - r.left - r.width / 2, sy = g.cy - r.top - r.height / 2
      put(s, sx - (sx - g.x) * k + (cx - g.cx), sy - (sy - g.y) * k + (cy - g.cy))
    } else if (p.length === 1) {
      if (Math.hypot(p[0].x - g.cx, p[0].y - g.cy) > 6) moved.current = true
      if (view.current.s > 1) put(view.current.s, g.x + p[0].x - g.cx, g.y + p[0].y - g.cy)
    }
  }
  const up = (e) => {
    if (!fingers.current.delete(e.pointerId)) return
    regrip()
    if (e.type !== 'pointerup' || moved.current || fingers.current.size) return
    // two quick taps in the same place: bigger, or back to the whole picture
    const now = Date.now(), last = tap.current
    if (now - last.at < 320 && Math.hypot(e.clientX - last.x, e.clientY - last.y) < 30) {
      tap.current = { at: 0, x: 0, y: 0 }
      if (view.current.s > 1.05) put(1, 0, 0); else zoomAt(2.5, e.clientX, e.clientY)
    } else tap.current = { at: now, x: e.clientX, y: e.clientY }
  }

  return createPortal(
    // (clicks in here must not reach the row or form the picture was opened from)
    <div className="photoview" role="dialog" aria-modal="true" aria-label={title} onClick={(e) => e.stopPropagation()} onMouseDown={(e) => e.stopPropagation()}>
      <div className="photoview-bar">
        <b className="photoview-title">{title}</b>
        <div className="spacer" />
        {url && <a className="photoview-link" href={url} target="_blank" rel="noopener noreferrer">{t('p164.newTab')}</a>}
        <button type="button" className="photoview-btn" onClick={onClose} aria-label={t('common.close')}><Icon name="x" size={20} /></button>
      </div>
      <div ref={stage} className={`photoview-stage ${v.s > 1 ? 'big' : ''}`} onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up}>
        {url ? <img ref={img} src={url} alt={title} draggable={false} style={{ transform: `translate(${v.x}px, ${v.y}px) scale(${v.s})` }} />
          : <span className="photoview-wait">{t('common.loading')}</span>}
      </div>
      <div className="photoview-bar photoview-foot">
        <div className="photoview-cap">{caption}</div>
        <div className="photoview-zoom">
          <button type="button" className="photoview-btn" onClick={() => zoomAt(v.s / 1.5, ...middle())} disabled={v.s <= 1} aria-label={t('p164.zoomOut')}>−</button>
          <button type="button" className="photoview-btn photoview-pct" onClick={() => put(1, 0, 0)} aria-label={t('p164.zoomReset')}>{Math.round(v.s * 100)}%</button>
          <button type="button" className="photoview-btn" onClick={() => zoomAt(v.s * 1.5, ...middle())} disabled={v.s >= MAX} aria-label={t('p164.zoomIn')}>+</button>
        </div>
      </div>
    </div>,
    document.body,
  )
}

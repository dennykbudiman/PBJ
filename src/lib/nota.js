// Item 62 (update 154b): the supplier's nota photo when receiving parts.
import { supabase } from './supabase'
import { photoTakenAt } from './photo'

export const NOTA_BUCKET = 'attachments'
export const NOTA_TYPES = ['image/jpeg', 'image/png', 'image/webp', 'application/pdf']
const MAX_SIDE = 1800       // px: a nota stays readable at this size
const TARGET = 500 * 1024   // ~300–500 KB a page

// A photo made smaller in the browser (JPEG, longest side ≤ 1800 px, ≤ ~500 KB); a PDF is kept as it is.
export async function compressNota(file) {
  if (file.type === 'application/pdf') return { blob: file, mime: 'application/pdf', ext: 'pdf' }
  let img = null
  try { img = await createImageBitmap(file, { imageOrientation: 'from-image' }) } catch { img = null }
  // some browsers can't decode it as a bitmap: through an <img> element (review)
  if (!img) img = await loadImage(file).catch(() => null)
  if (!img) throw new Error('NOTA_BAD_TYPE')
  const w = img.width || img.naturalWidth, h = img.height || img.naturalHeight
  const scale = Math.min(1, MAX_SIDE / Math.max(w, h))
  const canvas = document.createElement('canvas')
  canvas.width = Math.round(w * scale); canvas.height = Math.round(h * scale)
  const ctx = canvas.getContext('2d')
  ctx.fillStyle = '#fff'; ctx.fillRect(0, 0, canvas.width, canvas.height)
  ctx.drawImage(img, 0, 0, canvas.width, canvas.height)
  let blob = null
  for (const q of [0.82, 0.72, 0.62, 0.52]) {
    blob = await new Promise((ok) => canvas.toBlob(ok, 'image/jpeg', q))
    if (blob && blob.size <= TARGET) break
  }
  if (!blob) throw new Error('NOTA_BAD_TYPE')
  return { blob, mime: 'image/jpeg', ext: 'jpg' }
}
function loadImage(file) {
  return new Promise((ok, no) => {
    const url = URL.createObjectURL(file)
    const im = new Image()
    im.onload = () => { URL.revokeObjectURL(url); ok(im) }
    im.onerror = () => { URL.revokeObjectURL(url); no(new Error('decode')) }
    im.src = url
  })
}

// One page from this computer: into the nota's folder, then recorded (the file is removed again if that fails)
export async function addNotaPage(notaId, file) {
  const taken = await photoTakenAt(file)   // 164: before it is made smaller
  const { blob, mime, ext } = await compressNota(file)
  if (blob.size > 5 * 1024 * 1024) throw new Error('NOTA_TOO_BIG')
  const path = `notas/${notaId}/${crypto.randomUUID()}.${ext}`
  const up = await supabase.storage.from(NOTA_BUCKET).upload(path, blob, { contentType: mime, upsert: false })
  if (up.error) throw up.error
  const { error } = await supabase.rpc('nota_page_add', { p_nota: notaId, p_path: path, p_mime: mime, p_bytes: blob.size, p_taken: taken })
  if (error) { await supabase.storage.from(NOTA_BUCKET).remove([path]); throw error }
}

export async function removeNotaPage(pageId) {
  const { data: path, error } = await supabase.rpc('nota_page_remove', { p_page: pageId })
  if (error) throw error
  if (path) await supabase.storage.from(NOTA_BUCKET).remove([path])
}

// A short-lived link to look at a page (private bucket)
const urlCache = new Map()
export async function notaUrl(path) {
  const hit = urlCache.get(path)
  if (hit && hit.until > Date.now()) return hit.url
  const { data, error } = await supabase.storage.from(NOTA_BUCKET).createSignedUrl(path, 600)
  if (error || !data?.signedUrl) return null
  urlCache.set(path, { url: data.signedUrl, until: Date.now() + 540000 })
  return data.signedUrl
}

// Claude reads the nota (server function nota-read). Resolves to { read } or { code }.
export async function readNota(notaId) {
  const { data, error } = await supabase.functions.invoke('nota-read', { body: { nota: notaId } })
  if (data?.read) return { read: data.read }
  let code = data?.code
  if (!code && error?.context?.json) code = (await error.context.json().catch(() => ({})))?.code
  return { code: code || 'FAILED' }
}

// The phone page's address for a token
export const phoneLink = (token) => `${window.location.origin}/n/${token}`

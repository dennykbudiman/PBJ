// Buku kas (update 162): the small rules the screen needs; the book itself is kept and guarded by the database.
import { supabase } from './supabase'
import { NOTA_BUCKET, compressNota } from './nota'
import { nameKey } from './books'
import { readAmount } from './format'

export const cashNo = (n) => `KAS-${String(n).padStart(3, '0')}`
export const MAX_PHOTOS = 10

// A balance can be below zero ("-250.000"); an amount can't.
export function readBalance(text) {
  const s = String(text ?? '').trim()
  if (!/^[-−]/.test(s)) return readAmount(s)
  const v = readAmount(s.slice(1))
  return v ? -v : v === 0 ? 0 : NaN
}

const plateKey = (s) => String(s || '').toUpperCase().replace(/[^A-Z0-9]/g, '')

// The one box "PT atau truk": what's typed must be a PT or a plate from the list. Returns { pt, vehicle } or null.
export function findWho(text, options, line = null) {
  const s = String(text || '').trim()
  if (!s) return { pt: null, vehicle: null }
  // a line keeps the truck or PT it has, also when that is no longer in the list (a sold truck)
  // or that was removed (then only its plate is left, and the database keeps it)
  if (line && s === whoText(line)) return { pt: (line.vehicle_id ? line.pt : line.plate || line.pt) || null, vehicle: line.vehicle_id || null }
  const v = (options?.vehicles || []).find((x) => plateKey(x.plate) && plateKey(x.plate) === plateKey(s))
  if (v) return { pt: null, vehicle: v.id }
  const p = (options?.pts || []).find((x) => nameKey(x) === nameKey(s))
  return p ? { pt: p, vehicle: null } : null
}
export const whoText = (l) => l?.plate || l?.pt || ''

// A receipt photo: made small in the browser, stored under the line, then recorded (taken away again if that fails)
export async function addCashPhoto(lineId, file) {
  const { blob, mime, ext } = await compressNota(file)
  if (blob.size > 5 * 1024 * 1024) throw new Error('NOTA_TOO_BIG')
  const path = `cash/${lineId}/${crypto.randomUUID()}.${ext}`
  const up = await supabase.storage.from(NOTA_BUCKET).upload(path, blob, { contentType: mime, upsert: false })
  if (up.error) throw up.error
  const { error } = await supabase.rpc('cash_file_add', { p_line: lineId, p_path: path, p_name: file.name || null, p_mime: mime })
  if (error) { await supabase.storage.from(NOTA_BUCKET).remove([path]); throw error }
}
export async function removeCashPhoto(id) {
  const { data: path, error } = await supabase.rpc('cash_file_remove', { p_id: id })
  if (error) throw error
  if (path) await supabase.storage.from(NOTA_BUCKET).remove([path])
}

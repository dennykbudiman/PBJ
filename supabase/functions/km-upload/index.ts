// Supabase Edge Function: km-upload (Axle v2, updates 158 and 164) — the page behind the QR stuck in each truck's cab.
//
// No sign-in: the QR carries the truck's permanent token (made by the shop, km_qr_list; a new one from Pemilik/Admin
// replaces it). With it, a driver can only send a km reading for that one truck. Nothing else can be read or changed:
//   GET  ?t=<token>                         → plate, truck, last km and when, the truck's driver (no company, no money)
//   POST form t, km, driver, confirm, file  → one reading: photo of the odometer (JPEG, PNG or WebP, up to 8 MB,
//                                             checked by its first bytes), the km, the driver's name
//        and, if the phone has them (164): phone (a random code kept in that phone's browser; only its hash is stored,
//        to mark a km from another phone), taken (when the photo was taken, read from the photo itself)
// A QR paused by the shop answers PAUSED (423) until it is resumed (164).
// The rules are the database's (km_qr_check / km_qr_submit): a km below the truck's last km is refused; the same km
// again within 6 hours isn't saved twice; a rise of more than the shop's km per day asks the driver to confirm (code
// NEEDS_CONFIRM, sent again with confirm=1, then flagged for the advisor); at most 10 readings per truck per day.
// Refused sends are kept for the advisor (a misused sticker shows up). The check runs before the photo is stored, and again when
// the reading is saved; a photo whose reading isn't saved is removed.
// The photo goes to the private bucket "attachments" under km/<vehicle>/<id>.<ext> with the service role.
// Deploy with the platform JWT check off (--no-verify-jwt): the token is the check.

import { createClient } from 'npm:@supabase/supabase-js@2.118.0'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
}
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } })

function secretKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') || '{}')
    if (typeof keys.default === 'string' && keys.default) return keys.default
  } catch { /* legacy key below */ }
  return Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
}

const MAX_BYTES = 8 * 1024 * 1024
// the file's real type from its first bytes (the name and the browser's type are not trusted); photos only
function sniff(b: Uint8Array): { mime: string; ext: string } | null {
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return { mime: 'image/jpeg', ext: 'jpg' }
  if (b.length >= 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return { mime: 'image/png', ext: 'png' }
  if (b.length >= 12 && b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46 && b[8] === 0x57 && b[9] === 0x45 && b[10] === 0x42 && b[11] === 0x50) return { mime: 'image/webp', ext: 'webp' }
  return null
}
const tokenOk = (t: unknown): t is string => typeof t === 'string' && /^[A-Za-z0-9_=-]{20,80}$/.test(t)
// the database's own errors are never shown; only whether the QR still works
const failed = (e: { message?: string } | null) => /KM_TOKEN_INVALID/.test(e?.message || '') ? json({ code: 'INVALID' }, 410)
  : /KM_TOKEN_PAUSED/.test(e?.message || '') ? json({ code: 'PAUSED' }, 423) : json({ code: 'FAILED' }, 500)
// a time sent by the phone, or null (the database checks that it can be true)
const timeOf = (v: unknown) => {
  const d = typeof v === 'string' && /^\d{4}-\d{2}-\d{2}T/.test(v) ? new Date(v) : null
  return d && !Number.isNaN(d.getTime()) ? d.toISOString() : null
}
// a refusal from the rules (KM_LOWER, NEEDS_CONFIRM, TOO_MANY, ...): what the driver needs to see, nothing more
const refused = (j: Record<string, unknown>) => json({
  code: j.code, last_km: j.last_km ?? null, from_km: j.from_km ?? null, rise: j.rise ?? null, days: j.days ?? null, last_at: j.last_at ?? null,
}, 409)

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, secretKey(), { auth: { persistSession: false } })
  try {
    if (req.method === 'GET') {
      const t = new URL(req.url).searchParams.get('t')
      if (!tokenOk(t)) return json({ code: 'INVALID' }, 410)
      const { data, error } = await admin.rpc('km_qr_info', { p_token: t })
      if (error) return failed(error)
      return json({ plate: data.plate, make: data.make, model: data.model, year: data.year, last_km: data.last_km,
                    last_at: data.last_at, driver: data.driver, timezone: data.timezone })
    }
    if (req.method !== 'POST') return json({ code: 'FAILED' }, 405)
    if (Number(req.headers.get('content-length') || 0) > MAX_BYTES + 100000) return json({ code: 'TOO_BIG' }, 413)
    const form = await req.formData().catch(() => null)
    const t = form?.get('t')
    if (!tokenOk(t)) return json({ code: 'INVALID' }, 410)
    const kmText = String(form?.get('km') ?? '').replace(/[.,\s]/g, '')
    if (!/^\d{1,7}$/.test(kmText)) return json({ code: 'KM_BAD' }, 400)
    const km = Number(kmText)
    const driver = String(form?.get('driver') ?? '').trim()
    if (!driver || driver.length > 120) return json({ code: 'NAME_REQUIRED' }, 400)
    const confirm = String(form?.get('confirm') ?? '') === '1'
    const phoneText = String(form?.get('phone') ?? '')
    const phone = /^[A-Za-z0-9_-]{16,80}$/.test(phoneText) ? phoneText : null
    const taken = timeOf(form?.get('taken'))
    const file = form?.get('file')
    if (!(file instanceof File)) return json({ code: 'PHOTO_REQUIRED' }, 400)
    if (file.size > MAX_BYTES) return json({ code: 'TOO_BIG' }, 413)
    // the rules first, so nothing is stored for a reading that would be refused
    const { data: chk, error: chkErr } = await admin.rpc('km_qr_check', { p_token: t, p_km: km, p_confirm: confirm })
    if (chkErr) return failed(chkErr)
    if (!chk.ok) return refused(chk)
    const bytes = new Uint8Array(await file.arrayBuffer())
    const kind = sniff(bytes)
    if (!kind) return json({ code: 'BAD_TYPE' }, 415)
    const path = `km/${chk.vehicle_id}/${crypto.randomUUID()}.${kind.ext}`
    const up = await admin.storage.from('attachments').upload(path, bytes, { contentType: kind.mime, upsert: false })
    if (up.error) return json({ code: 'FAILED' }, 500)
    const { data, error } = await admin.rpc('km_qr_submit', {
      p_token: t, p_km: km, p_driver: driver, p_path: path, p_mime: kind.mime, p_bytes: bytes.length, p_confirm: confirm,
      p_phone: phone, p_taken: taken,
    })
    if (error || !data?.ok) {
      await admin.storage.from('attachments').remove([path])
      return error ? failed(error) : refused(data)
    }
    return json({ ok: true, km: data.km, flagged: data.flagged })
  } catch (e) {
    console.error('km-upload', (e as Error)?.message)
    return json({ code: 'FAILED' }, 500)
  }
})

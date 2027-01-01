// Supabase Edge Function: nota-upload (Axle v2, update 154b, item 62) — the phone page behind the QR in "Terima part".
//
// No sign-in on the phone: the QR carries a token made by a signed-in person in the receive window (nota_qr). The
// token is bound to ONE nota being made, lasts 15 minutes, closes when the parts are received, and can only add
// pages to that nota. Nothing else can be read or changed with it:
//   GET  ?t=<token>          → the PO number, the supplier and how many pages are there (no prices)
//   POST form t=<token>, file → one page (JPEG, PNG, WebP or PDF, up to 5 MB, checked by its first bytes); and taken,
//                               when the photo was taken, if the photo says so (164)
// The page is stored in the private bucket "attachments" under notas/<nota>/<page>.<ext> with the service role, and
// recorded by nota_token_add_page, which checks the token again (and the 10-page limit).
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

const MAX_BYTES = 5 * 1024 * 1024
// the file's real type from its first bytes (the name and the browser's type are not trusted)
function sniff(b: Uint8Array): { mime: string; ext: string } | null {
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return { mime: 'image/jpeg', ext: 'jpg' }
  if (b.length >= 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return { mime: 'image/png', ext: 'png' }
  if (b.length >= 12 && b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46 && b[8] === 0x57 && b[9] === 0x45 && b[10] === 0x42 && b[11] === 0x50) return { mime: 'image/webp', ext: 'webp' }
  if (b.length >= 5 && b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46 && b[4] === 0x2d) return { mime: 'application/pdf', ext: 'pdf' }
  return null
}
// a time sent by the phone, or null (the database checks that it can be true)
const timeOf = (v: unknown) => {
  const d = typeof v === 'string' && /^\d{4}-\d{2}-\d{2}T/.test(v) ? new Date(v) : null
  return d && !Number.isNaN(d.getTime()) ? d.toISOString() : null
}
const tokenOk = (t: unknown): t is string => typeof t === 'string' && /^[A-Za-z0-9_=-]{20,80}$/.test(t)
// the database's own errors are never shown; only whether the token still works
const failed = (e: { message?: string } | null) => /NOTA_TOKEN_INVALID/.test(e?.message || '') ? json({ code: 'EXPIRED' }, 410)
  : /10 pages/.test(e?.message || '') ? json({ code: 'TOO_MANY' }, 409) : json({ code: 'FAILED' }, 500)

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, secretKey(), { auth: { persistSession: false } })
  try {
    if (req.method === 'GET') {
      const t = new URL(req.url).searchParams.get('t')
      if (!tokenOk(t)) return json({ code: 'EXPIRED' }, 410)
      const { data, error } = await admin.rpc('nota_token_info', { p_token: t })
      if (error) return failed(error)
      return json({ po_number: data.po_number, supplier: data.supplier, pages: data.pages, expires_at: data.expires_at, timezone: data.timezone })
    }
    if (req.method !== 'POST') return json({ code: 'FAILED' }, 405)
    if (Number(req.headers.get('content-length') || 0) > MAX_BYTES + 100000) return json({ code: 'TOO_BIG' }, 413)
    const form = await req.formData().catch(() => null)
    const t = form?.get('t')
    const file = form?.get('file')
    if (!tokenOk(t)) return json({ code: 'EXPIRED' }, 410)
    if (!(file instanceof File)) return json({ code: 'NO_FILE' }, 400)
    if (file.size > MAX_BYTES) return json({ code: 'TOO_BIG' }, 413)
    const bytes = new Uint8Array(await file.arrayBuffer())
    const kind = sniff(bytes)
    if (!kind) return json({ code: 'BAD_TYPE' }, 415)
    // which nota (checks the token before anything is stored)
    const { data: info, error: infoErr } = await admin.rpc('nota_token_info', { p_token: t })
    if (infoErr) return failed(infoErr)
    const path = `notas/${info.nota_id}/${crypto.randomUUID()}.${kind.ext}`
    const up = await admin.storage.from('attachments').upload(path, bytes, { contentType: kind.mime, upsert: false })
    if (up.error) return json({ code: 'FAILED' }, 500)
    const { error } = await admin.rpc('nota_token_add_page', { p_token: t, p_path: path, p_mime: kind.mime, p_bytes: bytes.length, p_taken: timeOf(form?.get('taken')) })
    if (error) {
      await admin.storage.from('attachments').remove([path])
      return failed(error)
    }
    return json({ ok: true, pages: Number(info.pages) + 1 })
  } catch (e) {
    console.error('nota-upload', (e as Error)?.message)
    return json({ code: 'FAILED' }, 500)
  }
})

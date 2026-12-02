// Supabase Edge Function: nota-read (Axle v2, update 154b, item 62) — Claude reads the supplier's nota in "Terima part".
//
// Called from the receive window with the person's sign-in. nota_read_begin (as that person) checks that reading is
// switched on, the month's cost cap, one read at a time and at most 3 reads per nota, and returns the pages and the
// PO's lines. The pages are fetched with the service role from the private bucket, sent to Claude, and what Claude read
// is saved by nota_read_finish (service role) with the tokens and the cost. Claude only reads: nothing is received or
// changed until the person confirms the receive in the app.
//
// Secrets: ANTHROPIC_API_KEY (already set for Tanya Claude). Optional: ANTHROPIC_BASE_URL (local tests only).
// Deploy with the platform JWT check off (--no-verify-jwt), like the other functions: the sign-in is checked here.

import { createClient } from 'npm:@supabase/supabase-js@2.118.0'

// deno-lint-ignore no-explicit-any
type Json = any

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } })

function apiKey(kind: 'public' | 'secret'): string {
  const [list, legacy] = kind === 'public' ? ['SUPABASE_PUBLISHABLE_KEYS', 'SUPABASE_ANON_KEY'] : ['SUPABASE_SECRET_KEYS', 'SUPABASE_SERVICE_ROLE_KEY']
  try {
    const keys = JSON.parse(Deno.env.get(list) || '{}')
    if (typeof keys.default === 'string' && keys.default) return keys.default
  } catch { /* legacy key below */ }
  return Deno.env.get(legacy)!
}

// USD per million tokens (platform.claude.com pricing, as Tanya Claude)
const PRICE: Record<string, { in: number; out: number }> = {
  'claude-haiku-5-5': { in: 0.10, out: 0.50 },
  'claude-sonnet-5-5': { in: 2, out: 10 },
  'claude-opus-5-5': { in: 4, out: 20 },
}
const MAX_PAGES = 10

const READ_TOOL = {
  name: 'record_nota',
  description: 'Record what is written on the supplier\'s nota (receipt / invoice / faktur).',
  input_schema: {
    type: 'object',
    properties: {
      readable: { type: 'boolean', description: 'false when the photo is too blurred, dark, cut off or not a nota' },
      supplier: { type: ['string', 'null'], description: 'the seller\'s name as printed or stamped' },
      supplier_matches: { type: ['boolean', 'null'], description: 'whether that is the same business as the PO\'s supplier (allow PT/CV/UD, abbreviations and small spelling differences); null if no name' },
      nota_no: { type: ['string', 'null'], description: 'the nota / invoice / faktur number exactly as written' },
      date: { type: ['string', 'null'], description: 'the nota date as YYYY-MM-DD (Indonesian dates are day-month-year)' },
      total: { type: ['number', 'null'], description: 'the grand total in whole rupiah (dots are thousand separators: 1.250.000 = 1250000)' },
      lines: {
        type: 'array',
        items: {
          type: 'object',
          properties: {
            name: { type: 'string' },
            qty: { type: ['number', 'null'] },
            price: { type: ['number', 'null'], description: 'unit price in whole rupiah as printed' },
            amount: { type: ['number', 'null'], description: 'line total in whole rupiah as printed' },
            po_line_id: { type: ['string', 'null'], description: 'the id of the PO line this is, or null when none fits' },
          },
          required: ['name', 'qty', 'price', 'amount', 'po_line_id'],
        },
      },
      handwritten: { type: 'boolean' },
      notes: { type: ['string', 'null'], description: 'anything unclear, in short Indonesian' },
    },
    required: ['readable', 'supplier', 'supplier_matches', 'nota_no', 'date', 'total', 'lines', 'handwritten', 'notes'],
  },
}

const b64 = (u: Uint8Array) => {
  let s = ''
  for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode(...u.subarray(i, i + 0x8000))
  return btoa(s)
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (req.method !== 'POST') return json({ code: 'FAILED' }, 405)
  try {
    const body = await req.json().catch(() => ({}))
    const nota = typeof body.nota === 'string' && /^[0-9a-f-]{36}$/i.test(body.nota) ? body.nota : null
    const authHeader = req.headers.get('Authorization')
    if (!authHeader || !nota) return json({ code: 'FAILED' }, 400)
    const url = Deno.env.get('SUPABASE_URL')!
    const caller = createClient(url, apiKey('public'), { global: { headers: { Authorization: authHeader } }, auth: { persistSession: false } })
    const { data: who, error: whoErr } = await caller.auth.getUser(authHeader.replace(/^Bearer\s+/i, ''))
    if (whoErr || !who?.user) return json({ code: 'NOT_SIGNED_IN' }, 401)
    const admin = createClient(url, apiKey('secret'), { auth: { persistSession: false } })

    const { data: job, error: beginErr } = await caller.rpc('nota_read_begin', { p_nota: nota })
    if (beginErr) {
      const code = (beginErr.message.match(/NOTA_[A-Z_]+/) || [])[0] || (/Not allowed/.test(beginErr.message) ? 'NOT_ALLOWED' : 'FAILED')
      return json({ code }, code === 'FAILED' ? 500 : 409)
    }
    const finish = async (status: 'done' | 'failed', r: { in?: number; out?: number; usd?: number; result?: Json; error?: string }) => {
      const { error } = await admin.rpc('nota_read_finish', {
        p_read: job.read_id, p_status: status, p_model: job.model, p_in: r.in ?? 0, p_out: r.out ?? 0,
        p_cost: Number((r.usd ?? 0).toFixed(6)), p_result: r.result ?? null, p_error: r.error ?? null,
      })
      if (error) console.error('nota_read_finish failed', job.read_id, error.message)
    }

    try {
      const key = Deno.env.get('ANTHROPIC_API_KEY')
      if (!key) throw new Error('NO_KEY')
      const content: Json[] = []
      for (const p of (job.pages || []).slice(0, MAX_PAGES)) {
        const { data: file, error } = await admin.storage.from('attachments').download(p.path)
        if (error || !file) throw new Error('NO_FILE')
        const data = b64(new Uint8Array(await file.arrayBuffer()))
        content.push(p.mime === 'application/pdf'
          ? { type: 'document', source: { type: 'base64', media_type: 'application/pdf', data } }
          : { type: 'image', source: { type: 'base64', media_type: p.mime, data } })
      }
      const lines = (job.lines || []).map((l: Json) => ({ id: l.id, name: l.name, part_number: l.part_number, qty: Number(l.qty) }))
      content.push({ type: 'text', text: [
        'This is a supplier\'s nota (receipt / invoice) for parts delivered to a truck workshop in Indonesia' + (content.length > 1 ? `, ${content.length} pages.` : '.'),
        `The purchase order is ${job.po_number || '?'} to supplier "${job.supplier}".`,
        `Its lines (id, name, part number, qty): ${JSON.stringify(lines)}`,
        'Read the nota and call record_nota. Copy numbers and the nota number exactly; do not guess what you cannot read (use null).',
        'Match each nota line to a PO line by meaning (names are often abbreviated); po_line_id null when none fits.',
      ].join('\n') })

      const base = Deno.env.get('ANTHROPIC_BASE_URL') || 'https://api.anthropic.com'
      let res: Response | null = null
      for (let attempt = 0; attempt < 2; attempt++) {
        res = await fetch(`${base}/v1/messages`, {
          method: 'POST',
          headers: { 'x-api-key': key, 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
          body: JSON.stringify({ model: job.model, max_tokens: 2000, tools: [READ_TOOL], tool_choice: { type: 'tool', name: 'record_nota' },
            messages: [{ role: 'user', content }] }),
          signal: AbortSignal.timeout(70000),
        })
        if (res.ok || !(res.status === 429 || res.status === 529 || res.status >= 500)) break
        await new Promise((ok) => setTimeout(ok, 2500))
      }
      if (!res || !res.ok) throw new Error(`API ${res?.status}`)
      const out = await res.json()
      const p = PRICE[job.model] || PRICE['claude-sonnet-5-5']
      const usage = { in: out?.usage?.input_tokens || 0, out: out?.usage?.output_tokens || 0 }
      const usd = (usage.in * p.in + usage.out * p.out) / 1e6
      const read = (out?.content || []).find((c: Json) => c.type === 'tool_use' && c.name === 'record_nota')?.input
      if (!read || typeof read !== 'object') {
        await finish('failed', { ...usage, usd, error: 'NO_RESULT' })
        return json({ code: 'UNREADABLE' }, 422)
      }
      // only PO line ids of this PO are kept
      const ids = new Set(lines.map((l: Json) => l.id))
      read.lines = (Array.isArray(read.lines) ? read.lines : []).slice(0, 60).map((l: Json) => ({ ...l, po_line_id: ids.has(l?.po_line_id) ? l.po_line_id : null }))
      await finish('done', { ...usage, usd, result: read })
      return json({ read, cost_usd: Number(usd.toFixed(6)) })
    } catch (e) {
      const m = String((e as Error)?.message || e)
      const kind = m === 'NO_KEY' || m === 'NO_FILE' ? m : (m.match(/^API \d{3}/)?.[0] || (/abort|timed? ?out/i.test(m) ? 'TIMEOUT' : 'ERROR'))
      await finish('failed', { error: kind })
      return json({ code: kind === 'NO_KEY' ? 'NO_KEY' : 'FAILED' }, 502)
    }
  } catch (e) {
    console.error('nota-read', (e as Error)?.message)
    return json({ code: 'FAILED' }, 500)
  }
})

// Update 164: when a photo was taken, read from the photo itself before the app makes it smaller (that drops it), and
// the code a driver's phone keeps so the shop can tell when a km comes from another phone.

const ascii = (b, at, n) => String.fromCharCode(...b.subarray(at, at + n))

// The TIFF block of an EXIF header: DateTimeOriginal (or DateTimeDigitized) and its time zone, if written.
function exifDate(b, tiff) {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength)
  const order = ascii(b, tiff, 2)
  if (order !== 'II' && order !== 'MM') return null
  const le = order === 'II'
  if (v.getUint16(tiff + 2, le) !== 42) return null
  const read = (ifd, want) => {
    const out = {}
    const n = v.getUint16(tiff + ifd, le)
    for (let i = 0; i < n && i < 200; i++) {
      const e = tiff + ifd + 2 + i * 12
      const tag = v.getUint16(e, le)
      if (!want.includes(tag)) continue
      const count = v.getUint32(e + 4, le)
      if (v.getUint16(e + 2, le) === 2) out[tag] = ascii(b, count > 4 ? tiff + v.getUint32(e + 8, le) : e + 8, Math.min(count, 40)).replace(/\0.*$/, '').trim()
      else out[tag] = v.getUint32(e + 8, le)
    }
    return out
  }
  const sub = read(v.getUint32(tiff + 4, le), [0x8769])[0x8769]
  if (!sub) return null
  const x = read(sub, [0x9003, 0x9004, 0x9011, 0x9012])
  return x[0x9003] ? { text: x[0x9003], zone: x[0x9011] } : x[0x9004] ? { text: x[0x9004], zone: x[0x9012] } : null
}

// "2027:01:01 14:05:33" (the phone's own clock) → an ISO time; null when empty or nonsense
function toIso(d) {
  const m = /^(\d{4})[:-](\d{2})[:-](\d{2})[ T](\d{2}):(\d{2})(?::(\d{2}))?/.exec(d?.text || '')
  if (!m || m[1] === '0000' || m[2] === '00' || m[3] === '00') return null
  const zone = /^[+-]\d{2}:\d{2}$/.test(d.zone || '') ? d.zone : null
  const date = zone ? new Date(`${m[1]}-${m[2]}-${m[3]}T${m[4]}:${m[5]}:${m[6] || '00'}${zone}`)
    : new Date(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +(m[6] || 0))
  return Number.isNaN(date.getTime()) ? null : date.toISOString()
}

// null = not known: the phone (or the app the photo came through) took it out, or it isn't a photo.
export async function photoTakenAt(file) {
  try {
    if (!file || file.type === 'application/pdf') return null
    const b = new Uint8Array(await file.slice(0, 2 * 1024 * 1024).arrayBuffer())
    if (b[0] === 0xff && b[1] === 0xd8) {                 // JPEG: the APP1 "Exif" part, before the picture
      let at = 2
      while (at + 10 < b.length && b[at] === 0xff) {
        const mark = b[at + 1]
        if (mark === 0xda || mark === 0xd9) break
        const len = (b[at + 2] << 8) | b[at + 3]
        if (mark === 0xe1 && ascii(b, at + 4, 4) === 'Exif') return toIso(exifDate(b, at + 10))
        if (len < 2) break
        at += 2 + len
      }
      return null
    }
    for (let i = 4; i + 12 < b.length; i++) {             // HEIC, PNG, WebP: wherever the EXIF block is
      if (b[i] !== 0x49 && b[i] !== 0x4d) continue        // "II*\0" or "MM\0*"
      if (!((b[i] === 0x49 && b[i + 1] === 0x49 && b[i + 2] === 42 && b[i + 3] === 0) || (b[i] === 0x4d && b[i + 1] === 0x4d && b[i + 2] === 0 && b[i + 3] === 42))) continue
      let d = null
      try { d = exifDate(b, i) } catch { d = null }
      if (d) return toIso(d)
    }
    return null
  } catch { return null }
}

// A random code made once and kept in this browser. Another browser, a private window or another phone has another one.
const PHONE_KEY = 'axle.kmPhone'
export function phoneCode() {
  try {
    let c = localStorage.getItem(PHONE_KEY)
    if (!/^[a-f0-9]{32}$/.test(c || '')) {
      c = [...crypto.getRandomValues(new Uint8Array(16))].map((x) => x.toString(16).padStart(2, '0')).join('')
      localStorage.setItem(PHONE_KEY, c)
    }
    return localStorage.getItem(PHONE_KEY) === c ? c : null
  } catch { return null }
}

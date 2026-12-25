// Pure functions over the notification daemon's persisted history
// (~/.local/state/omarchy/notifications/history.json). The viewer is a
// read-only consumer: every value from the file is untrusted text and is
// normalised, capped and length-limited here before it reaches QML.
.pragma library

var MAX_ENTRIES = 100
var RETENTION_SECONDS = 24 * 60 * 60
var MAX_APP = 80
var MAX_SUMMARY = 300
var MAX_BODY = 4096
var MAX_KEY = 120
var MAX_SCAN = 500

function stringValue(value) {
  return typeof value === "string" ? value : ""
}

function finiteNumber(value) {
  var n = Number(value)
  return isFinite(n) ? n : 0
}

// Used for names and summaries: no control characters, no line breaks.
function oneLine(value, limit) {
  var text = stringValue(value)
    .replace(/[\u0000-\u001f\u007f-\u009f]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
  return text.length > limit ? text.slice(0, limit) : text
}

// Used for the body: keep line breaks and tabs, drop other controls.
function bodyText(value, limit) {
  var text = stringValue(value)
    .replace(/\r\n?/g, "\n")
    .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]/g, "")
    .trim()
  return text.length > limit ? text.slice(0, limit) : text
}

// An icon theme name, never a path or URL.
function safeIcon(value) {
  var text = stringValue(value)
  return /^[A-Za-z0-9_.-]{1,256}$/.test(text) && text !== "." && text !== ".." ? text : ""
}

function safeGlyph(value) {
  var text = stringValue(value)
  if (!text || text.length > 16 || /[\u0000-\u001f\u007f-\u009f]/.test(text)) return ""
  return text
}

function pad2(n) {
  return n < 10 ? "0" + n : String(n)
}

// Local calendar day, used for the day section headers.
function dayKey(date) {
  return date.getFullYear() + "-" + pad2(date.getMonth() + 1) + "-" + pad2(date.getDate())
}

// One raw JSON row -> one display entry, or null when unusable. `nowSeconds`
// enforces the same 24-hour window the daemon keeps on disk.
function normalize(raw, nowSeconds) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null

  var ts = finiteNumber(raw.ts)
  var closed = finiteNumber(raw.closed_ts)
  var when = closed > 0 ? closed : ts
  if (when <= 0) return null

  var now = finiteNumber(nowSeconds)
  if (now > 0 && when <= now - RETENTION_SECONDS) return null

  var displayTs = ts > 0 ? ts : closed
  var day = dayKey(new Date(displayTs * 1000))
  var app = oneLine(raw.app, MAX_APP)
  var appIcon = safeIcon(raw.appIcon)
  var summary = oneLine(raw.summary, MAX_SUMMARY)
  var body = bodyText(raw.body, MAX_BODY)
  var glyph = safeGlyph(raw.glyph)
  var urgency = raw.urgency === 2 ? 2 : (raw.urgency === 0 ? 0 : 1)

  return {
    key: stringValue(raw.key).slice(0, MAX_KEY),
    app: app,
    appIcon: appIcon,
    glyph: glyph,
    summary: summary,
    body: body,
    urgency: urgency,
    ts: displayTs,
    closedTs: closed > 0 ? closed : ts,
    day: day,
    haystack: (app + "\n" + summary + "\n" + body).toLowerCase()
  }
}

// Parse the file defensively: newest first, within 24 hours, at most 100 rows.
function parseHistory(rawText, nowSeconds) {
  var parsed
  try {
    parsed = JSON.parse(String(rawText || "[]"))
  } catch (e) {
    return []
  }
  if (!Array.isArray(parsed)) return []

  var now = finiteNumber(nowSeconds)
  if (now <= 0) now = Date.now() / 1000

  var limit = Math.min(parsed.length, MAX_SCAN)
  var out = []
  for (var i = 0; i < limit; i++) {
    var entry = normalize(parsed[i], now)
    if (entry) out.push(entry)
  }
  out.sort(function(a, b) {
    return (b.ts - a.ts) || (b.closedTs - a.closedTs)
  })
  return out.slice(0, MAX_ENTRIES)
}

// Case-insensitive search over app, summary and body; every whitespace-
// separated word in the query must appear somewhere in the entry.
function filterEntries(entries, query) {
  var list = Array.isArray(entries) ? entries : []
  var text = String(query || "").trim().toLowerCase()
  if (!text) return list.slice()

  var tokens = text.split(/\s+/)
  var out = []
  for (var i = 0; i < list.length; i++) {
    var entry = list[i]
    var haystack = typeof entry.haystack === "string"
      ? entry.haystack
      : (String(entry.app || "") + "\n" + String(entry.summary || "") + "\n" + String(entry.body || "")).toLowerCase()
    var ok = true
    for (var j = 0; j < tokens.length; j++) {
      if (haystack.indexOf(tokens[j]) === -1) {
        ok = false
        break
      }
    }
    if (ok) out.push(entry)
  }
  return out
}

// What Copy puts on the clipboard: the notification's own text.
function fullText(entry) {
  if (!entry) return ""
  var summary = String(entry.summary || "")
  var body = String(entry.body || "")
  if (summary && body) return summary + "\n" + body
  return summary || body || ""
}

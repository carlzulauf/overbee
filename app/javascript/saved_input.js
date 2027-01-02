// What's typed in a message input and not sent, saved as it's typed, so it's
// there on coming back (see ChatInput). It's put in this tab's session
// storage at once, and sent to the server at most every SAVE_MS, so leaving
// the page, reloading it, or losing the network, in the middle of a save
// loses nothing.
//
// Each text has a version, when it was typed, by this browser's clock, and
// the server ignores one that's older than what it has from this browser:
// saves can arrive out of order, or after the message is sent.
const SAVE_MS = 400
const RETRY_MS = 5000
// The most a request that outlives its page (keepalive) can hold is 64 KB
const KEEPALIVE_LIMIT = 60_000
const BROWSER_KEY = "overbee:browser"

// What's been typed in this page's inputs, by their URLs, when the browser
// has no storage to keep it in
const typed = new Map()
let browser = null
let lastVersion = 0

function browserId() {
  if (browser) return browser
  try {
    browser = localStorage.getItem(BROWSER_KEY)
  } catch {}
  if (!browser) {
    browser = Array.from(crypto.getRandomValues(new Uint8Array(12)), (byte) => byte.toString(16).padStart(2, "0")).join("")
    try {
      localStorage.setItem(BROWSER_KEY, browser)
    } catch {}
  }
  return browser
}

function nextVersion() {
  lastVersion = Math.max(Date.now(), lastVersion + 1)
  return lastVersion
}

export class SavedInput {
  constructor(url) {
    this.url = url
    this.key = `overbee:input:${url}`
  }

  // The text to show, given what the page came with. A page can be older than
  // what's been typed, when it was asked for before the last save arrived, or
  // is Turbo's copy, so this tab's text is used when it's the newer.
  restore({ text, client, version }) {
    const local = this.local
    if (!local) return text
    const newer = client === browserId() ? local.version > version : !local.saved
    if (!newer) return text
    if (!local.saved) this.schedule()
    return local.text
  }

  keep(text) {
    this.local = { text, version: nextVersion(), saved: false }
    this.schedule()
  }

  // The message is being sent: what its form says, so the server can tell
  // the saves before it from those after
  sending() {
    this.cancel()
    return { client: browserId(), version: this.sentVersion = nextVersion() }
  }

  // The message was sent, leaving this text, typed since
  sent(text) {
    if (text === "") this.local = { text, version: this.sentVersion ?? nextVersion(), saved: true }
    else this.keep(text)
  }

  // Saves what isn't yet, right away
  flush() {
    this.cancel()
    if (this.local && !this.local.saved) this.save()
  }

  schedule(wait = SAVE_MS) {
    this.timer ??= setTimeout(() => this.flush(), wait)
  }

  cancel() {
    clearTimeout(this.timer)
    this.timer = null
  }

  async save() {
    const { text, version } = this.local
    const body = JSON.stringify({ content: text, input_client: browserId(), input_version: version })
    try {
      const response = await fetch(this.url, {
        method: "PUT",
        body,
        keepalive: new Blob([body]).size < KEEPALIVE_LIMIT,
        redirect: "manual",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content
        }
      })
      if (response.status >= 500) throw new Error(`Saving failed (${response.status})`)
      // Refused, as when signed out, it stays unsaved, for the next change or page to try
      if (response.ok && this.local?.version === version) this.local = { text, version, saved: true }
    } catch {
      this.schedule(RETRY_MS)
    }
  }

  get local() {
    if (typed.has(this.key)) return typed.get(this.key)
    try {
      return JSON.parse(sessionStorage.getItem(this.key) || "null")
    } catch {
      return null
    }
  }

  set local(value) {
    typed.set(this.key, value)
    try {
      sessionStorage.setItem(this.key, JSON.stringify(value))
    } catch {}
  }
}

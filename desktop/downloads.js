// The desktop app's downloads, as its strip's downloads button and the list
// under it show them (main.js): the last LIMIT of them, in every window, kept
// in a file of their own for next time, with the folder they're saved to
// without asking, once one's set, and whether there's one I haven't looked at.
//
// Plain data, without Electron, for node's test runner (test/downloads.test.js):
// main.js has Electron's DownloadItems, and tells this what they do.
const fs = require("node:fs")
const os = require("node:os")
const path = require("node:path")

// How many are kept, the newest; one still going is never dropped for another
const LIMIT = 20
const STATES = new Set(["progressing", "completed", "cancelled", "interrupted"])

class Downloads {
  // file: where they're kept, read now; onChange: called as anything changes
  constructor({ file, onChange = () => {} } = {}) {
    this.file = file
    this.onChange = onChange
    this.items = [] // newest first
    this.folder = null // saved to without asking, once set
    this.lastFolder = null // the one last picked, which "Always save here" sets
    this.unseen = false // one's started or finished since the list was last open
    this.counter = 0
    this.load()
  }

  load() {
    let saved
    try { saved = JSON.parse(fs.readFileSync(this.file, "utf8")) || {} } catch { saved = {} }
    this.folder = typeof saved.folder === "string" && saved.folder ? saved.folder : null
    this.lastFolder = typeof saved.lastFolder === "string" && saved.lastFolder ? saved.lastFolder : null
    this.unseen = saved.unseen === true
    const items = Array.isArray(saved.items) ? saved.items : []
    this.items = items.filter(valid).slice(0, LIMIT).map((item) => ({
      ...item,
      // one going as the app quit didn't finish: Chromium cancels it, and
      // there's no picking it up again
      state: item.state === "progressing" ? "interrupted" : item.state,
    }))
  }

  save() {
    if (!this.file) return
    try {
      fs.mkdirSync(path.dirname(this.file), { recursive: true })
      const { folder, lastFolder, unseen, items } = this
      fs.writeFileSync(this.file, JSON.stringify({ folder, lastFolder, unseen, items }))
    } catch {
      // kept next time, if it can be
    }
  }

  find(id) {
    return this.items.find((item) => item.id === id) || null
  }

  // A download whose file's chosen: at the top of the list, and new to me
  // unless the list's open (seen)
  add({ name, file, total = 0, received = 0, picked = false, seen = false, now = Date.now() }) {
    const item = {
      id: `d${now.toString(36)}${(++this.counter).toString(36)}`,
      name: name || path.basename(file), path: file,
      state: "progressing", received, total, startedAt: now, endedAt: null,
    }
    this.items.unshift(item)
    this.trim()
    if (picked) this.lastFolder = path.dirname(file)
    if (!seen) this.unseen = true
    this.changed()
    return item
  }

  // Bytes received so far: not saved, as they come too often to write
  progress(id, { received, total }) {
    const item = this.find(id)
    if (!item || item.state !== "progressing") return
    item.received = received
    if (total) item.total = total
    this.onChange()
  }

  // As it's done: completed, cancelled or interrupted
  finish(id, state, { received, total, seen = false, now = Date.now() } = {}) {
    const item = this.find(id)
    if (!item || !STATES.has(state)) return
    item.state = state
    item.endedAt = now
    if (typeof received === "number") item.received = received
    if (total) item.total = total
    if (!seen) this.unseen = true
    this.changed()
  }

  dismiss(id) {
    const count = this.items.length
    this.items = this.items.filter((item) => item.id !== id)
    if (this.items.length !== count) this.changed()
  }

  // Every one that's done; one still going stays, as its × is what stops it
  dismissAll() {
    this.items = this.items.filter((item) => item.state === "progressing")
    this.changed()
  }

  setFolder(folder) {
    this.folder = folder || null
    if (folder) this.lastFolder = folder
    this.changed()
  }

  // The list's been looked at
  seen() {
    if (!this.unseen) return
    this.unseen = false
    this.changed()
  }

  // Where a download goes without asking: the folder set, while it's there
  defaultFolder(exists = (dir) => isDirectory(dir)) {
    return this.folder && exists(this.folder) ? this.folder : null
  }

  // For the strip's button: how many there are, how many are going, and how
  // far along they are together, or null when one's size isn't known
  summary() {
    const active = this.items.filter((item) => item.state === "progressing")
    const known = active.length && active.every((item) => item.total > 0)
    const total = active.reduce((sum, item) => sum + item.total, 0)
    const received = active.reduce((sum, item) => sum + Math.min(item.received, item.total || item.received), 0)
    return {
      count: this.items.length,
      active: active.length,
      progress: known ? Math.min(1, received / total) : null,
      unseen: this.unseen,
    }
  }

  // For the list: each download, with whether its file's still there, and
  // the folders, as they're shown (~/ for home)
  view(exists = (file) => fs.existsSync(file)) {
    return {
      items: this.items.map((item) => ({
        id: item.id, name: item.name, state: item.state, received: item.received, total: item.total,
        folder: tilde(path.dirname(item.path)),
        missing: item.state === "completed" && !exists(item.path),
      })),
      folder: this.folder ? tilde(this.folder) : null,
      lastFolder: this.lastFolder && this.lastFolder !== this.folder ? tilde(this.lastFolder) : null,
    }
  }

  // The oldest dropped past LIMIT, not one still going
  trim() {
    while (this.items.length > LIMIT) {
      const index = this.items.findLastIndex((item) => item.state !== "progressing")
      if (index < 0) break
      this.items.splice(index, 1)
    }
  }

  changed() {
    this.save()
    this.onChange()
  }
}

function valid(item) {
  return item && typeof item === "object" && typeof item.id === "string" && typeof item.path === "string" &&
    typeof item.name === "string" && STATES.has(item.state)
}

function isDirectory(dir) {
  try { return fs.statSync(dir).isDirectory() } catch { return false }
}

function tilde(dir, home = os.homedir()) {
  return dir === home ? "~" : dir.startsWith(home + path.sep) ? "~" + dir.slice(home.length) : dir
}

// A path in dir for name that no file has yet: "cat.png", then "cat (1).png"
function freePath(dir, name, exists = (file) => fs.existsSync(file)) {
  name = path.basename(name || "").replace(/^\.+/, "") || "download"
  const ext = path.extname(name)
  const stem = name.slice(0, name.length - ext.length)
  let candidate = path.join(dir, name)
  for (let n = 1; exists(candidate); n++) candidate = path.join(dir, `${stem} (${n})${ext}`)
  return candidate
}

module.exports = { Downloads, LIMIT, freePath, tilde }

// Overbee's keyboard shortcuts, in a browser and in the desktop app. Each
// page's head has its bindings (Keybindings#payload): action id => combo, as
// the settings page rebinds them. A key press matching one runs its action,
// here, or in the desktop app's shell, which takes the ones that are its own
// (tabs, full screen) before the page sees them.
//
// Holding ? for a second, outside a text field, shows them all, until it's
// let go or Escape.
import { desktop, sendToShell } from "desktop"

const MODIFIER_KEYS = new Set(["Control", "Alt", "Shift", "Meta", "AltGraph", "CapsLock", "Dead", "Unidentified", "Process", "OS"])
const NAMED_KEYS = new Set(["Tab", "Enter", "Escape", "Space", "Backspace", "Delete", "Insert", "Home", "End", "PageUp", "PageDown",
  "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", ...Array.from({ length: 12 }, (_, i) => `F${i + 1}`)])
const HOLD_MS = 1000

// A key press's combo, spelt as Keybindings.normalize spells it, or null
// for a modifier on its own
export function comboFor(event) {
  let key = event.key
  if (MODIFIER_KEYS.has(key)) return null
  if (key === " ") key = "Space"
  if (key === "Esc") key = "Escape"
  // Alt changes the character on some layouts, so letters and digits come
  // from the key's place when it does
  const letter = event.code?.match(/^Key([A-Z])$/)?.[1]
  const digit = event.code?.match(/^Digit(\d)$/)?.[1]
  if (/^[a-z]$/i.test(key)) key = key.toUpperCase()
  else if (event.altKey && letter) key = letter
  else if (event.altKey && digit && !event.shiftKey) key = digit
  const shiftable = NAMED_KEYS.has(key) || /^[A-Z]$/.test(key)
  if (!shiftable && key.length !== 1) return null
  return [
    event.ctrlKey && "Ctrl", event.altKey && "Alt", event.shiftKey && shiftable && "Shift", event.metaKey && "Meta", key,
  ].filter(Boolean).join("+")
}

// Whether a combo is a key as it's typed, which a text field keeps
export function plain(combo) {
  return !/(^|\+)(Ctrl|Alt|Meta)\+/.test(combo) && !/^(Shift\+)?F\d+$/.test(combo) && combo !== "Escape"
}

export function editable(element) {
  return !!element?.closest?.("input, textarea, select, [contenteditable]:not([contenteditable=false])")
}

let cached = { text: null, payload: { platform: "web", bindings: {}, labels: {}, reserved: [] } }

export function payload() {
  const element = document.getElementById("overbee-shortcuts")
  if (element && element.textContent !== cached.text) {
    cached = { text: element.textContent, payload: JSON.parse(element.textContent) }
  }
  return cached.payload
}

// The settings page changes one, so the rest of the page goes on with it
export function updateBindings(bindings) {
  const element = document.getElementById("overbee-shortcuts")
  if (!element) return
  element.textContent = JSON.stringify({ ...payload(), bindings })
}

// What each action does in a page. The desktop app's shell does the rest,
// and in it, these too where they're its own.
const SHELL_ACTIONS = new Set(["dashboard", "settings", "fullscreen", "next_tool", "prev_tool", "new_tab", "new_window",
  "close_tab", "next_tab", "prev_tab", "next_project", "prev_project", "reload", "reload_alt",
  ...Array.from({ length: 9 }, (_, i) => `project_${i + 1}`)])

const actions = {
  cheat_sheet: () => cheatSheet.toggle(),
  focus_search: () => {
    const field = [...document.querySelectorAll("[data-shortcut-search]")].find((input) => input.offsetParent)
    if (!field) return false
    field.focus()
    field.select?.()
  },
  dashboard: () => visit("/"),
  settings: () => visit("/settings"),
  fullscreen: () => (document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen()),
  next_tool: () => switchTool(1),
  prev_tool: () => switchTool(-1),
}

// false when the page has nothing to do for it (the desktop shell's quit), so
// the key goes on to the page, as to a terminal
export function run(id) {
  if (desktop && SHELL_ACTIONS.has(id)) return sendToShell({ type: "action", action: id })
  return actions[id] ? actions[id]() : false
}

function visit(path) {
  if (window.Turbo) window.Turbo.visit(path)
  else location.href = path
}

// The page's own tools pill (ToolSwitcherComponent) is the way between them
function switchTool(step) {
  const current = document.querySelector("nav[aria-label=Tools] a[aria-current=page]")
  if (!current) return false
  const links = [...current.closest("nav").querySelectorAll("a")]
  const next = links[(links.indexOf(current) + step + links.length) % links.length]
  if (next !== current) location.href = next.href
}

let paused = false

// While the settings page records a combo, every key is its own
export function pause(value) {
  paused = value
}

function actionFor(combo) {
  const { bindings } = payload()
  return Object.keys(bindings).find((id) => bindings[id] === combo)
}

let holdTimer = null
let shownByHold = false

window.addEventListener("keydown", (event) => {
  if (paused || event.isComposing) return
  const inField = editable(event.target)

  if (event.key === "Escape" && cheatSheet.open) {
    cheatSheet.hide()
    event.preventDefault()
    return
  }
  // any other key while a hold has it open is a hold that's over
  if (shownByHold && event.key !== "?" && event.key !== "Shift") cheatSheet.hide()
  if (event.key === "?" && !event.ctrlKey && !event.altKey && !event.metaKey && !inField) {
    if (!event.repeat && !holdTimer && !cheatSheet.open) {
      holdTimer = setTimeout(() => {
        holdTimer = null
        shownByHold = true
        cheatSheet.show()
      }, HOLD_MS)
    }
    return
  }

  const combo = comboFor(event)
  if (!combo || (inField && plain(combo))) return
  const id = actionFor(combo)
  if (!id || run(id) === false) return
  event.preventDefault()
  event.stopPropagation()
}, true)

// Letting go of ?, or of Shift first (which makes it "/"), ends a hold. So
// does anything that takes the keys elsewhere, as WebKitGTK may never send
// the key up then.
function endHold() {
  clearTimeout(holdTimer)
  holdTimer = null
  if (shownByHold) cheatSheet.hide()
}

window.addEventListener("keyup", (event) => {
  if (event.key === "?" || event.key === "/" || event.code === "Slash" || event.key === "Shift") endHold()
}, true)
window.addEventListener("blur", endHold)
window.addEventListener("pagehide", endHold)
document.addEventListener("visibilitychange", () => document.hidden && endHold())
document.addEventListener("pointerdown", (event) => {
  if (cheatSheet.open && !cheatSheet.element.contains(event.target)) cheatSheet.hide()
}, true)

// The list of shortcuts, over the page
const cheatSheet = {
  element: null,
  get open() {
    return !!this.element?.matches(":popover-open")
  },

  build() {
    this.element?.remove()
    const { bindings, labels, platform } = payload()
    const element = document.createElement("div")
    element.popover = "manual"
    element.id = "overbee-cheat-sheet"
    element.className = "card card-sm fixed inset-0 m-auto h-fit max-h-[80vh] w-[28rem] max-w-[calc(100vw-2rem)] overflow-y-auto border border-base-300 bg-base-100 text-base-content shadow-xl"
    // fixed, as daisyUI's .card is relative, which would leave the popover at
    // the bottom of the page, in its flow
    element.setAttribute("role", "dialog")
    element.setAttribute("aria-label", "Keyboard shortcuts")
    const rows = cheatSheetRows(bindings, labels).map(([label, combo]) => `
      <tr><td>${escape(label)}</td><td class="text-right">${keys(combo)}</td></tr>`).join("")
    element.innerHTML = `
      <div class="card-body">
        <h2 class="card-title text-base">Keyboard shortcuts${platform === "desktop" ? " · desktop" : ""}</h2>
        <table class="table table-sm"><tbody>${rows}</tbody></table>
        <p class="text-xs opacity-60">Hold ? to see these. Change them in <a class="link" href="/settings#shortcuts">Settings</a>.</p>
      </div>`
    document.body.append(element)
    this.element = element
  },

  show() {
    this.build()
    this.element.showPopover()
  },

  hide() {
    shownByHold = false
    if (this.open) this.element.hidePopover()
    // gone, whatever the popover did
    this.element?.remove()
    this.element = null
  },

  toggle() {
    this.open ? this.hide() : this.show()
  },
}

// Projects 1 to 9 are one row, when they're bound alike, as Alt+1…9
function cheatSheetRows(bindings, labels) {
  const projects = Array.from({ length: 9 }, (_, i) => bindings[`project_${i + 1}`])
  const prefix = projects[0]?.slice(0, -1)
  const alike = prefix !== undefined && projects.every((combo, i) => combo === `${prefix}${i + 1}`)
  return Object.keys(labels).filter((id) => bindings[id]).flatMap((id) => {
    if (alike && id.startsWith("project_")) return id === "project_1" ? [["Project 1–9", `${prefix}1…9`]] : []
    return [[labels[id], bindings[id]]]
  })
}

export function keys(combo) {
  return combo.split(/\+(?=.)/).map((key) => `<kbd class="kbd kbd-sm">${escape(key)}</kbd>`).join(" ")
}

function escape(text) {
  return String(text).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c])
}

document.addEventListener("turbo:before-cache", () => cheatSheet.hide())

// For the desktop app's shell, which sends the shortcuts that are a page's
// own (the cheat sheet, search) here
window.overbeeShortcuts = { run, pause }

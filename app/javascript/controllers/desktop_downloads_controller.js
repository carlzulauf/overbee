import { Controller } from "@hotwired/stimulus"
import { sendToShell } from "desktop"

// The desktop app's downloads list, under its strip's downloads button
// (desktop/downloads). The shell calls window.overbeeDownloads.update with
// them, newest first, as they change, and sizes its view to what this asks
// for. Each row's click opens its file, its folder button shows it in its
// folder, and its × dismisses it from the list, leaving the file, or stops
// one still going. Escape, or a click anywhere else, closes the list.
//
// state: { items: [{ id, name, state, received, total, folder, missing }],
//          folder: "~/…" or null, lastFolder: "~/…" or null }
// state is progressing, completed, cancelled or interrupted.
export default class extends Controller {
  static targets = ["header", "list", "folder", "dismissAll", "icon"]

  connect() {
    this.rows = new Map()
    window.overbeeDownloads = { update: (state) => this.render(state) }
    this.resizeObserver = new ResizeObserver(() => this.reportSize())
    this.resizeObserver.observe(this.headerTarget)
    send("ready")
  }

  disconnect() {
    delete window.overbeeDownloads
    this.resizeObserver?.disconnect()
  }

  close() {
    send("close")
  }

  dismissAll() {
    send("dismiss_all")
  }

  render(state) {
    const items = Array.isArray(state.items) ? state.items : []
    this.renderFolder(state)
    this.dismissAllTarget.disabled = !items.some((item) => item.state !== "progressing")
    const ids = new Set(items.map((item) => item.id))
    for (const [id, row] of this.rows) {
      if (ids.has(id)) continue
      row.element.remove()
      this.rows.delete(id)
    }
    // in their order, newest first: appending one that's there moves it
    for (const item of items) {
      const row = this.rows.get(item.id) || this.row(item)
      this.update(row, item)
      this.listTarget.append(row.element)
    }
    this.reportSize()
  }

  // Asked each time, with the folder last picked to always save to; or the
  // folder set, which another can replace, or asking again
  renderFolder({ folder, lastFolder }) {
    const parts = []
    if (folder) {
      parts.push(text("Saving to"), code(folder), link("Change…", "choose"), link("Ask every time", "ask"))
    } else {
      parts.push(text("Asking where to save each one."))
      if (lastFolder) parts.push(link(`Always save to ${lastFolder}`, "always"))
      parts.push(link(lastFolder ? "Choose…" : "Choose a folder…", "choose"))
    }
    this.folderTarget.replaceChildren(...parts)
  }

  // As high as the card would be with every row, which the shell caps at
  // the window's bottom, scrolling the rest
  reportSize() {
    const card = this.element.firstElementChild
    const style = getComputedStyle(this.element)
    const frame = parseFloat(style.paddingTop) + parseFloat(style.paddingBottom) + card.offsetHeight - card.clientHeight
    const list = this.listTarget
    const height = Math.ceil(frame + this.headerTarget.offsetHeight + list.scrollHeight + (list.offsetHeight - list.clientHeight))
    if (height === this.reported) return
    this.reported = height
    send("size", { height })
  }

  row(item) {
    const element = document.createElement("li")
    element.className = "group relative overflow-hidden rounded-field"
    // the fill behind it, left to right as it comes in
    const fill = div("absolute inset-y-0 left-0 bg-info/20 transition-[width,opacity] duration-300 ease-out")
    fill.style.width = "0%"
    fill.style.opacity = "0"
    const line = div("relative flex items-center gap-1 pr-1")
    const open = document.createElement("button")
    open.type = "button"
    open.className = "flex min-w-0 flex-1 items-center gap-2 rounded-field px-2 py-1.5 text-left enabled:hover:bg-base-content/5 disabled:cursor-default"
    const words = div("min-w-0 flex-1")
    const name = div("truncate text-sm")
    const status = div("truncate text-xs text-base-content/60")
    words.append(name, status)
    open.append(this.icon("file"), words)
    open.addEventListener("click", () => send("open", { id: item.id }))
    const show = this.button("folder", "Show in folder", () => send("show", { id: item.id }))
    const dismiss = this.button("close", "Dismiss", () => send(row.going ? "cancel" : "dismiss", { id: item.id }))
    line.append(open, show, dismiss)
    element.append(fill, line)
    const row = { element, fill, open, name, status, show, dismiss, going: false }
    this.rows.set(item.id, row)
    return row
  }

  update(row, item) {
    const going = item.state === "progressing"
    const done = item.state === "completed" && !item.missing
    row.name.textContent = item.name
    row.name.title = item.name
    row.name.classList.toggle("line-through", !!item.missing)
    row.name.classList.toggle("opacity-60", item.state !== "completed" && !going)
    row.status.textContent = statusFor(item)
    row.open.disabled = !done
    row.open.title = done ? `Open ${item.name}` : ""
    row.show.hidden = !done
    const label = going ? "Cancel download" : "Dismiss"
    row.dismiss.title = label
    row.dismiss.setAttribute("aria-label", label)
    this.fill(row, item, going)
    row.going = going
  }

  // Filled as far as it's come, or pulsing when its size isn't known; once
  // it's done, filled, then faded back to the row's own background
  fill(row, item, going) {
    const fill = row.fill
    if (going) {
      const known = item.total > 0
      fill.style.opacity = "1"
      fill.style.width = known ? `${Math.min(100, (item.received / item.total) * 100)}%` : "100%"
      fill.classList.toggle("animate-pulse", !known)
    } else if (row.going) {
      fill.classList.remove("animate-pulse")
      fill.style.width = "100%"
      fill.style.opacity = "0"
    }
  }

  button(iconName, label, onClick) {
    const button = document.createElement("button")
    button.type = "button"
    button.className = "btn btn-ghost btn-xs btn-square shrink-0 opacity-60 hover:opacity-100"
    button.title = label
    button.setAttribute("aria-label", label)
    button.append(this.icon(iconName))
    button.addEventListener("click", onClick)
    return button
  }

  icon(name) {
    return this.iconTargets.find((template) => template.dataset.icon === name).content.cloneNode(true)
  }
}

function send(action, details = {}) {
  sendToShell({ type: "downloads", action, ...details })
}

function statusFor(item) {
  switch (item.state) {
    case "progressing":
      return item.total > 0 ? `${size(item.received)} of ${size(item.total)}` : `${size(item.received)}…`
    case "completed":
      return item.missing ? "Deleted" : `${size(item.total || item.received)} · ${item.folder}`
    case "cancelled":
      return "Cancelled"
    default:
      return "Didn't finish"
  }
}

function size(bytes) {
  const units = ["B", "KB", "MB", "GB", "TB"]
  let value = Math.max(0, bytes || 0)
  let unit = 0
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000
    unit += 1
  }
  return `${unit && value < 10 ? value.toFixed(1) : Math.round(value)} ${units[unit]}`
}

function div(className) {
  const element = document.createElement("div")
  element.className = className
  return element
}

function text(words) {
  const span = document.createElement("span")
  span.textContent = words
  return span
}

function code(words) {
  const span = document.createElement("span")
  span.className = "font-mono text-base-content"
  span.textContent = words
  return span
}

function link(words, action) {
  const button = document.createElement("button")
  button.type = "button"
  button.className = "link link-hover text-info"
  button.textContent = words
  button.addEventListener("click", () => send(action))
  return button
}

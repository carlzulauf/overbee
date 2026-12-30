import { Controller } from "@hotwired/stimulus"
import { sendToShell } from "desktop"

const TOOLS = [["home", "Project"], ["rbbot", "rbbot"], ["terminal", "Terminal"], ["editor", "Editor"]]
// How wide the fade is, in pixels, at an edge with tabs beyond it
const FADE = 24

// The desktop app's tab strip. The shell calls window.overbeeTabStrip.update
// with its tabs, grouped by project, and each click asks the shell to switch,
// open or close one. A project's name, or a home tab, drags its group along
// the strip, and the shell keeps the order it's dropped in.
//
// A project's name, right-clicked, has the shell's menu for it (Move to New
// Window), and the × closes the strip's window, when the shell has windows;
// an older one has one window, which the × quits.
//
// Tabs that don't fit scroll sideways, under a fade on each side with more
// beyond it, by the narrow arrows either side, a mouse wheel or a trackpad.
// Scrolling only moves the strip: the tab shown stays as it was.
//
// state: { groups: [{ id, number, title, subtitle, local, home, active, tools: { tool => url },
//          tabs: [{ id, title, tool, active }] }], windows: bool }
//
// The downloads button slides in once the shell says there are downloads
// (window.overbeeTabStrip.downloads), bright while there's one I haven't
// looked at, with a pie behind it filling as the ones going come in, or a
// wedge going round while one's size isn't known. A click asks the shell to
// open their list under it. An older shell never says, and it stays hidden.
//
// downloads: { count, active, progress: 0..1 or null, unseen: bool }
export default class extends Controller {
  static targets = ["groups", "icon", "scroller", "scrollLeft", "scrollRight", "downloads", "downloadsButton", "downloadsPie"]
  // signed out, the strip is the title bar alone, and the shell holds its
  // tabs back until it's ready, once signed in (desktop/signed_out)
  static values = { signedOut: Boolean }

  connect() {
    if (this.signedOutValue) return
    window.overbeeTabStrip = { update: (state) => this.render(state), downloads: (state) => this.renderDownloads(state) }
    this.onWheel = (event) => this.wheel(event)
    this.element.addEventListener("wheel", this.onWheel, { passive: false })
    this.resizeObserver = new ResizeObserver(() => this.updateOverflow())
    this.resizeObserver.observe(this.scrollerTarget)
    this.resizeObserver.observe(this.groupsTarget)
    sendToShell({ type: "strip-ready" })
  }

  disconnect() {
    delete window.overbeeTabStrip
    this.element.removeEventListener("wheel", this.onWheel)
    this.resizeObserver?.disconnect()
    clearTimeout(this.pieTimer)
  }

  scrollTabsLeft() {
    this.scrollerTarget.scrollBy({ left: -this.scrollStep(), behavior: "smooth" })
  }

  scrollTabsRight() {
    this.scrollerTarget.scrollBy({ left: this.scrollStep(), behavior: "smooth" })
  }

  // Most of what shows, so a tab cut off at the edge comes fully into view
  scrollStep() {
    return Math.max(80, this.scrollerTarget.clientWidth * 0.75)
  }

  // A wheel's up and down scrolls the strip sideways, as a trackpad's
  // sideways swipe does already
  wheel(event) {
    if (event.ctrlKey) return // pinch to zoom
    const scroller = this.scrollerTarget
    if (scroller.scrollWidth <= scroller.clientWidth) return
    const delta = Math.abs(event.deltaX) > Math.abs(event.deltaY) ? event.deltaX : event.deltaY
    if (!delta) return
    event.preventDefault()
    // lines or pages, from some mice, rather than pixels
    const scale = event.deltaMode === WheelEvent.DOM_DELTA_LINE ? 16
      : event.deltaMode === WheelEvent.DOM_DELTA_PAGE ? scroller.clientWidth : 1
    scroller.scrollLeft += delta * scale
  }

  // Shows the arrows, and fades the edges, only where there's more to scroll to
  updateOverflow() {
    const scroller = this.scrollerTarget
    const max = scroller.scrollWidth - scroller.clientWidth
    const overflowing = max > 1
    const atStart = scroller.scrollLeft <= 1
    const atEnd = scroller.scrollLeft >= max - 1
    this.scrollLeftTarget.hidden = !overflowing
    this.scrollRightTarget.hidden = !overflowing
    this.scrollLeftTarget.disabled = atStart
    this.scrollRightTarget.disabled = atEnd
    scroller.style.setProperty("--fade-left", overflowing && !atStart ? `${FADE}px` : "0px")
    scroller.style.setProperty("--fade-right", overflowing && !atEnd ? `${FADE}px` : "0px")
  }

  newTab() {
    sendToShell({ type: "action", action: "new_tab" })
  }

  quit() {
    sendToShell({ type: "action", action: this.windows ? "close_window" : "quit" })
  }

  // The strip's own empty space, not its buttons, is the title bar's. The
  // move starts once the pointer drags, not on the press: the window manager's
  // grab would swallow the clicks, and a double click wouldn't maximize.
  drag(event) {
    if (event.button !== 0 || event.target.closest("button")) return
    event.preventDefault()
    const { screenX: startX, screenY: startY } = event
    const move = (e) => {
      if (Math.abs(e.screenX - startX) < 4 && Math.abs(e.screenY - startY) < 4) return
      stop()
      sendToShell({ type: "action", action: "move_window", x: e.screenX, y: e.screenY })
    }
    const stop = () => {
      window.removeEventListener("mousemove", move)
      window.removeEventListener("mouseup", stop)
    }
    window.addEventListener("mousemove", move)
    window.addEventListener("mouseup", stop)
  }

  maximize(event) {
    if (event.target.closest("button")) return
    sendToShell({ type: "action", action: "maximize" })
  }

  fullscreen() {
    sendToShell({ type: "action", action: "fullscreen" })
  }

  // The shell opens the list under the button, or closes it, as it's open
  toggleDownloads() {
    const { x, y, width, height } = this.downloadsButtonTarget.getBoundingClientRect()
    sendToShell({ type: "downloads", action: "toggle", rect: { x, y, width, height } })
  }

  renderDownloads({ count = 0, active = 0, progress = null, unseen = false } = {}) {
    const shown = count > 0
    this.downloadsTarget.toggleAttribute("data-shown", shown)
    this.downloadsTarget.inert = !shown
    const button = this.downloadsButtonTarget
    button.classList.toggle("text-info", unseen)
    button.classList.toggle("bg-info/15", unseen)
    button.classList.toggle("opacity-60", !unseen)
    button.title = unseen ? "Downloads: new" : "Downloads"
    button.setAttribute("aria-label", button.title)
    this.renderPie(active, progress)
  }

  // Shown while any are going, filled as they come in; once they're done,
  // full, then gone
  renderPie(active, progress) {
    const pie = this.downloadsPieTarget
    clearTimeout(this.pieTimer)
    if (active) {
      this.pieShown = true
      pie.classList.remove("opacity-0")
      pie.classList.toggle("animate-spin", progress === null)
      pie.style.background = pieBackground(progress === null ? 0.25 : progress)
    } else if (this.pieShown) {
      this.pieShown = false
      pie.classList.remove("animate-spin")
      pie.style.background = pieBackground(1)
      this.pieTimer = setTimeout(() => pie.classList.add("opacity-0"), 300)
    }
  }

  render(state) {
    this.windows = state.windows === true
    const close = this.element.querySelector('[data-action~="desktop-tabs#quit"]')
    if (close) {
      close.title = this.windows ? "Close window" : "Quit"
      close.setAttribute("aria-label", close.title)
    }
    // Drawn again, the strip stays where it was scrolled to, unless another
    // tab's been shown, which it brings into view
    const scrollLeft = this.scrollerTarget.scrollLeft
    this.groupsTarget.replaceChildren(...state.groups.map((group) => this.group(group)))
    this.scrollerTarget.scrollLeft = scrollLeft
    const activeTab = state.groups.flatMap((group) => group.tabs).find((tab) => tab.active)?.id
    if (activeTab !== this.activeTab) this.revealActive()
    this.activeTab = activeTab
    this.updateOverflow()
  }

  // Scrolls the shown tab's group into view, clear of the fades
  revealActive() {
    const active = this.groupsTarget.querySelector("[data-active]")
    if (!active) return
    const scroller = this.scrollerTarget
    const view = scroller.getBoundingClientRect()
    const rect = active.getBoundingClientRect()
    if (rect.left < view.left + FADE) scroller.scrollLeft -= view.left + FADE - rect.left
    else if (rect.right > view.right - FADE) scroller.scrollLeft += rect.right - (view.right - FADE)
  }

  group(group) {
    const box = element("div", `flex shrink-0 items-center gap-1 rounded-field px-1 py-0.5 ${group.active ? "bg-base-100 shadow-sm" : ""}`)
    if (group.active) box.dataset.active = ""
    box.dataset.group = group.id
    if (group.home) {
      for (const tab of group.tabs) box.append(this.homeTab(tab, box))
      return box
    }

    const name = element("button", "btn btn-ghost btn-xs max-w-48 truncate font-semibold normal-case")
    name.type = "button"
    name.title = group.number ? `${group.number}. ${group.title}@${group.subtitle}` : `${group.title}@${group.subtitle}`
    // A project on another machine says which, as projectName@host
    name.textContent = group.local === false && group.subtitle ? `${group.title}@${group.subtitle}` : group.title
    name.addEventListener("click", () => sendToShell({ type: "action", action: "switch_group", group: group.id }))
    name.addEventListener("mousedown", (event) => this.reorder(event, box))
    name.addEventListener("contextmenu", (event) => {
      if (!this.windows) return
      event.preventDefault()
      sendToShell({ type: "action", action: "group_menu", group: group.id })
    })
    box.append(name)

    const pill = element("div", "join shrink-0 [--radius-field:9999px]")
    for (const [tool, label] of TOOLS) {
      const tab = group.tabs.find((tab) => tab.tool === tool)
      if (!tab && !group.tools[tool]) continue
      const button = element("button", `btn btn-xs join-item px-2 ${tab?.active ? "btn-primary" : tab ? "btn-soft" : "btn-ghost opacity-50"}`)
      button.type = "button"
      button.title = tab ? label : `Open ${label}`
      button.setAttribute("aria-label", button.title)
      button.append(this.icon(tool))
      button.addEventListener("click", () => sendToShell(tab
        ? { type: "action", action: "switch", tab: tab.id }
        : { type: "action", action: "open", url: group.tools[tool] }))
      pill.append(button)
    }
    box.append(pill)
    box.append(this.closeButton(`Close ${group.title}`, { type: "action", action: "close_group", group: group.id }))
    return box
  }

  // Drags a group along the strip, moving it among the others as the pointer
  // passes their middles; a press that doesn't move is still a click
  reorder(event, box) {
    if (event.button !== 0) return
    const startX = event.clientX
    let moved = false
    const move = (e) => {
      if (!moved && Math.abs(e.clientX - startX) < 5) return
      moved = true
      box.classList.add("opacity-60")
      const others = [...this.groupsTarget.children].filter((child) => child !== box)
      const before = others.find((child) => {
        const rect = child.getBoundingClientRect()
        return e.clientX < rect.left + rect.width / 2
      })
      if ((before ?? null) !== box.nextElementSibling) this.groupsTarget.insertBefore(box, before ?? null)
    }
    const up = () => {
      window.removeEventListener("mousemove", move)
      if (!moved) return
      box.classList.remove("opacity-60")
      if (!box.isConnected) return // the strip was drawn again under it
      const swallow = (e) => { e.stopPropagation(); e.preventDefault() }
      window.addEventListener("click", swallow, { capture: true, once: true })
      setTimeout(() => window.removeEventListener("click", swallow, { capture: true }))
      const index = [...this.groupsTarget.children].indexOf(box)
      sendToShell({ type: "action", action: "move_group", group: box.dataset.group, index })
    }
    window.addEventListener("mousemove", move)
    window.addEventListener("mouseup", up, { once: true })
  }

  homeTab(tab, group) {
    const box = element("div", "flex items-center")
    const button = element("button", `btn btn-xs max-w-48 truncate normal-case ${tab.active ? "btn-primary" : "btn-ghost"}`)
    button.type = "button"
    button.textContent = tab.title || "Overbee"
    button.title = tab.title
    button.addEventListener("click", () => sendToShell({ type: "action", action: "switch", tab: tab.id }))
    button.addEventListener("mousedown", (event) => this.reorder(event, group))
    box.append(button, this.closeButton(`Close ${tab.title}`, { type: "action", action: "close", tab: tab.id }))
    return box
  }

  closeButton(label, message) {
    const button = element("button", "btn btn-ghost btn-xs btn-square opacity-50 hover:opacity-100")
    button.type = "button"
    button.title = label
    button.setAttribute("aria-label", label)
    button.append(this.icon("close"))
    button.addEventListener("click", () => sendToShell(message))
    return button
  }

  // An icon from the page's templates, drawn by overbee (Icons)
  icon(name) {
    return this.iconTargets.find((template) => template.dataset.icon === name).content.cloneNode(true)
  }
}

// A pie of the info colour, filled to turn (0..1) over a faint ring of it
function pieBackground(turn) {
  const filled = "color-mix(in oklab, var(--color-info) 45%, transparent)"
  const rest = "color-mix(in oklab, var(--color-info) 12%, transparent)"
  return `conic-gradient(${filled} ${turn}turn, ${rest} 0)`
}

function element(tag, className) {
  const node = document.createElement(tag)
  node.className = className
  return node
}

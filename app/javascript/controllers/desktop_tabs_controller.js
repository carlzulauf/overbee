import { Controller } from "@hotwired/stimulus"
import { sendToShell } from "desktop"

const TOOLS = [["home", "Project"], ["rbbot", "rbbot"], ["terminal", "Terminal"], ["editor", "Editor"]]

// The desktop app's tab strip. The shell calls window.overbeeTabStrip.update
// with its tabs, grouped by project, and each click asks the shell to switch,
// open or close one. A project's name, or a home tab, drags its group along
// the strip, and the shell keeps the order it's dropped in.
//
// A project's name, right-clicked, has the shell's menu for it (Move to New
// Window), and the × closes the strip's window, when the shell has windows;
// an older one has one window, which the × quits.
//
// state: { groups: [{ id, number, title, subtitle, local, home, active, tools: { tool => url },
//          tabs: [{ id, title, tool, active }] }], windows: bool }
export default class extends Controller {
  static targets = ["groups", "icon"]
  // signed out, the strip is the title bar alone, and the shell holds its
  // tabs back until it's ready, once signed in (desktop/signed_out)
  static values = { signedOut: Boolean }

  connect() {
    if (this.signedOutValue) return
    window.overbeeTabStrip = { update: (state) => this.render(state) }
    sendToShell({ type: "strip-ready" })
  }

  disconnect() {
    delete window.overbeeTabStrip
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

  render(state) {
    this.windows = state.windows === true
    const close = this.element.querySelector('[data-action~="desktop-tabs#quit"]')
    if (close) {
      close.title = this.windows ? "Close window" : "Quit"
      close.setAttribute("aria-label", close.title)
    }
    this.groupsTarget.replaceChildren(...state.groups.map((group) => this.group(group)))
    this.groupsTarget.querySelector("[data-active]")?.scrollIntoView({ inline: "nearest", block: "nearest" })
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

function element(tag, className) {
  const node = document.createElement(tag)
  node.className = className
  return node
}

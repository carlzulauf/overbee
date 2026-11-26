import { Controller } from "@hotwired/stimulus"
import { sendToShell } from "desktop"

const TOOLS = [["rbbot", "rbbot"], ["terminal", "Terminal"], ["editor", "Editor"]]

// The desktop app's tab strip. The shell calls window.overbeeTabStrip.update
// with its tabs, grouped by project, and each click asks the shell to switch,
// open or close one.
//
// state: { groups: [{ id, number, title, subtitle, home, active, tools: { tool => url },
//          tabs: [{ id, title, tool, active }] }] }
export default class extends Controller {
  static targets = ["groups", "icon"]

  connect() {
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
    sendToShell({ type: "action", action: "quit" })
  }

  // The strip's own empty space, not its buttons, is the title bar's
  drag(event) {
    if (event.button !== 0 || event.target.closest("button")) return
    event.preventDefault()
    sendToShell({ type: "action", action: "move_window", x: event.screenX, y: event.screenY })
  }

  maximize(event) {
    if (event.target.closest("button")) return
    sendToShell({ type: "action", action: "maximize" })
  }

  fullscreen() {
    sendToShell({ type: "action", action: "fullscreen" })
  }

  render(state) {
    this.groupsTarget.replaceChildren(...state.groups.map((group) => this.group(group)))
    this.groupsTarget.querySelector("[data-active]")?.scrollIntoView({ inline: "nearest", block: "nearest" })
  }

  group(group) {
    const box = element("div", `flex shrink-0 items-center gap-1 rounded-field px-1 py-0.5 ${group.active ? "bg-base-100 shadow-sm" : ""}`)
    if (group.active) box.dataset.active = ""
    if (group.home) {
      for (const tab of group.tabs) box.append(this.homeTab(tab))
      return box
    }

    const name = element("button", "btn btn-ghost btn-xs max-w-48 truncate font-semibold normal-case")
    name.type = "button"
    name.title = group.number ? `${group.number}. ${group.title}@${group.subtitle}` : `${group.title}@${group.subtitle}`
    name.textContent = group.title
    name.addEventListener("click", () => sendToShell({ type: "action", action: "switch_group", group: group.id }))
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

  homeTab(tab) {
    const box = element("div", "flex items-center")
    const button = element("button", `btn btn-xs max-w-48 truncate normal-case ${tab.active ? "btn-primary" : "btn-ghost"}`)
    button.type = "button"
    button.textContent = tab.title || "Overbee"
    button.title = tab.title
    button.addEventListener("click", () => sendToShell({ type: "action", action: "switch", tab: tab.id }))
    box.append(button, this.closeButton(`Close ${tab.title}`, { type: "action", action: "close", tab: tab.id }))
    return box
  }

  closeButton(label, message) {
    const button = element("button", "btn btn-ghost btn-xs btn-square opacity-50 hover:opacity-100")
    button.type = "button"
    button.title = label
    button.setAttribute("aria-label", label)
    button.textContent = "×"
    button.addEventListener("click", () => sendToShell(message))
    return button
  }

  icon(tool) {
    return this.iconTargets.find((template) => template.dataset.tool === tool).content.cloneNode(true)
  }
}

function element(tag, className) {
  const node = document.createElement(tag)
  node.className = className
  return node
}

// The way to the desktop app's shell (desktop/), when a page is in it: its
// preload (desktop/preload.js) sets window.overbeeDesktop before any page
// script runs, and takes messages, as JSON, on window.overbeeShell. The
// WebKit app it was took them on the overbee message handler.
export const desktop = window.overbeeDesktop === true

export function sendToShell(message) {
  if (!desktop) return false
  const shell = window.overbeeShell ?? window.webkit?.messageHandlers?.overbee
  shell?.postMessage(JSON.stringify(message))
}

function json(id) {
  const element = document.getElementById(id)
  return element ? JSON.parse(element.textContent) : null
}

// Each page says which project and tool it is, which the shell groups its
// tabs by, and the desktop shortcuts, which the shell takes for itself
function announce() {
  sendToShell({ type: "page", page: json("overbee-page"), title: document.title })
  const shortcuts = json("overbee-shortcuts")
  if (shortcuts?.platform === "desktop") sendToShell({ type: "bindings", bindings: shortcuts.bindings })
}

// A project's tool, or a terminal, gets a tab of its own, which the shell
// opens as it sees the page go there, so Turbo doesn't swap it in here
const TOOL_PATH = /^\/hosts\/[^/]+\/(projects|sessions)\//

if (desktop) {
  document.documentElement.dataset.desktop = ""
  document.addEventListener("turbo:click", (event) => {
    const url = new URL(event.detail.url, location.href)
    if (url.origin !== location.origin || !TOOL_PATH.test(url.pathname)) return
    // rbbot's own chats stay in its tab, as Turbo has them; from another
    // tool, like the project's Review buttons, they go to rbbot's tab
    const page = json("overbee-page")
    const rbbot = page?.tools?.rbbot
    if (page?.tool === "rbbot" && rbbot && (url.pathname === rbbot || url.pathname.startsWith(`${rbbot}/`))) return
    event.preventDefault()
  })
  document.addEventListener("turbo:load", announce)
  // The terminal and editor pages are full loads Turbo may not announce
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", announce, { once: true })
  else announce()
}

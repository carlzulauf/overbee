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

if (desktop) {
  document.documentElement.dataset.desktop = ""
  // The shell picks the tab a link belongs in, this one or another, as it
  // sees the page go there, so Turbo never swaps a page in here itself.
  // Links in a Turbo frame still load in it.
  document.addEventListener("turbo:click", (event) => event.preventDefault())
  document.addEventListener("turbo:load", announce)
  // The terminal and editor pages are full loads Turbo may not announce
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", announce, { once: true })
  else announce()
}

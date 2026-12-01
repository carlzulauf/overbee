// Every frame of the desktop app's views, before any page script runs:
// window.overbeeDesktop says a page is in the app, and window.overbeeShell
// takes its messages, as JSON (app/javascript/desktop.js). An overbee older
// than this app posts them to webkit.messageHandlers, as WebKit took them.
const { contextBridge, ipcRenderer } = require("electron")

const post = (message) => ipcRenderer.send("overbee", String(message))
contextBridge.exposeInMainWorld("overbeeDesktop", true)
contextBridge.exposeInMainWorld("overbeeShell", { postMessage: post })
contextBridge.exposeInMainWorld("webkit", { messageHandlers: { overbee: { postMessage: post } } })

// What a navigation came from, which Chromium doesn't tell the shell: a
// click (a link followed, rather than a page that went off by itself), or a
// form the page posted itself, not Turbo, which goes through as it is
window.addEventListener("click", (event) => {
  if (event.isTrusted) ipcRenderer.send("overbee-gesture", "click")
}, true)
// What has the page's focus, a terminal or the editor's frame, so keys the
// shell would take, like Ctrl+Q or Ctrl+W, go to it instead. The top
// frame's, as it changes.
if (window === window.top) {
  let focused = null
  const update = () => {
    const active = document.activeElement
    const now = active?.closest?.(".terminal-screen") ? "terminal"
      : active?.matches?.("iframe[data-editor-target=frame]") ? "editor" : null
    if (now === focused) return
    focused = now
    ipcRenderer.send("overbee-focus", now)
  }
  window.addEventListener("focusin", update, true)
  // focus is on the body between one element's blur and the next's focus
  window.addEventListener("focusout", () => setTimeout(update), true)
  // and focus going into a frame, the editor's, blurs this one's window
  window.addEventListener("blur", () => setTimeout(update))
  document.addEventListener("turbo:load", update)
}
window.addEventListener("submit", (event) => {
  if (event.defaultPrevented || !(event.target instanceof HTMLFormElement)) return
  const form = event.target
  const method = (event.submitter?.getAttribute("formmethod") || form.method || "get").toLowerCase()
  if (method !== "get" && method !== "dialog") {
    const action = event.submitter?.getAttribute("formaction") || form.action || location.href
    ipcRenderer.send("overbee-gesture", "post", new URL(action, location.href).href)
  }
})

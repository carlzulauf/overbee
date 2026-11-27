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
window.addEventListener("submit", (event) => {
  if (event.defaultPrevented || !(event.target instanceof HTMLFormElement)) return
  const form = event.target
  const method = (event.submitter?.getAttribute("formmethod") || form.method || "get").toLowerCase()
  if (method !== "get" && method !== "dialog") {
    const action = event.submitter?.getAttribute("formaction") || form.action || location.href
    ipcRenderer.send("overbee-gesture", "post", new URL(action, location.href).href)
  }
})

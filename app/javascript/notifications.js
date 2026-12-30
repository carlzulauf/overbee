// Notifications, as a chat's model is done (ChatNotification): a Turbo
// Stream action, notify, on the notifications stream. In the desktop app,
// only its tab strip has the stream, and hands each to the shell, which
// shows it (desktop/main.js). In a browser, every page has it, and one of
// them shows it, once permission's given (notify_toggle_controller.js),
// even when it's the chat's own.
import { Turbo } from "@hotwired/turbo-rails"
import { desktop, sendToShell } from "desktop"

const CLAIM_MS = 60_000

Turbo.StreamActions.notify = function () {
  const { id, tag, title, body, url } = this.dataset
  if (!id || !title) return
  const notification = { id, tag, title, body, url }
  if (desktop) sendToShell({ type: "notify", ...notification })
  else showInBrowser(notification)
}

export function browserCanNotify() {
  return "Notification" in window && window.isSecureContext
}

async function showInBrowser(notification) {
  if (!browserCanNotify() || Notification.permission !== "granted") return
  // Every tab of overbee gets it, and the first to claim it shows it
  const show = () => claim(notification.id) && display(notification)
  if (navigator.locks) await navigator.locks.request("overbee-notify", show)
  else show()
}

// Whether this tab's the first to claim the notification
function claim(id) {
  const key = `overbee-notified:${id}`
  try {
    if (localStorage.getItem(key)) return false
    localStorage.setItem(key, "1")
    setTimeout(() => localStorage.removeItem(key), CLAIM_MS)
  } catch {
    // storage refused: each tab shows it, which its tag folds into one
  }
  return true
}

function display({ tag, title, body, url }) {
  try {
    const shown = new Notification(title, { body, tag, icon: "/icon-192.png" })
    shown.onclick = () => {
      window.focus()
      if (url && location.pathname !== url) Turbo.visit(url)
      shown.close()
    }
  } catch {
    // a browser that only notifies from a service worker, as Android's
  }
}

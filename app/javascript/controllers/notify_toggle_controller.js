import { Controller } from "@hotwired/stimulus"
import { desktop } from "desktop"
import { browserCanNotify } from "notifications"

// A chat's Notify when done switch (ChatNotifyItemComponent). The desktop
// app always shows them; a browser only once I've allowed it, which
// switching it on asks for. While it's on and they can't be shown here,
// the hint says why, with a button to ask again when the browser can.
export default class extends Controller {
  static targets = ["toggle", "hint"]

  connect() {
    this.update()
  }

  ask() {
    if (this.toggleTarget.checked) this.requestPermission()
    this.update()
  }

  requestPermission() {
    if (desktop || !browserCanNotify() || Notification.permission !== "default") return
    Notification.requestPermission().then(() => this.update())
  }

  update() {
    const hint = this.problem()
    this.hintTarget.hidden = !hint
    this.hintTarget.replaceChildren()
    if (!hint) return
    this.hintTarget.append(hint)
    if (browserCanNotify() && Notification.permission === "default") {
      const button = document.createElement("button")
      button.type = "button"
      button.className = "link ml-1"
      button.textContent = "Allow"
      button.addEventListener("click", (event) => {
        event.preventDefault()
        this.requestPermission()
      })
      this.hintTarget.append(button)
    }
  }

  // Why it can't notify here, while it's on
  problem() {
    if (desktop || !this.toggleTarget.checked) return null
    if (!browserCanNotify()) return "This browser can't show notifications from this address."
    if (Notification.permission === "denied") return "Blocked by this browser. Allow notifications for this site in its settings."
    if (Notification.permission === "default") return "Not allowed in this browser yet."
    return null
  }
}

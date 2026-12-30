import { Controller } from "@hotwired/stimulus"
import { desktop } from "desktop"
import { browserCanNotify } from "notifications"

// A button that asks the browser to allow notifications, saying instead
// when they're allowed or blocked. Hidden in the desktop app, which needn't ask.
export default class extends Controller {
  static targets = ["button"]

  connect() {
    this.update()
  }

  request() {
    if (!browserCanNotify() || Notification.permission !== "default") return
    Notification.requestPermission().then(() => this.update())
  }

  update() {
    const button = this.buttonTarget
    button.hidden = desktop
    if (!browserCanNotify()) [button.textContent, button.disabled] = ["Can't notify from this address", true]
    else if (Notification.permission === "granted") [button.textContent, button.disabled] = ["Allowed in this browser", true]
    else if (Notification.permission === "denied") [button.textContent, button.disabled] = ["Blocked in this browser's settings", true]
  }
}

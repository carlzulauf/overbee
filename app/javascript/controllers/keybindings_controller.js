import { Controller } from "@hotwired/stimulus"
import { comboFor, pause, payload, updateBindings } from "shortcuts"
import { sendToShell } from "desktop"

// The settings page's shortcuts: clicking one records the next key press
// as its combo, Backspace unbinds it and Escape leaves it. The server checks
// each one again (KeybindingsController).
export default class extends Controller {
  static targets = ["combo", "error"]
  static values = { url: String, reserved: Array }

  disconnect() {
    this.stop()
  }

  record(event) {
    this.stop()
    this.button = event.currentTarget
    this.previous = this.button.textContent
    this.button.textContent = "Press keys…"
    this.button.classList.add("btn-active")
    this.listener = (keyEvent) => this.pressed(keyEvent)
    window.addEventListener("keydown", this.listener, true)
    pause(true)
    // the desktop app's shell lets every key through to the page until it's done
    sendToShell({ type: "recording", on: true })
  }

  pressed(event) {
    const combo = comboFor(event)
    if (!combo) return
    event.preventDefault()
    event.stopPropagation()
    const button = this.button
    if (combo === "Escape") return this.stop()
    this.stop(false)
    const value = combo === "Backspace" || combo === "Delete" ? "" : combo
    if (value && button.dataset.platform === "web" && this.reservedValue.includes(value)) {
      button.textContent = this.previous
      return this.showError(`Browsers keep ${value} for themselves`)
    }
    this.save(button, { combo: value }, this.previous)
  }

  reset(event) {
    this.stop()
    const button = this.comboTargets.find((target) =>
      target.dataset.platform === event.currentTarget.dataset.platform && target.dataset.actionId === event.currentTarget.dataset.actionId)
    this.save(button, { reset: "1" }, button.textContent)
  }

  async save(button, change, previous) {
    button.textContent = "…"
    const response = await fetch(this.urlValue, {
      method: "PATCH",
      headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content },
      body: JSON.stringify({ platform: button.dataset.platform, action_id: button.dataset.actionId, ...change }),
    })
    const body = await response.json().catch(() => ({ error: `Couldn't save (${response.status})` }))
    if (!response.ok) {
      button.textContent = previous
      return this.showError(body.error)
    }
    this.showError(null)
    for (const target of this.comboTargets) {
      const combo = body[target.dataset.platform]?.[target.dataset.actionId]
      target.textContent = combo || "—"
    }
    const platform = payload().platform
    updateBindings(body[platform])
    if (platform === "desktop") sendToShell({ type: "bindings", bindings: body.desktop })
  }

  stop(restore = true) {
    if (!this.button) return
    window.removeEventListener("keydown", this.listener, true)
    if (restore) this.button.textContent = this.previous
    this.button.classList.remove("btn-active")
    this.button = null
    pause(false)
    sendToShell({ type: "recording", on: false })
  }

  showError(message) {
    this.errorTarget.hidden = !message
    this.errorTarget.textContent = message || ""
  }
}

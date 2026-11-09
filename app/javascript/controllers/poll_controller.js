import RefreshSettings from "controllers/refresh_settings"

// Refreshes one host's turbo frame on demand, and on a timer when enabled
export default class extends RefreshSettings {
  static targets = ["frame"]

  connect() {
    this.schedule()
  }

  disconnect() {
    clearInterval(this.timer)
  }

  apply() {
    this.schedule()
    this.dispatch("changed")
  }

  // For refresh-all, which already knows what it changed
  configure({ enabled, seconds = this.seconds }) {
    this.toggleTarget.checked = enabled
    this.seconds = seconds
    this.schedule()
  }

  schedule() {
    clearInterval(this.timer)
    if (this.enabled) this.timer = setInterval(() => this.tick(), this.seconds * 1000)
  }

  tick() {
    if (!document.hidden) this.refresh()
  }

  // A slow host's request is left to finish, rather than restarted
  refresh() {
    if (!this.frameTarget.hasAttribute("busy")) this.frameTarget.reload()
  }

  // The server never sends `open`, so a morph would otherwise collapse these
  keepDisclosure(event) {
    if (event.detail.attributeName === "open") event.preventDefault()
  }
}

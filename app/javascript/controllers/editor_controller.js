import { Controller } from "@hotwired/stimulus"

// Waits for the host's editor server, then loads the editor into the frame
export default class extends Controller {
  static targets = ["status", "starting", "failed", "error", "frame"]
  static values = { startUrl: String, src: String }

  connect() {
    this.poll()
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  retry() {
    this.failedTarget.hidden = true
    this.startingTarget.hidden = false
    this.poll()
  }

  async poll() {
    let status
    try {
      const response = await fetch(this.startUrlValue, {
        method: "POST",
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content },
      })
      status = response.ok ? await response.json() : { state: "failed", error: `The editor couldn't start (${response.status})` }
    } catch {
      status = { state: "starting" } // overbee itself is restarting, or the network blinked
    }

    if (status.state === "ready") this.open()
    else if (status.state === "failed") this.fail(status.error)
    else this.timer = setTimeout(() => this.poll(), 1000)
  }

  open() {
    this.statusTarget.hidden = true
    this.frameTarget.hidden = false
    this.frameTarget.src = this.srcValue
    this.frameTarget.focus()
  }

  fail(error) {
    this.startingTarget.hidden = true
    this.failedTarget.hidden = false
    this.errorTarget.textContent = error
  }
}

import { Controller } from "@hotwired/stimulus"

// Waits for the host's editor server, then loads the editor into the frame,
// and goes back to overbee's pages when the editor asks
export default class extends Controller {
  static targets = ["status", "starting", "failed", "error", "frame"]
  static values = { startUrl: String, src: String, projectsUrl: String, terminalUrl: String, projectUrl: String, homeUrl: String }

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
        headers: { Accept: "application/json", "X-CSRF-Token": this.csrfToken },
      })
      // a CSRF token gone stale, as when the session was started again, is
      // fixed by the page once
      if (response.status === 422 && !sessionStorage.getItem("overbee-editor-reloaded")) {
        sessionStorage.setItem("overbee-editor-reloaded", "1")
        return location.reload()
      }
      status = response.ok ? await response.json() : { state: "failed", error: `The editor couldn't start (${response.status})` }
    } catch {
      status = { state: "starting" } // overbee itself is restarting, or the network blinked
    }

    sessionStorage.removeItem("overbee-editor-reloaded")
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

  // From editor_workbench.js, in the editor's page. Exit goes back to the
  // projects, stopping the host's editor server on the way. An editor server
  // started with the extension from before projects says sessions instead.
  async go(event) {
    if (event.origin !== location.origin || event.source !== this.frameTarget.contentWindow) return
    const where = event.data?.overbee
    const url = {
      projects: this.projectsUrlValue,
      sessions: this.projectsUrlValue,
      home: this.homeUrlValue,
      project: this.projectUrlValue,
      terminal: this.terminalUrlValue,
      exit: this.projectsUrlValue,
    }[where]
    if (!url) return
    // VS Code asks before closing just after a key, as with ctrl+w, which
    // would be the Enter that ran the command. A frame that's removed isn't
    // asked, and keeps unsaved changes as it would on close.
    this.frameTarget.remove()
    if (where === "exit") {
      await fetch(this.startUrlValue, { method: "DELETE", keepalive: true, headers: { "X-CSRF-Token": this.csrfToken } }).catch(() => {})
    }
    location.assign(url)
  }

  get csrfToken() {
    return document.querySelector("meta[name=csrf-token]")?.content
  }

  fail(error) {
    this.startingTarget.hidden = true
    this.failedTarget.hidden = false
    this.errorTarget.textContent = error
  }
}

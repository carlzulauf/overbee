import { Controller } from "@hotwired/stimulus"

// A widget that shows what it last had, and refreshes it in its frame: as
// the page opens, if what it has is stale, and every so many seconds while
// auto-refresh is on, the server refreshing only what's stale by then
// (url), or all of it, as ↻ asks (forceUrl). The old contents stay up while
// the frame's busy, which the widget's card shows.
export default class extends Controller {
  static targets = ["frame"]
  static values = { url: String, forceUrl: String, stale: Boolean, auto: Boolean, seconds: Number }

  connect() {
    if (this.staleValue) this.load(this.urlValue)
    if (this.autoValue && this.secondsValue > 0) {
      this.timer = setInterval(() => this.tick(), this.secondsValue * 1000)
    }
  }

  disconnect() {
    clearInterval(this.timer)
  }

  tick() {
    if (!document.hidden) this.load(this.urlValue)
  }

  refresh() {
    this.load(this.forceUrlValue)
  }

  // A refresh under way is left to finish, rather than started again
  load(url) {
    const frame = this.frameTarget
    if (frame.hasAttribute("busy")) return
    if (frame.getAttribute("src") === url) frame.reload()
    else frame.src = url
  }
}

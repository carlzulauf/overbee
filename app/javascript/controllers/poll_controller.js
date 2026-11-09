import { Controller } from "@hotwired/stimulus"

// Keeps a turbo frame fresh while the page is visible
export default class extends Controller {
  static values = { url: String, interval: { type: Number, default: 5000 } }

  connect() {
    this.timer = setInterval(() => this.refresh(), this.intervalValue)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  refresh() {
    if (document.hidden) return
    if (this.element.src) this.element.reload()
    else this.element.src = this.urlValue
  }
}

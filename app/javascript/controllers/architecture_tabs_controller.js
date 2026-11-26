import { Controller } from "@hotwired/stimulus"

// Panels behind a row of tabs, one shown at a time, with the arrow keys
// moving between tabs
export default class extends Controller {
  static targets = ["tab", "panel"]

  connect() {
    this.select(Math.max(this.tabTargets.findIndex(tab => tab.getAttribute("aria-selected") === "true"), 0))
  }

  choose({ currentTarget }) {
    this.select(this.tabTargets.indexOf(currentTarget))
  }

  key(event) {
    const step = { ArrowRight: 1, ArrowLeft: -1 }[event.key]
    if (!step) return
    event.preventDefault()
    const index = (this.tabTargets.indexOf(event.currentTarget) + step + this.tabTargets.length) % this.tabTargets.length
    this.select(index)
    this.tabTargets[index].focus()
  }

  select(index) {
    this.tabTargets.forEach((tab, i) => {
      tab.setAttribute("aria-selected", String(i === index))
      tab.tabIndex = i === index ? 0 : -1
    })
    this.panelTargets.forEach((panel, i) => panel.hidden = i !== index)
  }
}

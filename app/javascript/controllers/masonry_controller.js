import { Controller } from "@hotwired/stimulus"

// Packs a grid's cards up against those above them, as a project page's
// widgets: the grid's rows are a pixel each, and each card spans as many as
// it's tall, plus the gap, so one a column wide fits under another beside a
// taller, wider one. Measured again as a card's size changes, as a lazy
// widget loads or a list is replaced. Without it, they're a grid of rows.
export default class extends Controller {
  connect() {
    this.gap = parseFloat(getComputedStyle(this.element).rowGap) || 0
    this.element.style.gridAutoRows = "1px"
    this.element.style.rowGap = "0px"
    this.resizes = new ResizeObserver((entries) => entries.forEach((entry) => this.fit(entry.target)))
    this.children = new MutationObserver(() => this.observe())
    this.children.observe(this.element, { childList: true })
    this.observe()
  }

  disconnect() {
    this.resizes.disconnect()
    this.children.disconnect()
    this.element.style.gridAutoRows = ""
    this.element.style.rowGap = ""
  }

  observe() {
    for (const card of this.element.children) {
      this.resizes.observe(card)
      this.fit(card)
    }
  }

  fit(card) {
    const height = card.getBoundingClientRect().height
    card.style.gridRowEnd = `span ${Math.max(1, Math.ceil(height + this.gap))}`
  }
}

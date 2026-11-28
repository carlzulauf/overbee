import { Controller } from "@hotwired/stimulus"

// A page's contents down the side, marking the section on screen
export default class extends Controller {
  static targets = ["section", "link"]

  connect() {
    this.spy = new IntersectionObserver(entries => this.follow(entries), { rootMargin: "-10% 0px -70% 0px" })
    this.sectionTargets.forEach(section => this.spy.observe(section))
  }

  disconnect() {
    this.spy?.disconnect()
  }

  follow(entries) {
    const shown = entries.find(entry => entry.isIntersecting)
    if (!shown) return
    this.linkTargets.forEach(link => {
      const current = link.getAttribute("href") === `#${shown.target.id}`
      link.toggleAttribute("aria-current", current)
      if (current) link.scrollIntoView?.({ block: "nearest", inline: "nearest" })
    })
  }
}

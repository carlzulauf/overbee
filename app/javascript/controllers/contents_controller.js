import { Controller } from "@hotwired/stimulus"

// The architecture page's contents: marks the link of the section that's
// in view, as data-lit says to its classes, and keeps it in sight in the
// strip, which scrolls sideways on a phone. Only the strip scrolls, so the
// page's own scrolling to a section isn't interrupted.
export default class extends Controller {
  static targets = ["link", "strip"]

  connect() {
    this.observer = new IntersectionObserver((entries) => this.seen(entries), { rootMargin: "-20% 0px -70% 0px" })
    this.linkTargets.forEach((link) => {
      const section = document.getElementById(link.hash.slice(1))
      if (section) this.observer.observe(section)
    })
  }

  disconnect() {
    this.observer?.disconnect()
  }

  seen(entries) {
    const entry = entries.find((entry) => entry.isIntersecting)
    if (!entry) return
    this.linkTargets.forEach((link) => {
      const current = link.hash === `#${entry.target.id}`
      link.toggleAttribute("data-lit", current)
      if (current) this.reveal(link)
    })
  }

  reveal(link) {
    const strip = this.hasStripTarget ? this.stripTarget : this.element
    if (strip.scrollWidth <= strip.clientWidth) return
    strip.scrollTo({ left: link.offsetLeft - (strip.clientWidth - link.offsetWidth) / 2, behavior: "smooth" })
  }
}

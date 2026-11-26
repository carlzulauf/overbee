import { Controller } from "@hotwired/stimulus"

// The /architecture page: the contents follow the chapter on screen,
// chapters fade in as they're reached, figures count up, and the diagrams'
// endless animations stand still for anyone who'd rather have less motion.
export default class extends Controller {
  static targets = ["chapter", "link", "count"]

  connect() {
    this.reduced = matchMedia("(prefers-reduced-motion: reduce)").matches
    this.element.dataset.js = ""
    if (this.reduced) this.element.querySelectorAll("svg").forEach(svg => svg.pauseAnimations?.())

    this.spy = new IntersectionObserver(entries => this.follow(entries), { rootMargin: "-20% 0px -70% 0px" })
    this.reveal = new IntersectionObserver(entries => this.appear(entries), { rootMargin: "0px 0px -10% 0px" })
    this.chapterTargets.forEach(chapter => {
      this.spy.observe(chapter)
      this.reveal.observe(chapter)
    })
    this.counter = new IntersectionObserver(entries => this.countUp(entries), { threshold: 0.6 })
    this.countTargets.forEach(count => this.counter.observe(count))
  }

  disconnect() {
    this.spy?.disconnect()
    this.reveal?.disconnect()
    this.counter?.disconnect()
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

  appear(entries) {
    entries.forEach(entry => {
      if (!entry.isIntersecting) return
      entry.target.classList.add("is-visible")
      this.reveal.unobserve(entry.target)
    })
  }

  // From 0 to the figure the page was given, which stays put without JS
  countUp(entries) {
    entries.forEach(entry => {
      if (!entry.isIntersecting) return
      this.counter.unobserve(entry.target)
      const target = Number(entry.target.dataset.value)
      if (this.reduced || !Number.isFinite(target)) return
      const started = performance.now()
      const duration = 900
      const tick = now => {
        const progress = Math.min((now - started) / duration, 1)
        const eased = 1 - Math.pow(1 - progress, 3)
        entry.target.textContent = Math.round(target * eased).toLocaleString()
        if (progress < 1) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    })
  }
}

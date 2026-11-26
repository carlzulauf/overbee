import { Controller } from "@hotwired/stimulus"

// A diagram that walks through its steps, one caption at a time. Anything in
// it with data-steps ("2 3") is lit on those steps, counting from 1, and its
// travelling dots set off again; anything with data-from is shown from that
// step on, as a log fills. It plays by itself while it's on screen, unless
// motion is reduced, and stops for good once someone steps through it.
export default class extends Controller {
  static targets = ["caption", "dot", "play", "counter"]
  static values = { interval: { type: Number, default: 3600 } }

  connect() {
    this.reduced = matchMedia("(prefers-reduced-motion: reduce)").matches
    this.index = 0
    this.show(0)
    this.watch = new IntersectionObserver(([entry]) => {
      if (entry.isIntersecting && !this.reduced && !this.touched) this.start()
      else if (!entry.isIntersecting) this.pause()
    }, { threshold: 0.4 })
    this.watch.observe(this.element)
  }

  disconnect() {
    this.pause()
    this.watch?.disconnect()
  }

  get count() {
    return this.captionTargets.length
  }

  next() {
    this.hold()
    this.show((this.index + 1) % this.count)
  }

  previous() {
    this.hold()
    this.show((this.index - 1 + this.count) % this.count)
  }

  go({ params: { index } }) {
    this.hold()
    this.show(index)
  }

  toggle() {
    this.touched = true
    this.timer ? this.pause() : this.start()
  }

  // Stepping by hand stops the autoplay
  hold() {
    this.touched = true
    this.pause()
  }

  start() {
    if (this.timer) return
    this.timer = setInterval(() => this.show((this.index + 1) % this.count), this.intervalValue)
    this.playTargets.forEach(button => button.setAttribute("aria-pressed", "true"))
  }

  pause() {
    clearInterval(this.timer)
    this.timer = null
    this.playTargets.forEach(button => button.setAttribute("aria-pressed", "false"))
  }

  show(index) {
    this.index = index
    const step = index + 1
    this.element.querySelectorAll("[data-steps]").forEach(element => {
      const lit = element.dataset.steps.split(" ").includes(String(step))
      element.classList.toggle("is-lit", lit)
      element.classList.toggle("is-dim", !lit)
      if (lit) element.querySelectorAll("animateMotion, animate").forEach(animation => {
        try { animation.beginElement() } catch {}
      })
    })
    this.element.querySelectorAll("[data-from]").forEach(element => {
      element.classList.toggle("is-shown", step >= Number(element.dataset.from))
    })
    this.captionTargets.forEach((caption, i) => {
      caption.classList.toggle("is-off", i !== index)
      caption.toggleAttribute("aria-hidden", i !== index)
    })
    this.dotTargets.forEach((dot, i) => dot.toggleAttribute("aria-current", i === index))
    this.counterTargets.forEach(counter => counter.textContent = `${step} / ${this.count}`)
  }
}

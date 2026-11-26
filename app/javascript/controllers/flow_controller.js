import { Controller } from "@hotwired/stimulus"

// A flow chart that plays its steps, on the architecture page. Each caption
// is a step, in order, and each part (data-flow-steps="2 3") is lit while
// the step is one of its, and dimmed otherwise, as data-lit says to its
// classes. Step 0 is the whole chart, every part lit.
//
// It plays by itself the first time it's mostly in view, unless the device
// asks for reduced motion, looping through the overview. Pressing a step,
// Next or Back pauses it there; Play goes on.
export default class extends Controller {
  static targets = ["part", "caption", "toggle", "counter"]
  static values = { interval: { type: Number, default: 3200 } }

  connect() {
    this.step = 0
    this.render()
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) return
    this.observer = new IntersectionObserver((entries) => {
      if (!entries.some((entry) => entry.isIntersecting)) return
      this.observer.disconnect()
      this.play()
    }, { threshold: 0.35 })
    this.observer.observe(this.element)
  }

  disconnect() {
    this.observer?.disconnect()
    this.pause()
  }

  toggle() {
    this.playing ? this.pause() : this.play()
  }

  play() {
    if (this.playing) return
    this.advance()
    this.timer = setInterval(() => this.advance(), this.intervalValue)
    this.render()
  }

  pause() {
    clearInterval(this.timer)
    this.timer = null
    this.render()
  }

  next() {
    this.pause()
    this.advance()
  }

  previous() {
    this.pause()
    this.show(this.step <= 0 ? this.count : this.step - 1)
  }

  // A caption pressed, or the overview
  go({ params: { step } }) {
    this.pause()
    this.show(Number(step) || 0)
  }

  advance() {
    this.show(this.step >= this.count ? 0 : this.step + 1)
  }

  show(step) {
    this.step = step
    this.render()
  }

  render() {
    this.partTargets.forEach((part) => {
      const steps = (part.dataset.flowSteps || "").split(/\s+/).filter(Boolean).map(Number)
      part.toggleAttribute("data-lit", this.step === 0 || steps.includes(this.step))
    })
    this.captionTargets.forEach((caption, index) => {
      const current = index + 1 === this.step
      caption.toggleAttribute("data-lit", current)
      caption.setAttribute("aria-current", current ? "step" : "false")
    })
    this.counterTargets.forEach((counter) => {
      counter.textContent = this.step === 0 ? "Overview" : `Step ${this.step} of ${this.count}`
    })
    this.toggleTargets.forEach((toggle) => {
      toggle.textContent = this.playing ? "Pause" : "Play"
      toggle.setAttribute("aria-pressed", this.playing ? "true" : "false")
    })
  }

  get playing() {
    return !!this.timer
  }

  get count() {
    return this.captionTargets.length
  }
}

import { Controller } from "@hotwired/stimulus"

// How many toasts have shown, so each is drawn beneath the ones before it
let shown = 0

const reducedMotion = () => matchMedia("(prefers-reduced-motion: reduce)").matches

// A flash message, as a toast (see the layouts' #toasts). It slides down
// from under the nav bar, and the toasts showing, to its place below them,
// then fades away after a few seconds, or when it's closed.
export default class extends Controller {
  static values = { timeout: { type: Number, default: 5000 } }

  connect() {
    this.element.style.zIndex = -++shown
    this.slideIn()
    this.timer = setTimeout(() => this.close(), this.timeoutValue)
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  slideIn() {
    if (reducedMotion()) return
    const distance = this.element.offsetTop + this.element.offsetHeight
    this.element.animate([{ transform: `translateY(-${distance}px)` }, { transform: "none" }],
      { duration: 350, easing: "cubic-bezier(0.2, 0.8, 0.2, 1)" })
  }

  // Fades out, then folds away, so the toasts below move up into its place
  async close() {
    if (this.closing) return
    this.closing = true
    clearTimeout(this.timer)
    const element = this.element
    element.style.pointerEvents = "none"
    await element.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 300, easing: "ease-in", fill: "forwards" }).finished
    if (!reducedMotion()) {
      element.style.overflow = "hidden"
      await element.animate([
        { height: `${element.offsetHeight}px` },
        // The stack's gap goes with it
        { height: "0px", paddingTop: "0px", paddingBottom: "0px", borderWidth: "0px", marginTop: "-0.5rem" }
      ], { duration: 200, easing: "ease-in-out", fill: "forwards" }).finished
    }
    element.remove()
  }
}

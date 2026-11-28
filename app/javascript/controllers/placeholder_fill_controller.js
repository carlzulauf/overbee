import { Controller } from "@hotwired/stimulus"

// A field whose placeholder is a value worth starting from, such as a
// directory or a URL: → or a swipe right on a touchscreen takes the
// placeholder as the field's value, but only while it's empty, when the
// placeholder shows. Goes on the input itself.
export default class extends Controller {
  // How far a finger has to go right, and how little it can go up or down
  static SWIPE = 40
  static SLOPE = 0.5

  connect() {
    this.keydown = this.keydown.bind(this)
    this.touchstart = this.touchstart.bind(this)
    this.touchend = this.touchend.bind(this)
    this.element.addEventListener("keydown", this.keydown)
    this.element.addEventListener("touchstart", this.touchstart, { passive: true })
    this.element.addEventListener("touchend", this.touchend, { passive: true })
  }

  disconnect() {
    this.element.removeEventListener("keydown", this.keydown)
    this.element.removeEventListener("touchstart", this.touchstart)
    this.element.removeEventListener("touchend", this.touchend)
  }

  keydown(event) {
    if (event.key !== "ArrowRight" || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return
    if (this.fill()) event.preventDefault()
  }

  touchstart(event) {
    const touch = event.touches.length === 1 ? event.touches[0] : null
    this.start = touch && { x: touch.clientX, y: touch.clientY }
  }

  touchend(event) {
    const start = this.start
    this.start = null
    const touch = event.changedTouches[0]
    if (!start || !touch) return
    const dx = touch.clientX - start.x
    const dy = Math.abs(touch.clientY - start.y)
    if (dx >= this.constructor.SWIPE && dy <= dx * this.constructor.SLOPE) this.fill()
  }

  // Whether it filled the field in
  fill() {
    const input = this.element
    const placeholder = input.placeholder
    if (input.value !== "" || placeholder === "" || input.readOnly || input.disabled) return false
    // A number field's placeholder may be a word, which it can't take
    if (input.type === "number" && !Number.isFinite(Number(placeholder))) return false

    input.value = placeholder
    input.focus()
    // Number fields can't have the caret placed
    try { input.setSelectionRange(placeholder.length, placeholder.length) } catch {}
    input.dispatchEvent(new Event("input", { bubbles: true }))
    input.dispatchEvent(new Event("change", { bubbles: true }))
    return true
  }
}

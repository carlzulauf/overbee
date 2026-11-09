import { Controller } from "@hotwired/stimulus"

const MIN_SECONDS = 5
const MAX_SECONDS = 300

// A toggle and a linked slider and number field, as _refresh_settings renders them
export default class extends Controller {
  static targets = ["toggle", "range", "number"]

  get enabled() {
    return this.toggleTarget.checked
  }

  get seconds() {
    return Number(this.numberTarget.value)
  }

  set seconds(value) {
    this.rangeTarget.value = this.numberTarget.value = value
  }

  // Moves the other input along, leaving a half-typed number unclamped
  mirror({ target }) {
    const other = target === this.rangeTarget ? this.numberTarget : this.rangeTarget
    other.value = target.value
  }

  changed(event) {
    const typed = parseInt(this.numberTarget.value, 10)
    this.seconds = Number.isNaN(typed)
      ? this.numberTarget.defaultValue
      : Math.min(Math.max(typed, MIN_SECONDS), MAX_SECONDS)
    this.apply(event)
  }
}

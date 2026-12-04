import { Controller } from "@hotwired/stimulus"

const MIN_SECONDS = 5
const MAX_SECONDS = 300

// A toggle and a linked slider and number field, as RefreshSettingsComponent
// renders them, kept within the number field's min and max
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
    const min = Number(this.numberTarget.min) || MIN_SECONDS
    const max = Number(this.numberTarget.max) || MAX_SECONDS
    this.seconds = Number.isNaN(typed) ? this.numberTarget.defaultValue : Math.min(Math.max(typed, min), max)
    this.apply(event)
  }
}

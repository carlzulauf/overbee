import { Controller } from "@hotwired/stimulus"

// Points the new session form at the host picked in it
export default class extends Controller {
  static targets = ["host"]

  retarget() {
    const host = encodeURIComponent(this.hostTarget.value)
    this.element.action = this.element.action.replace(/hosts\/[^/]+/, `hosts/${host}`)
  }
}

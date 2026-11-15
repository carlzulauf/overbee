import { Controller } from "@hotwired/stimulus"

// Picks its host in the new session form it opens. Clicking runs this before
// the button's popovertarget shows the form, which closes the menu it's in.
export default class extends Controller {
  static values = { host: String }

  pick() {
    const select = this.element.popoverTargetElement?.querySelector("select[name=host_name]")
    if (select) select.value = this.hostValue
  }
}

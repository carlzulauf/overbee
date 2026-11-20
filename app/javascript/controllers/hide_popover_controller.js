import { Controller } from "@hotwired/stimulus"

// Closes its popover, as a menu item that submits a form, which the page
// doesn't leave, should
export default class extends Controller {
  hide() {
    this.element.hidePopover()
  }
}

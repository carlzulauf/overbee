import { Controller } from "@hotwired/stimulus"

// Opens its popover once it's on the page, as a form sent back with errors does
export default class extends Controller {
  connect() {
    this.element.showPopover()
  }
}

import { Controller } from "@hotwired/stimulus"

// Removes its element, as when a flash message is closed
export default class extends Controller {
  close() {
    this.element.remove()
  }
}

import { Controller } from "@hotwired/stimulus"

// Searches as I type, a moment after I stop, into the sidebar's list
export default class extends Controller {
  disconnect() {
    clearTimeout(this.timer)
  }

  submit() {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.element.requestSubmit(), 250)
  }

  // From the way back, which lists the active chats again
  clear() {
    const field = document.querySelector("#chats input[type=search]")
    if (field) field.value = ""
  }
}

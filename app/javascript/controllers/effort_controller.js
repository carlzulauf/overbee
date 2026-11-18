import { Controller } from "@hotwired/stimulus"

// Shows the effort only while the model picked is a Claude one, whose
// option is marked data-claude, since other models don't use it
export default class extends Controller {
  static targets = ["model", "effort"]

  connect() {
    this.toggle()
  }

  toggle() {
    const option = this.modelTarget.selectedOptions[0]
    this.effortTarget.classList.toggle("hidden", !option?.dataset.claude)
  }
}

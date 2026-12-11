import { Controller } from "@hotwired/stimulus"

// The Share popover on an upload's page (AttachmentShareComponent), whose
// form the server sends back in its place. Share publicly enables the rest
// of the form and saves as it's toggled; Save shows once the slug isn't
// the one saved. On the shared page, the link is selected as the popover
// opens, for copying with a key.
export default class extends Controller {
  static targets = ["toggle", "fields", "slug", "save", "link"]

  toggle() {
    // Enabled first, so sharing sends the slug the link's to have
    this.fieldsTarget.disabled = !this.toggleTarget.checked
    this.toggleTarget.form.requestSubmit()
  }

  edited() {
    this.saveTarget.classList.toggle("hidden", this.slugTarget.value === this.slugTarget.dataset.saved)
  }

  opened(event) {
    if (event.newState !== "open" || !this.hasLinkTarget) return
    this.linkTarget.focus()
    this.linkTarget.select()
  }
}

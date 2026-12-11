import { Controller } from "@hotwired/stimulus"

// A video in a dialog over the page (UploadThumbnailComponent): opened by
// its play button, it loads then, rather than with the list. Closing it,
// by its ✕, Escape or a click outside its box, which lands on the dialog
// itself, stops it playing.
export default class extends Controller {
  static targets = ["dialog", "video"]

  open() {
    this.videoTarget.preload = "metadata"
    this.dialogTarget.showModal()
  }

  // A click on the dialog itself, around its box, rather than in it
  backdrop(event) {
    if (event.target === this.dialogTarget) this.dialogTarget.close()
  }

  closed() {
    this.videoTarget.pause()
  }

  disconnect() {
    if (this.hasVideoTarget) this.videoTarget.pause()
  }
}

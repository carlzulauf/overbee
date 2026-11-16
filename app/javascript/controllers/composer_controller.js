import { Controller } from "@hotwired/stimulus"

// The message input: grows with what's typed, up to its max height, and
// Enter sends, Shift+Enter being a new line. On a touch screen Enter is a
// new line, and the Send button sends. It doesn't send while the model is
// still replying, since the chat won't take a message then.
export default class extends Controller {
  static targets = ["input"]

  connect() {
    this.grow()
  }

  grow() {
    const input = this.inputTarget
    input.style.height = "auto"
    input.style.height = `${input.scrollHeight}px`
  }

  key(event) {
    if (event.key !== "Enter" || event.shiftKey || event.isComposing) return
    if (window.matchMedia("(pointer: coarse)").matches) return
    event.preventDefault()
    if (this.generating || this.inputTarget.value.trim() === "") return
    this.element.requestSubmit()
  }

  // The message is in the chat by its broadcast, so the input's cleared
  sent(event) {
    if (!event.detail.success) return
    this.inputTarget.value = ""
    this.grow()
  }

  get generating() {
    return this.element.closest(".chat-panel")?.querySelector(".chat-status")?.dataset.status === "generating"
  }
}

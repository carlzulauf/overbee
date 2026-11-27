import { Controller } from "@hotwired/stimulus"

// Copies its source's text, or an input's value, saying so on the button for
// a moment: in words, or with a check mark for an icon button. An input
// source selects all of itself when clicked, for copying by hand.
const CHECK = '<svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" stroke-width="2" stroke="currentColor" class="size-4" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" d="m4.5 12.75 6 6 9-13.5" /></svg>'

export default class extends Controller {
  static targets = ["source", "button"]

  async copy() {
    const source = this.sourceTarget
    await navigator.clipboard.writeText(("value" in source ? source.value : source.textContent).trim())
    const button = this.buttonTarget
    clearTimeout(this.timer)
    this.original ??= button.innerHTML
    if (button.querySelector("svg")) button.innerHTML = CHECK
    else button.textContent = "Copied"
    this.timer = setTimeout(() => {
      button.innerHTML = this.original
      this.original = null
    }, 1500)
  }

  select() {
    this.sourceTarget.select?.()
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}

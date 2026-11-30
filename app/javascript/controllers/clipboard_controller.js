import { Controller } from "@hotwired/stimulus"

// Copies its source's text, or an input's value, saying so on the button for
// a moment: in words, or, for an icon button, with the icon in its copied
// template (a check mark, drawn by overbee). An input source selects all of
// itself when clicked, for copying by hand.
export default class extends Controller {
  static targets = ["source", "button", "copied"]

  async copy() {
    const source = this.sourceTarget
    await navigator.clipboard.writeText(("value" in source ? source.value : source.textContent).trim())
    const button = this.buttonTarget
    clearTimeout(this.timer)
    this.original ??= button.innerHTML
    if (this.hasCopiedTarget) button.replaceChildren(this.copiedTarget.content.cloneNode(true))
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

import { Controller } from "@hotwired/stimulus"

// A chat's slug box, in its ⋮ menu: red, and its Save button off, while
// what's typed is another chat's slug
export default class extends Controller {
  static targets = ["input", "button"]
  static values = { checkUrl: String, current: String }

  check() {
    clearTimeout(this.timer)
    const slug = this.inputTarget.value.trim()
    if (slug === "" || slug === this.currentValue) return this.mark(false)
    this.timer = setTimeout(() => this.ask(slug), 200)
  }

  async ask(slug) {
    const url = new URL(this.checkUrlValue, window.location.href)
    url.searchParams.set("slug", slug)
    const response = await fetch(url, { headers: { Accept: "application/json" } })
    if (!response.ok || this.inputTarget.value.trim() !== slug) return
    const { taken } = await response.json()
    this.mark(taken)
  }

  mark(taken) {
    this.inputTarget.classList.toggle("input-error", taken)
    this.inputTarget.setAttribute("aria-invalid", taken)
    this.inputTarget.title = taken ? "Another chat has this slug" : ""
    this.buttonTarget.disabled = taken
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}

import { Controller } from "@hotwired/stimulus"

// A tweet's frame (Markdown::Media), which the server renders dark, in the
// page's theme: light on a light page, and again as the system's setting
// changes, for a page that follows it. The frame loads lazily, so its src
// is usually set before it's fetched at all.
export default class extends Controller {
  connect() {
    this.colorScheme = matchMedia("(prefers-color-scheme: dark)")
    this.onChange = () => this.apply()
    this.colorScheme.addEventListener("change", this.onChange)
    this.apply()
  }

  disconnect() {
    this.colorScheme?.removeEventListener("change", this.onChange)
  }

  apply() {
    const theme = getComputedStyle(document.documentElement).colorScheme === "light" ? "light" : "dark"
    const url = new URL(this.element.src)
    if (url.searchParams.get("theme") === theme) return
    url.searchParams.set("theme", theme)
    this.element.src = url.toString()
  }
}

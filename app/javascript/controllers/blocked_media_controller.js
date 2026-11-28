import { Controller } from "@hotwired/stimulus"

// Media from a host that isn't trusted (Markdown::Media), held back in a
// <template> till I click to load it. What I've loaded is remembered for the
// tab, by its place and URL, so when a broadcast or a reload renders it
// again, held back once more, it loads again by itself. Once loaded, it's
// marked, and application.js keeps a morph from putting the button back.
const STORAGE_KEY = "overbee:loaded-media"

export default class extends Controller {
  static values = { url: String }

  connect() {
    if (loaded().has(this.key)) this.load()
  }

  load(event) {
    // The button may be inside the model's own link
    event?.preventDefault()
    const template = this.element.querySelector(":scope > template")
    if (!template) return
    remember(this.key)
    this.element.replaceChildren(template.content.cloneNode(true))
    this.element.classList.replace("media-blocked", "media-loaded")
    this.element.dataset.mediaLoaded = ""
  }

  get key() {
    return `${this.element.id} ${this.urlValue}`
  }
}

function loaded() {
  try {
    return new Set(JSON.parse(sessionStorage.getItem(STORAGE_KEY) || "[]"))
  } catch {
    return new Set()
  }
}

function remember(key) {
  const keys = loaded()
  keys.add(key)
  try {
    sessionStorage.setItem(STORAGE_KEY, JSON.stringify([...keys].slice(-500)))
  } catch {
    // Storage may be full or off, which only means asking again
  }
}

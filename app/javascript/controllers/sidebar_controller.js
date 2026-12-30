import { Controller } from "@hotwired/stimulus"
import { handOff } from "controllers/composer_controller"

const KEY = "overbee:chats-hidden"

// The project page's drawer of chats. From lg up it's beside the chat unless
// it's been hidden, which this browser remembers; below lg it opens over the
// chat. It marks the chat that's open, as items come and go by broadcast.
export default class extends Controller {
  static targets = ["toggle", "panel", "item"]
  static classes = ["docked"]

  connect() {
    this.large = window.matchMedia("(min-width: 64rem)")
    if (this.hidden) this.element.classList.remove(this.dockedClass)
  }

  toggle() {
    if (this.large.matches) {
      this.dock(!this.element.classList.contains(this.dockedClass))
    } else {
      this.toggleTarget.checked = !this.toggleTarget.checked
    }
  }

  hide() {
    this.dock(false)
  }

  // New chat, with Search chats' text as its message, when the chat's message
  // is blank (showing its placeholder): typed in on a new chat, or handed to
  // the new chat it goes to (ComposerController#takeHandOff). The search is
  // cleared, as by hand.
  newChat(event) {
    const search = this.element.querySelector("[data-shortcut-search]")
    const message = document.querySelector("[data-composer-target=input]")
    const text = search?.value
    if (!text || !message || message.value !== "") return

    search.value = ""
    search.form.requestSubmit()
    if (message.form.id === "new_chat") {
      event.preventDefault()
      this.toggleTarget.checked = false
      message.dispatchEvent(new CustomEvent("composer:fill", { detail: { text } }))
    } else {
      handOff(text)
    }
  }

  dock(docked) {
    this.element.classList.toggle(this.dockedClass, docked)
    this.toggleTarget.checked = false
    try {
      docked ? localStorage.removeItem(KEY) : localStorage.setItem(KEY, "1")
    } catch {}
  }

  get hidden() {
    try {
      return localStorage.getItem(KEY) === "1"
    } catch {
      return false
    }
  }

  itemTargetConnected(item) {
    const current = this.panelTarget.dataset.sidebarCurrentValue
    item.querySelector("a")?.classList.toggle("menu-active", current !== "" && item.dataset.chatId === current)
    this.place(item)
  }

  // An item, as it's broadcast, moved to its place among the active chats
  // (Chat.sidebar_order): busy chats first, the one that started last on
  // top, so they don't jump about with each message; then the rest by their
  // last message.
  place(item) {
    const list = item.parentElement
    if (!list?.hasAttribute("data-sidebar-sorted")) return

    const items = [...list.children].filter(other => other !== item && other.dataset.chatId)
    const before = items.find(other => compareItems(item, other) < 0)
    const next = before ?? items.at(-1)?.nextElementSibling ?? null
    if (item.nextElementSibling !== next && item !== next) list.insertBefore(item, next)
  }
}

// Negative when a goes above b
function compareItems(a, b) {
  const activeA = Number(a.dataset.activeSince) || 0
  const activeB = Number(b.dataset.activeSince) || 0
  if ((activeA > 0) !== (activeB > 0)) return activeA > 0 ? -1 : 1
  return (activeB - activeA) ||
    (Number(b.dataset.lastAt) - Number(a.dataset.lastAt)) ||
    (Number(b.dataset.chatId) - Number(a.dataset.chatId))
}

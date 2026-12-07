import { Controller } from "@hotwired/stimulus"

// The message input: grows with what's typed, up to its max height, and
// Enter sends, Shift+Enter being a new line. On a touch screen Enter is a
// new line, and the Send button sends. While the model's replying, what's
// sent is queued, and goes once it's done.
//
// Files dropped or pasted on it, or picked with its paper clip, are
// uploaded to the project's attachments
// (uploads, the project page's own URL), and each gets a line in the
// message saying it's attached, with its id, which the model reads and the
// bubble shows the file for (MessageComponent).
//
// A new chat's message can come from Search chats, by the New chat button
// (SidebarController#newChat): filled in here, or handed over, through this
// tab's session storage, to the new chat page it goes to.
const HAND_OFF_KEY = "overbee:new-chat-message"
const HAND_OFF_MS = 30_000

export function handOff(text) {
  try {
    sessionStorage.setItem(HAND_OFF_KEY, JSON.stringify({ text, at: Date.now() }))
  } catch {}
}

function takeHandOff() {
  try {
    const { text, at } = JSON.parse(sessionStorage.getItem(HAND_OFF_KEY) || "null") || {}
    sessionStorage.removeItem(HAND_OFF_KEY)
    return Date.now() - at < HAND_OFF_MS ? text : null
  } catch {
    return null
  }
}

export default class extends Controller {
  static targets = ["input", "picker"]
  static values = { uploads: String }

  connect() {
    this.grow()
    this.depth = 0
    // Not Turbo's preview of a cached page, but the page itself, after it
    if (this.element.id === "new_chat" && !document.documentElement.hasAttribute("data-turbo-preview")) {
      const text = takeHandOff()
      if (text && this.inputTarget.value === "") this.place(text)
      // A message the page came with, as a PR's Review button gives it
      else if (this.inputTarget.value !== "") this.place(this.inputTarget.value)
    }
  }

  // Search chats' text, from the New chat button
  fill(event) {
    this.place(event.detail.text)
  }

  // The message's text, with the caret at its end
  place(text) {
    const input = this.inputTarget
    input.value = text
    this.grow()
    input.focus()
    input.setSelectionRange(text.length, text.length)
  }

  enter(event) {
    if (!this.dropping(event)) return
    event.preventDefault()
    this.depth++
    this.element.classList.add("composer-dropping")
  }

  over(event) {
    if (!this.dropping(event)) return
    event.preventDefault()
    event.dataTransfer.dropEffect = "copy"
  }

  leave() {
    this.depth = Math.max(0, this.depth - 1)
    if (this.depth === 0) this.element.classList.remove("composer-dropping")
  }

  drop(event) {
    if (!this.dropping(event)) return
    event.preventDefault()
    this.depth = 0
    this.element.classList.remove("composer-dropping")
    this.attach([...event.dataTransfer.files])
  }

  // A screenshot pasted, say; text pastes as it always does
  paste(event) {
    const files = [...(event.clipboardData?.files || [])]
    if (files.length === 0 || !this.uploadsValue) return
    event.preventDefault()
    this.attach(files)
  }

  // Files picked with the paper clip; the input's cleared, so the same
  // file can be picked again
  pick(event) {
    const files = [...event.target.files]
    event.target.value = ""
    this.attach(files)
  }

  dropping(event) {
    return this.uploadsValue && event.dataTransfer?.types?.includes("Files")
  }

  async attach(files) {
    if (files.length === 0 || this.attaching) return
    this.attaching = true
    this.element.classList.add("composer-attaching")
    const placeholder = this.inputTarget.placeholder
    this.inputTarget.placeholder = `Attaching ${files.length === 1 ? files[0].name : `${files.length} files`}…`
    const data = new FormData()
    for (const file of files) data.append("files[]", file)
    try {
      const response = await fetch(this.uploadsValue, {
        method: "POST",
        body: data,
        headers: {
          Accept: "application/json",
          "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content,
          "X-Requested-With": "XMLHttpRequest"
        }
      })
      if (!response.ok) throw new Error(`Attaching failed (${response.status})`)
      const { attachments } = await response.json()
      this.insert(attachments.map((attachment) => attachment.line).join("\n"))
      this.inputTarget.placeholder = placeholder
    } catch (error) {
      this.inputTarget.placeholder = error.message
      setTimeout(() => { this.inputTarget.placeholder = placeholder }, 4000)
    } finally {
      this.attaching = false
      this.element.classList.remove("composer-attaching")
    }
  }

  // Lines of their own where the cursor is, with the cursor after them
  insert(text) {
    const input = this.inputTarget
    const start = input.selectionStart ?? input.value.length
    const end = input.selectionEnd ?? start
    const before = input.value.slice(0, start)
    const lead = before && !before.endsWith("\n") ? "\n" : ""
    const inserted = `${lead}${text}\n`
    input.value = `${before}${inserted}${input.value.slice(end)}`
    const caret = start + inserted.length
    input.setSelectionRange(caret, caret)
    input.focus()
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
    if (this.inputTarget.value.trim() === "") return
    this.element.requestSubmit()
  }

  // The message is in the chat by its broadcast, so the input's cleared
  sent(event) {
    if (!event.detail.success) return
    this.inputTarget.value = ""
    this.grow()
  }
}

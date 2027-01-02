import { Controller } from "@hotwired/stimulus"
import { markupOf, patch, codeSpansIn, textOf, offsetOf, pointAt } from "markup"
import { SavedInput } from "saved_input"

// The message input: grows with what's typed, up to its max height, and
// Enter sends, Shift+Enter being a new line. On a touch screen Enter is a
// new line, and the Send button sends. While the model's replying, what's
// sent is queued, and goes once it's done.
//
// It's an editor showing the message's Markdown as it'll look (markup.js):
// code in backticks is code, its backticks showing only while the caret's at
// it, so they can be changed, and fenced code is a block. The text, which is
// the message, backticks and all, goes to the form's hidden content field,
// the input target, as it's typed. Each change draws the editor again from
// the text, only its lines that differ, putting the caret back where it was
// in it when any did, and keeps the text for undo, the browser's own undo
// knowing nothing of what's drawn. Plain typing leaves the lines as the
// browser has them, so its caret and spell check are left alone.
//
// Files dropped or pasted on it, or picked with its paper clip, are
// uploaded to the project's attachments
// (uploads, the project page's own URL), and each gets a line in the
// message saying it's attached, with its id, which the model reads and the
// bubble shows the file for (MessageComponent).
//
// What's typed is saved until it's sent, and is there on coming back to the
// chat, or to the project's new chat (saved_input.js).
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

const UNDO_PAUSE_MS = 1000
const UNDO_LIMIT = 200

export default class extends Controller {
  static targets = ["input", "editor", "picker"]
  static values = { uploads: String, saveUrl: String, savedClient: String, savedVersion: Number, prefill: String }

  connect() {
    this.depth = 0
    this.undos = []
    this.redos = []
    this.selected = () => this.caretMoved()
    document.addEventListener("selectionchange", this.selected)
    if (this.saveUrlValue) this.saved = new SavedInput(this.saveUrlValue)
    this.leaving = () => this.saved?.flush()
    window.addEventListener("pagehide", this.leaving)
    this.show(this.saved?.restore({ text: this.text, client: this.savedClientValue, version: this.savedVersionValue }) ?? this.text)
    // Not Turbo's preview of a cached page, but the page itself, after it
    if (!document.documentElement.hasAttribute("data-turbo-preview")) this.begin()
  }

  disconnect() {
    document.removeEventListener("selectionchange", this.selected)
    window.removeEventListener("pagehide", this.leaving)
    this.leaving()
  }

  // The caret goes after what was typed before, and a new chat's message
  // from elsewhere after that, on lines of its own, so neither is lost. One
  // the page came with, as a PR's Review button gives it, isn't saved until
  // it's changed, or looking at one PR after another would pile them up.
  begin() {
    const handedOff = this.element.id === "new_chat" ? takeHandOff() : null
    if (handedOff) this.place(this.withSaved(handedOff))
    else if (this.prefillValue) this.place(this.withSaved(this.prefillValue), { save: false })
    else if (this.text !== "") {
      this.editorTarget.focus({ preventScroll: true })
      this.select(this.text.length)
    }
    // Turbo's copy of the page has it in its text
    this.prefillValue = ""
  }

  withSaved(text) {
    if (this.text.trim() === "") return text
    return this.text.includes(text) ? this.text : `${this.text.trimEnd()}\n\n${text}`
  }

  // Search chats' text, from the New chat button
  fill(event) {
    this.place(event.detail.text)
  }

  // The message's text, with the caret at its end
  place(text, { save = true } = {}) {
    this.change(text, [text.length, text.length], "replace", { save })
    this.editorTarget.focus()
    this.select(text.length)
  }

  get text() {
    return this.inputTarget.value
  }

  // Where the caret is in the text, as [start, end] for a selection, or
  // null when it's not in the editor
  get selection() {
    const selection = window.getSelection()
    const editor = this.editorTarget
    if (!selection?.rangeCount || !editor.contains(selection.anchorNode)) return null
    const range = selection.getRangeAt(0)
    return [offsetOf(editor, range.startContainer, range.startOffset), offsetOf(editor, range.endContainer, range.endOffset)]
  }

  select(start, end = start) {
    const editor = this.editorTarget
    const selection = window.getSelection()
    const range = document.createRange()
    range.setStart(...pointAt(editor, start))
    range.setEnd(...pointAt(editor, end))
    selection.removeAllRanges()
    selection.addRange(range)
    this.reveal(start, end)
  }

  // What's been typed, deleted or dropped, the browser having changed the
  // editor: the text it has now, drawn again, unless it's being composed
  // (an accent, say), which waits for the composition's end
  input(event) {
    if (event.isComposing) return
    const editor = this.editorTarget
    const [start, end] = this.selection || [this.text.length, this.text.length]
    const redrawn = this.change(textOf(editor), [start, end], event.inputType)
    if (redrawn && document.activeElement === editor) this.select(start, end)
  }

  // A line break goes in the text, rather than as the browser's own <div>
  // or <br>, and undo and redo are the composer's own.
  beforeInput(event) {
    switch (event.inputType) {
      case "insertParagraph":
      case "insertLineBreak":
        event.preventDefault()
        this.type("\n")
        break
      case "historyUndo":
        event.preventDefault()
        this.undo()
        break
      case "historyRedo":
        event.preventDefault()
        this.redo()
        break
    }
  }

  // Text put in place of what's selected, the caret after it
  type(inserted, kind = "insertText") {
    const [start, end] = this.selection || [this.text.length, this.text.length]
    const text = this.text.slice(0, start) + inserted + this.text.slice(end)
    const caret = start + inserted.length
    this.change(text, [caret, caret], kind)
    this.select(caret)
  }

  // The text changed to this, for the form and as it's shown, what it was
  // kept for undo: a run of typing is undone together, a pause, or
  // something else, as deleting or pasting, starting another. Says whether
  // any of the editor's lines were drawn again.
  change(text, [start, caret], kind = "replace", { save = true } = {}) {
    const now = Date.now()
    if (text !== this.text) {
      if (save) this.save(text)
      const run = kind === this.lastKind && now - this.lastChange < UNDO_PAUSE_MS
      if (!run) this.undos = [...this.undos, { text: this.text, caret: this.caret ?? this.text.length }].slice(-UNDO_LIMIT)
      this.redos = []
    }
    this.lastKind = kind
    this.lastChange = now
    this.caret = caret
    return this.show(text, start, caret)
  }

  // Changed by hand, a message that came in the page's address is an input
  // like any other, so reloading the page mustn't add it again
  save(text) {
    this.saved?.keep(text)
    const url = new URL(window.location)
    if (this.element.id !== "new_chat" || !url.searchParams.has("message")) return
    url.searchParams.delete("message")
    window.history.replaceState(window.history.state, "", url)
  }

  undo() {
    this.restore(this.undos, this.redos)
  }

  redo() {
    this.restore(this.redos, this.undos)
  }

  restore(from, to) {
    const state = from.pop()
    if (!state) return
    to.push({ text: this.text, caret: this.caret ?? this.text.length })
    this.lastKind = null
    this.caret = state.caret
    this.save(state.text)
    this.show(state.text)
    this.select(state.caret)
  }

  // The text in the form's field, and drawn in the editor: the code where
  // the caret is shows its backticks, as it already does in the editor, so
  // the lines that haven't changed are the same, and only the ones that
  // have are drawn again. Says whether any were. With no caret, as the page
  // opens, no code shows its backticks.
  show(text, start = this.caret ?? -1, end = start) {
    this.inputTarget.value = text
    const template = document.createElement("template")
    template.innerHTML = markupOf(text)
    this.reveal(start, end, template.content)
    const redrawn = patch(this.editorTarget, [...template.content.childNodes])
    this.editorTarget.classList.toggle("composer-empty", text === "")
    return redrawn
  }

  // Code the caret's at, or that's selected, shows its backticks, right
  // away, so the next arrow key steps over them as they're shown
  caretMoved() {
    const selection = this.selection
    if (!selection) return
    this.caret = selection[1]
    this.reveal(...selection)
  }

  reveal(start, end, root = this.editorTarget) {
    for (const span of codeSpansIn(root)) {
      span.code.classList.toggle("composer-editing", start <= span.end && end >= span.start)
    }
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

  // A screenshot pasted, say, is attached; text pastes as plain text,
  // whatever it was copied from
  paste(event) {
    const files = [...(event.clipboardData?.files || [])]
    event.preventDefault()
    if (files.length > 0 && this.uploadsValue) this.attach(files)
    else this.type(event.clipboardData?.getData("text/plain") || "", "insertFromPaste")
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

  get placeholder() {
    return this.editorTarget.dataset.placeholder
  }

  set placeholder(text) {
    this.editorTarget.dataset.placeholder = text
  }

  async attach(files) {
    if (files.length === 0 || this.attaching) return
    this.attaching = true
    this.element.classList.add("composer-attaching")
    const placeholder = this.placeholder
    this.placeholder = `Attaching ${files.length === 1 ? files[0].name : `${files.length} files`}…`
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
      if (response.status === 413) throw new Error("Attaching failed: too large (5 GB at most)")
      if (!response.ok) throw new Error(`Attaching failed (${response.status})`)
      const { attachments } = await response.json()
      this.insert(attachments.map((attachment) => attachment.line).join("\n"))
      this.placeholder = placeholder
    } catch (error) {
      this.placeholder = error.message
      setTimeout(() => { this.placeholder = placeholder }, 4000)
    } finally {
      this.attaching = false
      this.element.classList.remove("composer-attaching")
    }
  }

  // Lines of their own where the cursor is, with the cursor after them
  insert(text) {
    const [start, end] = this.selection || [this.caret ?? this.text.length, this.caret ?? this.text.length]
    const before = this.text.slice(0, start)
    const lead = before && !before.endsWith("\n") ? "\n" : ""
    const inserted = `${lead}${text}\n`
    const caret = start + inserted.length
    this.change(`${before}${inserted}${this.text.slice(end)}`, [caret, caret], "insertAttachment")
    this.editorTarget.focus()
    this.select(caret)
  }

  // Enter sends, Shift+Enter being a new line (beforeInput), as is Enter
  // on a touch screen. Undo and redo are the composer's own.
  key(event) {
    const mod = event.metaKey || event.ctrlKey
    if (mod && !event.altKey && event.key.toLowerCase() === "z") {
      event.preventDefault()
      event.shiftKey ? this.redo() : this.undo()
      return
    }
    if (mod && !event.altKey && event.key.toLowerCase() === "y") {
      event.preventDefault()
      this.redo()
      return
    }
    if (event.key !== "Enter" || event.shiftKey || event.isComposing) return
    if (window.matchMedia("(pointer: coarse)").matches) return
    event.preventDefault()
    this.element.requestSubmit()
  }

  // A blank message isn't sent
  submit(event) {
    if (this.text.trim() !== "") {
      this.submitted = this.text
      const { client, version } = this.saved?.sending() || {}
      this.element.elements.input_client.value = client ?? ""
      this.element.elements.input_version.value = version ?? ""
      return
    }
    event.preventDefault()
    event.stopImmediatePropagation()
    this.editorTarget.focus()
  }

  // The message is in the chat by its broadcast, so the input's cleared, but
  // for what's been typed since. Not sent, it's still there, and still saved.
  sent(event) {
    if (!event.detail.success) {
      this.saved?.keep(this.text)
      return
    }
    const submitted = this.submitted ?? this.text
    const rest = this.text.startsWith(submitted) ? this.text.slice(submitted.length) : this.text
    this.undos = []
    this.redos = []
    this.caret = rest.length
    this.saved?.sent(rest)
    this.show(rest)
    if (rest !== "") this.select(rest.length)
  }
}

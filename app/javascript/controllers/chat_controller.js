import { Controller } from "@hotwired/stimulus"

// A chat's history. It stays scrolled to the bottom as the reply streams in,
// unless I've scrolled up, and opens at a message when the URL names one
// (as a search result does). The page has only the end of a long history
// (see ChatHistory), and loads what's before it as I scroll up to the top
// of it. Broadcasts replace a message whole, so tool
// calls and thinking I've opened or closed are put back as I left them. Messages I've
// queued come after it, and keep it at the bottom too. Each time the page
// is subscribed to the chat, again after a dropped connection, anything
// broadcast while it wasn't is fetched.
export default class extends Controller {
  static targets = ["scroller", "messages", "queued", "older"]

  connect() {
    this.disclosures = new Map()
    this.pinned = true
    if (this.hasMessagesTarget) {
      this.observer = new MutationObserver((mutations) => this.changed(mutations))
      this.observer.observe(this.messagesTarget, { childList: true, subtree: true, characterData: true, attributeFilter: ["open"] })
      if (this.hasQueuedTarget) this.observer.observe(this.queuedTarget, { childList: true })
      this.sourceObserver = new MutationObserver(() => this.subscribed())
      this.sourceObserver.observe(this.element, { attributes: true, subtree: true, attributeFilter: ["connected"] })
    }
    if (!this.showTarget()) this.scrollToEnd()
  }

  disconnect() {
    this.observer?.disconnect()
    this.sourceObserver?.disconnect()
    this.olderObserver?.disconnect()
  }

  // The marker above the history when there's more before it, which loads
  // the messages before it once it's within a screen of being seen, and
  // again for the next marker, until the history's long enough to scroll
  olderTargetConnected(marker) {
    this.olderObserver ??= new IntersectionObserver((entries) => {
      for (const entry of entries) if (entry.isIntersecting) this.loadOlder(entry.target)
    }, { root: this.hasScrollerTarget ? this.scrollerTarget : null, rootMargin: "100% 0px 0px 0px" })
    this.olderObserver.observe(marker)
  }

  olderTargetDisconnected(marker) {
    this.olderObserver?.unobserve(marker)
  }

  // The messages before the marker in its place, with the next marker if
  // there are more, keeping the messages I'm looking at where they are
  async loadOlder(marker) {
    if (this.loadingOlder) return
    this.loadingOlder = true
    try {
      const response = await fetch(marker.dataset.url, { headers: { Accept: "text/html" } })
      if (!response.ok || !marker.isConnected) return
      const older = document.createElement("template")
      older.innerHTML = await response.text()
      const shown = marker.nextElementSibling
      const top = shown?.getBoundingClientRect().top
      marker.replaceWith(older.content)
      if (shown) this.scrollerTarget.scrollTop += shown.getBoundingClientRect().top - top
    } finally {
      this.loadingOlder = false
    }
  }

  scrolled() {
    const scroller = this.scrollerTarget
    this.pinned = scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight < 80
  }

  // Disclosures are put back only when a broadcast has replaced elements. An
  // open attribute changing is me toggling one, which is seen before its
  // toggle event updates this.disclosures, so restoring then would undo it.
  changed(mutations = []) {
    if (mutations.some((mutation) => mutation.type === "childList")) this.restoreDisclosures()
    for (const output of this.element.querySelectorAll(".tool-output[data-live]")) output.scrollTop = output.scrollHeight
    if (this.pinned) this.scrollToEnd()
  }

  restoreDisclosures() {
    for (const [id, open] of this.disclosures) {
      const details = document.getElementById(id)
      if (details && details.open !== open) details.open = open
    }
  }

  scrollToEnd() {
    if (this.hasScrollerTarget) this.scrollerTarget.scrollTop = this.scrollerTarget.scrollHeight
  }

  // A tool call or thinking block opened or closed, by me or by the page
  remember(event) {
    const details = event.target
    const remembered = details.classList?.contains("tool-call") || details.classList?.contains("thinking")
    if (remembered && details.id) this.disclosures.set(details.id, details.open)
  }

  // The message or tool call in the URL's fragment, opened and marked
  showTarget() {
    const id = decodeURIComponent(window.location.hash.slice(1))
    const target = id && document.getElementById(id)
    if (!target || !this.element.contains(target)) return this.openAt(id)
    target.closest("details")?.setAttribute("open", "")
    if (target.tagName === "DETAILS") target.open = true
    target.classList.add("highlighted")
    this.pinned = false
    requestAnimationFrame(() => target.scrollIntoView({ block: "center" }))
    return true
  }

  // A message or tool call further back than the page's history goes, as a
  // link from before the page had only part of it names one, loaded again
  // from that message on
  openAt(id) {
    const url = new URL(window.location.href)
    if (!/^(message|tool_call)_\d+$/.test(id) || url.searchParams.get("at") === id) return false
    url.searchParams.set("at", id)
    window.location.replace(url)
    return true
  }

  // The chat as it is now, in case a broadcast came while the page couldn't
  // hear it: before it first subscribed, while the model was working, or
  // while it was reconnecting, whatever the model was doing. A reconnect
  // can come from the network, or from the server, which in development
  // drops every connection when it reloads code (Action Cable's restart),
  // often on the very request that sent my message.
  async subscribed() {
    const source = this.element.querySelector("turbo-cable-stream-source[connected]")
    if (!source) return
    const reconnected = this.subscribedBefore
    this.subscribedBefore = true
    if (!reconnected && this.element.querySelector(".chat-status")?.dataset.status !== "generating") return
    const response = await fetch(this.shownUrl(), { headers: { Accept: "text/html" } })
    if (!response.ok) return
    const page = new DOMParser().parseFromString(await response.text(), "text/html")
    const messages = page.getElementById(this.messagesTarget.id)
    if (messages) this.merge(this.messagesTarget, messages)
    const queued = this.hasQueuedTarget && page.getElementById(this.queuedTarget.id)
    if (queued) this.queuedTarget.innerHTML = queued.innerHTML
    const status = this.element.querySelector(".chat-status")
    const freshStatus = status && page.getElementById(status.id)
    if (freshStatus && !newer(status, freshStatus)) status.replaceWith(freshStatus)
  }

  // The page from the first message it shows on, so it has those I've loaded
  // by scrolling up, as well as any newer
  shownUrl() {
    const url = new URL(window.location.href)
    url.hash = ""
    const first = this.messagesTarget.querySelector(":scope > .message[id]")
    if (first) url.searchParams.set("at", first.id)
    return url
  }

  // The fetched messages in place of the page's, but for any a broadcast
  // made newer while it was fetched, or added since, which are kept
  merge(current, fetched) {
    for (const message of [...fetched.children]) {
      const shown = message.id && current.querySelector(`#${CSS.escape(message.id)}`)
      if (shown && newer(shown, message)) message.replaceWith(shown)
    }
    const fetchedIds = new Set([...fetched.children].map((message) => message.id))
    const added = [...current.children].filter((message) => message.id && !fetchedIds.has(message.id))
    current.replaceChildren(...fetched.children, ...added)
  }
}

// One element, by its data-version, newer than another (application.js)
function newer(element, than) {
  return element.dataset.version && than.dataset.version && Number(element.dataset.version) > Number(than.dataset.version)
}

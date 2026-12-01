import { Controller } from "@hotwired/stimulus"
import { Connection } from "terminal/connection"
import { attachScrolling } from "terminal/scrolling"
import { Osc52Watcher, writeClipboard } from "terminal/clipboard"

const KEYS = {
  esc: "\x1b", tab: "\t", enter: "\r", prefix: "`",
  up: "\x1b[A", down: "\x1b[B", right: "\x1b[C", left: "\x1b[D",
  pgup: "\x1b[5~", pgdn: "\x1b[6~", home: "\x1b[H", end: "\x1b[F",
}
const FONT_KEY = "overbee.fontSize"
const KEYBAR_KEY = "overbee.keybar"
// The 16 ANSI colors, as emulators name them in a theme
const ANSI_NAMES = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white",
  "brightBlack", "brightRed", "brightGreen", "brightYellow", "brightBlue", "brightMagenta", "brightCyan", "brightWhite"]
// One Light's, which read on a light background, with greys for white and
// bright white so text in them still shows. Dark pages keep each emulator's own.
const LIGHT_ANSI = ["#383a42", "#e45649", "#50a14f", "#c18401", "#4078f2", "#a626a4", "#0184bc", "#696c77",
  "#a0a1a7", "#e45649", "#50a14f", "#c18401", "#4078f2", "#a626a4", "#0184bc", "#4f525e"]
// A classic terminal's, for when the theme's colors are switched off: the dark
// one terminals had before the themes, and One Light's own
const CLASSIC = {
  dark: { background: "#0f1115", foreground: "#d4d7dd" },
  light: { background: "#fafafa", foreground: "#383a42" },
}
const AGENT_MARKS = { busy: "●", waiting: "?", idle: "✓" }
const AGENT_COLORS = { busy: "text-info", waiting: "text-error" }
const STATUS_COLORS = { connecting: "status-warning", reconnecting: "status-warning", connected: "status-success", closed: "status-error" }

// The page around an emulator. Everything here is shared by all of them, and
// only ever talks to one through the adapter's contract.
export default class extends Controller {
  static targets = ["screen", "status", "windows", "keybar", "paste", "composeDialog", "composeText",
    "copyDialog", "copyText", "menu", "fullscreen", "header", "floatingMenu", "ctrl", "alt"]
  static values = { adapter: String, socketUrl: String, captureUrl: String, dashboardUrl: String, launch: String, font: String, endedUrl: String, detachedUrl: String,
    themeColors: { type: Boolean, default: true } }

  async connect() {
    this.modifiers = { ctrl: false, alt: false }
    this.encoder = new TextEncoder()
    this.fontSize = this.savedFontSize()
    this.grid = { cols: 80, rows: 24 }
    this.applyViewport()

    if (!window.isSecureContext) this.pasteTarget.hidden = true
    this.setKeybar(this.keybarPreferred())
    this.onFullscreenChange = () => this.showFullscreen()
    document.addEventListener("fullscreenchange", this.onFullscreenChange)
    document.addEventListener("webkitfullscreenchange", this.onFullscreenChange)
    this.onFullscreenEntry = history.state?.overbeeFullscreen === true
    this.onPopState = event => this.historyPopped(event)
    window.addEventListener("popstate", this.onPopState)
    this.moveTurboPopStateLast()
    // Captured, so the emulators can't swallow them first
    this.onPointer = event => this.pointerNear(event)
    this.onPointerGone = () => this.showFloatingMenu(false)
    window.addEventListener("pointermove", this.onPointer, { capture: true, passive: true })
    window.addEventListener("pointerdown", this.onPointer, { capture: true, passive: true })
    document.documentElement.addEventListener("mouseleave", this.onPointerGone)
    this.showFullscreen()

    const [{ mount }] = await Promise.all([import(this.adapterValue), this.loadFont()])
    const theme = this.theme()
    this.applyTheme(theme)
    this.term = await mount(this.screenTarget, { fontSize: this.fontSize, fontFamily: this.fontValue, theme })
    window.overbeeTerminal = this.term
    this.term.onInput(data => this.input(data))
    this.term.onResize(grid => this.gridChanged(grid))
    this.grid = this.term.fit()

    // tmux's copies, claude's selections among them, onto this machine's clipboard
    this.clipboard = new Osc52Watcher(text => writeClipboard(text))

    attachScrolling(this.screenTarget, {
      lineHeight: () => this.screenTarget.clientHeight / this.grid.rows,
      onScroll: lines => this.connection.sendControl({ type: "scroll", lines }),
      onTap: () => this.term.focus(),
    })

    this.connection = new Connection({
      url: this.socketUrlValue,
      size: () => this.grid,
      onOutput: bytes => {
        this.clipboard.scan(bytes)
        this.term.write(bytes)
      },
      onControl: message => this.control(message),
      onState: state => this.showState(state),
      onUnauthorized: () => location.reload(),
    })
    this.connection.open(this.launchValue ? { launch: this.launchValue } : {})

    this.onViewportChange = () => this.applyViewport()
    window.visualViewport?.addEventListener("resize", this.onViewportChange)
    window.visualViewport?.addEventListener("scroll", this.onViewportChange)
    this.resizeObserver = new ResizeObserver(() => this.refit())
    this.resizeObserver.observe(this.screenTarget)
    // Following the system's light or dark setting, for emulators that can switch
    this.colorScheme = matchMedia("(prefers-color-scheme: dark)")
    this.onColorSchemeChange = () => {
      if (this.term.setTheme) this.applyTheme(this.theme())
    }
    this.colorScheme.addEventListener("change", this.onColorSchemeChange)
    if (matchMedia("(pointer: fine)").matches) this.term.focus()
  }

  disconnect() {
    this.connection?.close()
    this.resizeObserver?.disconnect()
    this.colorScheme?.removeEventListener("change", this.onColorSchemeChange)
    document.removeEventListener("fullscreenchange", this.onFullscreenChange)
    document.removeEventListener("webkitfullscreenchange", this.onFullscreenChange)
    window.removeEventListener("popstate", this.onPopState)
    window.removeEventListener("pointermove", this.onPointer, { capture: true })
    window.removeEventListener("pointerdown", this.onPointer, { capture: true })
    document.documentElement.removeEventListener("mouseleave", this.onPointerGone)
    clearTimeout(this.floatingMenuTimer)
    window.visualViewport?.removeEventListener("resize", this.onViewportChange)
    window.visualViewport?.removeEventListener("scroll", this.onViewportChange)
  }

  // Input ------------------------------------------------------------------

  input(data) {
    this.connection?.sendInput(typeof data === "string" ? this.encoder.encode(this.applyModifiers(data)) : data)
  }

  applyModifiers(data) {
    if (!this.modifiers.ctrl && !this.modifiers.alt) return data
    let result = data
    if (this.modifiers.ctrl && data.length === 1) {
      const code = data.toUpperCase().charCodeAt(0)
      if (code >= 0x40 && code <= 0x5f) result = String.fromCharCode(code - 0x40)
      else if (data === " ") result = "\0"
    }
    if (this.modifiers.alt) result = `\x1b${result}`
    this.clearModifiers()
    return result
  }

  clearModifiers() {
    this.setModifier("ctrl", false)
    this.setModifier("alt", false)
  }

  setModifier(name, value) {
    this.modifiers[name] = value
    this[`${name}Target`].classList.toggle("btn-primary", value)
  }

  // Keeps the on-screen keyboard up: taps on the bar mustn't take focus
  keepFocus(event) {
    event.preventDefault()
  }

  key(event) {
    this.connection?.sendInput(this.encoder.encode(this.applyModifiers(KEYS[event.params.key])))
  }

  toggleModifier(event) {
    const name = event.params.modifier
    this.setModifier(name, !this.modifiers[name])
  }

  async paste() {
    const text = await navigator.clipboard.readText()
    if (text) this.sendText(text)
    this.term.focus()
  }

  toggleKeyboard() {
    if (this.screenTarget.contains(document.activeElement)) document.activeElement.blur()
    else this.term.focus()
  }

  // Multi-line text goes as a bracketed paste, so each line doesn't submit.
  // tmux strips the brackets for programs that didn't ask for them.
  sendText(text, { submit = false } = {}) {
    const body = text.includes("\n") ? `\x1b[200~${text}\x1b[201~` : text
    this.connection?.sendInput(this.encoder.encode(submit ? `${body}\r` : body))
  }

  // Key bar ----------------------------------------------------------------

  keybarPreferred() {
    const saved = this.readStorage(KEYBAR_KEY)
    return saved === null ? !matchMedia("(pointer: fine)").matches : saved === "1"
  }

  toggleKeybar() {
    this.setKeybar(this.keybarTarget.hidden)
    this.writeStorage(KEYBAR_KEY, this.keybarTarget.hidden ? "0" : "1")
    this.closeMenu()
  }

  setKeybar(visible) {
    this.keybarTarget.hidden = !visible
  }

  // Full screen ------------------------------------------------------------

  // Safari only has the prefixed API, and iPhones have none outside of video,
  // so the button only shows where it can work
  fullscreenElement() {
    return document.fullscreenElement ?? document.webkitFullscreenElement
  }

  fullscreenEnabled() {
    return document.fullscreenEnabled ?? document.webkitFullscreenEnabled ?? false
  }

  toggleFullscreen() {
    this.closeMenu()
    if (this.fullscreenElement()) this.exitFullscreen()
    else this.enterFullscreen()
  }

  // Double-clicking the header's empty space, not its buttons or tabs
  headerDoubleClick(event) {
    if (event.target.closest("a, button") || this.fullscreenElement()) return
    this.enterFullscreen()
  }

  // Back leaves full screen rather than the page, so entering it adds a
  // history entry for Back to pop. Escape goes to the terminal where the
  // browser can lock it (Chromium), which leaves holding Escape to exit.
  async enterFullscreen() {
    if (!this.fullscreenEnabled()) return
    const page = document.documentElement
    try {
      await (page.requestFullscreen ?? page.webkitRequestFullscreen).call(page, { navigationUI: "hide" })
    } catch (error) {
      return console.warn("full screen unavailable", error)
    }
    if (!this.onFullscreenEntry) {
      history.pushState({ overbeeFullscreen: true }, "")
      this.onFullscreenEntry = true
    }
    navigator.keyboard?.lock?.(["Escape"]).catch(() => {})
  }

  async exitFullscreen() {
    if (!this.fullscreenElement()) return
    try {
      await (document.exitFullscreen ?? document.webkitExitFullscreen).call(document)
    } catch (error) {
      console.warn("couldn't leave full screen", error)
    }
  }

  // Turbo would reload this page for popping back onto it, so its listener is
  // put behind this one, which stops it. Popstate listeners run in the order
  // they're added, capturing or not, and Turbo's was first.
  moveTurboPopStateLast() {
    const listener = window.Turbo?.session?.history?.onPopState
    if (!listener) return
    window.removeEventListener("popstate", listener, false)
    window.addEventListener("popstate", listener, false)
  }

  historyPopped(event) {
    const leaving = this.onFullscreenEntry
    this.onFullscreenEntry = event.state?.overbeeFullscreen === true
    if (!leaving) return
    event.stopImmediatePropagation()
    this.exitFullscreen()
  }

  showFullscreen() {
    const fullscreen = Boolean(this.fullscreenElement())
    this.fullscreenTarget.hidden = !this.fullscreenEnabled()
    this.fullscreenTarget.textContent = fullscreen ? "Exit full screen" : "Full screen"
    this.headerTarget.hidden = fullscreen
    this.floatingMenuTarget.hidden = !fullscreen
    this.showFloatingMenu(false)
    if (fullscreen) return
    navigator.keyboard?.unlock?.()
    // Left some other way than Back, so its history entry goes too. Waiting
    // lets a Back that also left full screen pop it first.
    setTimeout(() => {
      if (this.onFullscreenEntry && !this.fullscreenElement()) history.back()
    }, 250)
  }

  // Full screen's floating menu button, which shows while a pointer is within
  // ten lines of it. A touch can't hover, so it fades again after a while.
  pointerNear(event) {
    const button = this.floatingMenuTarget
    if (button.hidden) return
    const box = button.getBoundingClientRect()
    const distance = Math.hypot(event.clientX - (box.left + box.width / 2), event.clientY - (box.top + box.height / 2))
    const reach = 10 * this.screenTarget.clientHeight / this.grid.rows
    this.showFloatingMenu(distance <= reach)
    if (distance <= reach && event.pointerType !== "mouse") {
      this.floatingMenuTimer = setTimeout(() => this.showFloatingMenu(false), 3000)
    }
  }

  showFloatingMenu(visible) {
    clearTimeout(this.floatingMenuTimer)
    this.floatingMenuTarget.classList.toggle("opacity-0", !visible)
    this.floatingMenuTarget.classList.toggle("pointer-events-none", !visible)
  }

  // Theme ------------------------------------------------------------------

  // The page's daisyUI theme, or a classic terminal's of the same lightness,
  // as hex colors, which every emulator can parse
  theme() {
    const dark = getComputedStyle(document.documentElement).colorScheme === "dark"
    const theme = this.themeColorsValue
      ? { background: this.color("--color-base-100"), foreground: this.color("--color-base-content") }
      : { ...CLASSIC[dark ? "dark" : "light"] }
    theme.cursor = theme.foreground
    if (!dark) {
      ANSI_NAMES.forEach((name, index) => theme[name] = LIGHT_ANSI[index])
      theme.selectionBackground = "#bfceff"
    }
    return theme
  }

  // Colors the emulator, and the margin around its grid to match
  applyTheme(theme) {
    this.element.style.setProperty("--terminal-background", theme.background)
    this.term?.setTheme?.(theme)
  }

  // The Theme colors switch, which saves as it changes
  submitForm(event) {
    event.target.form.requestSubmit()
  }

  color(property) {
    const context = document.createElement("canvas").getContext("2d", { willReadFrequently: true })
    context.fillStyle = getComputedStyle(document.documentElement).getPropertyValue(property)
    context.fillRect(0, 0, 1, 1)
    const [red, green, blue] = context.getImageData(0, 0, 1, 1).data
    return `#${[red, green, blue].map(value => value.toString(16).padStart(2, "0")).join("")}`
  }

  // Layout -----------------------------------------------------------------

  // Sized to what the on-screen keyboard leaves. iOS doesn't resize the page
  // for it, and interactive-widget covers Chrome.
  applyViewport() {
    const height = window.visualViewport?.height ?? window.innerHeight
    document.documentElement.style.setProperty("--viewport-height", `${height}px`)
    window.scrollTo(0, 0)
  }

  refit() {
    clearTimeout(this.fitTimer)
    this.fitTimer = setTimeout(() => {
      if (this.term) this.grid = this.term.fit()
    }, 60)
  }

  gridChanged(grid) {
    this.grid = grid
    this.connection?.sendControl({ type: "resize", ...grid })
  }

  // Canvas emulators measure a cell once, as they open, so the font must be
  // there first. A font that won't load leaves the fallbacks, not a blank page.
  async loadFont() {
    try {
      await Promise.all(["400", "700"].map(weight => document.fonts.load(`${weight} 16px ${this.fontValue}`, "\uf07b")))
    } catch (error) {
      console.warn("terminal font unavailable", error)
    }
  }

  savedFontSize() {
    const saved = parseInt(this.readStorage(FONT_KEY), 10)
    return saved || (matchMedia("(pointer: fine)").matches ? 14 : 12)
  }

  fontStep(event) {
    this.fontSize = Math.min(Math.max(this.fontSize + event.params.step, 7), 32)
    this.writeStorage(FONT_KEY, this.fontSize)
    this.term.setFontSize(this.fontSize)
    this.refit()
  }

  // Server messages --------------------------------------------------------

  control(message) {
    if (message.type === "windows") this.showWindows(message.windows)
    else if (message.type === "exit") this.sessionExited(message)
  }

  showWindows(windows) {
    this.windowsTarget.replaceChildren(...windows.map(window => {
      const button = document.createElement("button")
      button.type = "button"
      button.classList.add("tab")
      if (window.active) button.classList.add("tab-active")
      if (AGENT_COLORS[window.agent]) button.classList.add(AGENT_COLORS[window.agent])
      const mark = AGENT_MARKS[window.agent]
      button.textContent = `${window.index}${mark ? ` ${mark}` : ""} ${window.name}`
      button.addEventListener("mousedown", event => event.preventDefault())
      button.addEventListener("click", () => this.connection.sendControl({ type: "select_window", index: window.index }))
      return button
    }))
  }

  // An ended or detached session goes straight back to the sessions list,
  // which says which. Replacing this page keeps Back from returning to it.
  sessionExited({ session_alive }) {
    this.connection.finish()
    this.showState("closed")
    location.replace(session_alive ? this.detachedUrlValue : this.endedUrlValue)
  }

  showState(state) {
    this.statusTarget.dataset.state = state
    this.statusTarget.classList.remove(...Object.values(STATUS_COLORS))
    this.statusTarget.classList.add(STATUS_COLORS[state])
    this.statusTarget.title = state
  }

  // Compose, copy and menu -------------------------------------------------

  openCompose() {
    this.composeDialogTarget.showModal()
    this.composeTextTarget.focus()
  }

  closeCompose() {
    this.composeDialogTarget.close()
    this.term.focus()
  }

  sendCompose(event) {
    this.sendText(this.composeTextTarget.value, { submit: event.params.submit })
    this.composeTextTarget.value = ""
    this.closeCompose()
  }

  async openCopy() {
    const response = await fetch(this.captureUrlValue)
    this.copyTextTarget.textContent = response.ok ? await response.text() : "Couldn't read the pane."
    this.copyDialogTarget.showModal()
    this.copyTextTarget.scrollTop = this.copyTextTarget.scrollHeight
  }

  openMenu() {
    this.menuTarget.showModal()
  }

  closeMenu() {
    this.menuTarget.close()
  }

  // Storage can throw in private windows
  readStorage(key) {
    try { return localStorage.getItem(key) } catch { return null }
  }

  writeStorage(key, value) {
    try { localStorage.setItem(key, value) } catch { /* only a preference */ }
  }
}

// Overbee's desktop app: Electron windows of Chromium tabs onto an overbee.
//
// Each tab is a web view of its own (a WebContentsView), so switching keeps
// its terminal, editor or chat as it was, and a project's tabs move to a new
// window as they are (the project's right-click menu in the strip). Ctrl+Shift+N
// opens another window, on the home tab. A strip along the top, overbee's own
// /desktop/tabs page, shows the tabs grouped by project, each with the pill of
// its tools (Project, rbbot, Terminal, Editor). Pages say which project and
// tool they are (app/javascript/desktop.js, through preload.js), and send the
// desktop shortcuts, which the window takes before any page sees them (Ctrl+W,
// Ctrl+Tab, F11...).
//
// With no url setting, it opens this machine's own overbee, the native
// environment on 127.0.0.1:3337, starting it if it isn't running: the
// package's overbee-server (server), or a checkout's bin/native when root
// names one. The server it started stops when it quits. So does the SearXNG
// it starts beside it, for web_search, the package's (searxng), when nothing
// answers on SearXNG's port already.
//
// Each setting is a flag, an environment variable, or a key in
// ~/.config/overbee/desktop.yml (settings.js):
//
//     overbee-desktop [--url URL] [--native-port PORT] [--searxng-port PORT]
//                     [--root DIR] [--server PATH] [--searxng PATH]

const { app, BaseWindow, BrowserWindow, WebContentsView, Menu, Notification, clipboard, dialog, ipcMain, nativeImage, session, shell } = require("electron")
const { spawn } = require("node:child_process")
const fs = require("node:fs")
const http = require("node:http")
const https = require("node:https")
const os = require("node:os")
const path = require("node:path")
const { Downloads, freePath } = require("./downloads")
const settings = require("./settings")

// Electron's argv has Chromium's switches and the app's directory too
const SETTINGS = settings.load({ argv: process.argv.slice(1) })
if (SETTINGS.help) {
  process.stdout.write(settings.usage())
  process.exit(0)
}

const APP_ID = "io.mrks.Overbee"
const TOOLS = ["home", "rbbot", "terminal", "editor"]
const xdg = (name, fallback) => process.env[name] || path.join(os.homedir(), fallback)
const DATA = path.join(xdg("XDG_DATA_HOME", ".local/share"), "overbee-desktop")
const CACHE = path.join(xdg("XDG_CACHE_HOME", ".cache"), "overbee-desktop")
const STATE_DIR = path.join(xdg("XDG_STATE_HOME", ".local/state"), "overbee-desktop")
const STATE = path.join(STATE_DIR, "tabs.json")
const SERVER_LOG = path.join(STATE_DIR, "server.log")
const NATIVE_PORT = SETTINGS.nativePort
// SearXNG's, where the native overbee looks for it (config/environments/native.rb)
const SEARXNG_PORT = SETTINGS.searxngPort
const SEARXNG_LOG = path.join(STATE_DIR, "searxng.log")
const DOWNLOADS = path.join(STATE_DIR, "downloads.json")
const STRIP_HEIGHT = 40
// The downloads list under the strip's button: its view's width, and the
// clear margin round its card, for its shadow (/desktop/downloads)
const PANEL_WIDTH = 400
const PANEL_MARGIN = 8

// Until the first page sends my bindings (Keybindings' desktop defaults)
const FALLBACK_BINDINGS = {
  new_tab: "Ctrl+T", new_window: "Ctrl+Shift+N", close_tab: "Ctrl+W", next_tab: "Ctrl+Tab", prev_tab: "Ctrl+Shift+Tab",
  next_project: "Ctrl+PageDown", prev_project: "Ctrl+PageUp", fullscreen: "F11", reload: "F5",
  reload_alt: "Ctrl+R", back: "Alt+ArrowLeft", forward: "Alt+ArrowRight",
  zoom_in: "Ctrl+=", zoom_out: "Ctrl+-", zoom_reset: "Ctrl+0", quit: "Ctrl+Q",
  ...Object.fromEntries([1, 2, 3, 4, 5, 6, 7, 8, 9].map((n) => [`project_${n}`, `Alt+${n}`])),
}

// The bindings a page sent, with the defaults for actions it doesn't know, as
// an overbee older than this app sends. One it sent empty is unbound.
function pageBindings(sent) {
  sent = sent && typeof sent === "object" && !Array.isArray(sent) ? sent : {}
  const merged = { ...FALLBACK_BINDINGS, ...sent }
  return Object.fromEntries(Object.entries(merged).filter(([, combo]) => combo))
}

// A browser's zoom steps
const ZOOMS = [0.5, 0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
// Keys that are another's too, as a browser takes them: Ctrl++ (Shift+=, or the
// keypad's) zooms in as Ctrl+= does
const ALIASES = { "Ctrl++": "Ctrl+=", "Ctrl+_": "Ctrl+-" }
// What the shell does itself; the rest a page does, sent there
const PAGE_ACTIONS = new Set(["cheat_sheet", "focus_search"])

// DOM key names, as Keybindings.normalize spells them
const NAMED_KEYS = new Set([
  "Tab", "Enter", "Escape", "Backspace", "Delete", "Insert", "Home", "End", "PageUp", "PageDown",
  "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", ...Array.from({ length: 12 }, (_, i) => `F${i + 1}`),
])

// /hosts/<host>/projects/<key>[/terminal/new|/editor|/chats/...|/attachments/1],
// or a session's terminal. An attachment's page, and its file, are the Project tab's.
const PROJECT_PATH = /^\/hosts\/([^/]+)\/projects\/([^/]+)(?:\/(editor)$|\/(terminal)\/new$|\/(chats|compactions)\b.*|\/(?:attachments|uploads)\/\d+$|$)/
const SESSION_PATH = /^\/hosts\/([^/]+)\/sessions\/([^/]+)$/
// Pages with a tab of their own, which a link to them goes back to: Settings, Models
const PAGE_TAB = /^\/(settings|models)(?:\/|$)/
// Pages a tab goes through as it is, wherever they lead
const PASS_THROUGH = /^\/(editors\/|auth\/|sign_in|sign_out|cli\/|rails\/)/
// Files overbee sends as downloads, an upload's, a shared one's, a chat's
// export: they download from the tab they're clicked in, which stays as it
// was, rather than going to the home tab for a page that never comes
const DOWNLOAD_PATH = /\/(download|export)$/
// How long a click, or a form's post, stands for the navigation it starts
const GESTURE_MS = 1000

// A key press's combo, spelt as Keybindings.normalize spells it, from
// before-input-event's input
function comboFor(input) {
  let key = input.key
  let shiftable = NAMED_KEYS.has(key)
  if (key === " ") [key, shiftable] = ["Space", true]
  else if (!shiftable) {
    if ([...key].length !== 1 || /\s|\p{C}/u.test(key)) return null
    if (/^[a-z]$/i.test(key)) [key, shiftable] = [key.toUpperCase(), true]
  }
  const mods = [
    input.control && "Ctrl",
    input.alt && "Alt",
    shiftable && input.shift && "Shift",
    input.meta && "Meta",
  ]
  return [...mods.filter(Boolean), key].join("+")
}

// A key as it's typed, which pages get: their own shortcuts.js handles those
function plain(combo) {
  return !/(^|\+)(Ctrl|Alt|Meta)\+/.test(combo) && !/^(Shift\+)?F\d+$/.test(combo)
}

const safeDecode = (s) => { try { return decodeURIComponent(s) } catch { return s } }

let tabCounter = 0
let shownCounter = 0 // when each tab was last shown, in any window

class Tab {
  constructor(view) {
    this.id = `tab${++tabCounter}`
    this.view = view
    this.page = null // what the page said it is: host, key, name, tool, tools
    this.guess = null // [host, key, tool] from its URL, until it says
    this.shownAt = 0
  }

  get uri() {
    return this.view.webContents.getURL() || ""
  }

  get ident() {
    if (this.page) return [this.page.host, this.page.key, this.page.tool]
    return this.guess
  }

  get group() {
    const ident = this.ident
    return ident ? `${ident[0]}/${ident[1]}` : "home"
  }

  get title() {
    return this.view.webContents.getTitle() || this.uri
  }
}

const sameIdent = (a, b) => !!a && !!b && a[0] === b[0] && a[1] === b[1] && a[2] === b[2]

// The app's windows, in the order they're kept in STATE, and what they share:
// the bindings the pages sent, and the tabs' zoom, as a browser's is the
// site's; the strip stays as it is
const windows = []
const shared = { bindings: { ...FALLBACK_BINDINGS }, zoom: 1.0 }
let lastFocused = null
let quitting = false // windows closing as the app quits stay in STATE

const windowFor = (contents) => windows.find((w) => w.owns(contents)) || null

// The strip's session: one of its own, which only its zoom is, as Chromium
// zooms an origin, every view onto it, and the strip is overbee's too. Its
// requests go through the tabs' session, with their cookies. Its WebSocket,
// the cable notifications come on, can't, as only http and https can be
// handled, so it's given overbee's cookies, or overbee turns it away as
// signed out. Once, for every window's strip: a protocol is only handled once.
let stripSessionMade = null
function stripSession(origin) {
  if (stripSessionMade) return stripSessionMade
  const ses = session.fromPartition("overbee-strip")
  ses.protocol.handle("http", (request) => session.defaultSession.fetch(request, { bypassCustomProtocolHandlers: true }))
  ses.protocol.handle("https", (request) => session.defaultSession.fetch(request, { bypassCustomProtocolHandlers: true }))
  const cable = origin.replace(/^http/, "ws")
  ses.webRequest.onBeforeSendHeaders({ urls: ["ws://*/*", "wss://*/*"] }, async ({ url, requestHeaders }, callback) => {
    if (new URL(url).origin !== cable) return callback({ requestHeaders })
    const cookies = await session.defaultSession.cookies.get({ url: url.replace(/^ws/, "http") }).catch(() => [])
    const Cookie = cookies.map(({ name, value }) => `${name}=${value}`).join("; ")
    callback({ requestHeaders: Cookie ? { ...requestHeaders, Cookie } : requestHeaders })
  })
  ses.setUserAgent(session.defaultSession.getUserAgent())
  stripSessionMade = ses
  return ses
}

class Window {
  // state: the tabs it's to open, as STATE keeps them ({ tabs, current }), or
  // adopt: the tabs of another window it's to take, as they are. Neither, and
  // it opens the home tab.
  constructor(base, icon, { state = null, adopt = null } = {}) {
    this.base = base.replace(/\/+$/, "")
    this.origin = new URL(this.base).origin
    this.icon = icon
    this.state = state
    this.tabs = []
    this.history = [] // tab ids, most recently shown last
    this.recording = false
    this.stripReady = false
    this.signedOut = false // the strip's signed out, and a tab signs in below it
    this.restored = false
    this.closed = false
    this.visible = null
    // the downloads list, a view of its own over the tabs, made as it's first opened
    this.panel = null
    this.panelOpen = false
    this.panelClosedAt = 0
    this.panelRight = 0 // its button's right edge, from the window's
    this.panelHeight = 160 // what its page asks for, till it says
    windows.push(this)
    lastFocused = this

    // No title bar: the strip is the window's, with its own close button, and
    // moves the window when it's dragged (its app-region, below). Frameless,
    // the window still draws its shadow and resize edges on Wayland.
    this.win = new BaseWindow({
      title: "Overbee", width: 1400, height: 900, frame: false, show: false,
      backgroundColor: "#e5e7eb", icon,
    })
    this.win.on("resize", () => this.layout())
    this.win.on("enter-full-screen", () => this.layout())
    this.win.on("leave-full-screen", () => this.layout())
    this.win.on("focus", () => { lastFocused = this })
    this.win.on("closed", () => this.onClosed())

    this.strip = this.makeView(stripSession(this.origin))
    this.strip.webContents.on("did-start-navigation", (details) => {
      if (details.isMainFrame && !details.isSameDocument) this.stripReady = false
    })
    // The tabs load once the strip has, which has its cookies by then:
    // loaded side by side, with none yet, each page started a session of
    // its own, and the last cookie set left the others' CSRF tokens stale
    // (the editor's start then got a 422). Signed out, the strip is its
    // signed-out page, and one tab signs in, the window's own tabs waiting
    // for the strip that follows (onMessage's strip-ready).
    const stripLoaded = () => {
      this.dressStrip()
      this.signedOut = this.isSignedOutStrip(this.strip.webContents.getURL())
      if (this.signedOut) {
        if (!this.restored && !this.tabs.length) this.openTab(`${this.base}/`)
      } else if (!this.restored) {
        this.restored = true
        this.restore()
      }
    }
    this.strip.webContents.on("did-finish-load", stripLoaded)
    this.strip.webContents.on("did-fail-load", (_e, code, _d, _u, isMainFrame) => isMainFrame && code !== -3 && stripLoaded())
    // the strip is one page; it never goes anywhere it's clicked to
    this.strip.webContents.on("will-navigate", (event) => {
      if (Date.now() - this.strip.clickedAt < GESTURE_MS) event.preventDefault()
    })
    this.strip.webContents.setWindowOpenHandler(() => ({ action: "deny" }))
    this.win.contentView.addChildView(this.strip)

    this.layout()
    this.strip.webContents.loadURL(`${this.base}/desktop/tabs`)
    // tabs from another window have loaded already: they're here at once
    if (adopt?.length) {
      this.restored = true
      for (const tab of adopt) this.attach(tab)
      this.history = [...adopt].sort((a, b) => a.shownAt - b.shownAt).map((t) => t.id)
      this.showTab(this.find(this.history.at(-1)))
    }
    this.win.show()
  }

  // Whether a page's contents are this window's: its strip, its downloads
  // list, or a tab's
  owns(contents) {
    return contents === this.strip.webContents || this.isPanel(contents) || !!this.tabFor(contents)
  }

  isPanel(contents) {
    return !!this.panel && contents === this.panel.webContents
  }

  // As it's closed: kept out of STATE, unless the app is quitting, and its
  // tabs closed with it. The last window's quits the app.
  onClosed() {
    this.closed = true
    windows.splice(windows.indexOf(this), 1)
    if (lastFocused === this) lastFocused = windows.at(-1) || null
    if (quitting) return
    for (const view of [this.strip, this.panel, ...this.tabs.map((t) => t.view)].filter(Boolean)) {
      try { view.webContents.close() } catch { /* gone already */ }
    }
    if (windows.length) saveState()
    else app.quit()
  }

  focus() {
    if (this.win.isMinimized()) this.win.restore()
    this.win.show()
    this.win.focus()
  }

  // Web views

  makeView(viewSession) {
    const view = new WebContentsView({
      webPreferences: {
        session: viewSession || session.defaultSession,
        preload: path.join(__dirname, "preload.js"),
        contextIsolation: true,
        sandbox: true,
        nodeIntegrationInSubFrames: true, // the preload, in every frame, as window.overbeeDesktop was
        spellcheck: false,
      },
    })
    view.clickedAt = 0 // its last click, and form it posted, for the navigation that follows
    view.posted = null
    view.owner = this // the window it's in, which a tab's moves to another's
    view.focused = null // what has its page's focus: "terminal", "editor" or null (preload.js)
    view.webContents.on("did-navigate", () => { view.focused = null })
    view.webContents.on("before-input-event", (event, input) => view.owner.onKey(event, input, view))
    view.webContents.on("context-menu", (_e, params) => view.owner.contextMenu(view, params))
    view.webContents.on("did-finish-load", () => view.owner.matchBackground(view))
    return view
  }

  // The view's background as its page's, so a resize shows it, not white,
  // where the page hasn't drawn yet
  matchBackground(view) {
    if (view === this.panel) return // see-through, round its card
    view.webContents.executeJavaScript(
      `(() => { const s = getComputedStyle(document.body || document.documentElement);
         const c = s.backgroundColor; return c === "rgba(0, 0, 0, 0)" ? getComputedStyle(document.documentElement).backgroundColor : c })()`,
    ).then((color) => {
      const match = /rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?/.exec(color || "")
      if (!match || match[4] === "0") return
      const hex = "#" + match.slice(1, 4).map((n) => (+n).toString(16).padStart(2, "0")).join("")
      view.setBackgroundColor(hex)
      if (view === this.strip) this.win.setBackgroundColor(hex)
    }).catch(() => {})
  }

  // The strip's empty space is the window's title bar: Chromium moves the
  // window for an app-region drag, which a page can't ask for itself
  dressStrip() {
    this.strip.webContents.insertCSS(`
      [data-controller~="desktop-tabs"] { -webkit-app-region: drag; app-region: drag; }
      [data-controller~="desktop-tabs"] button, [data-controller~="desktop-tabs"] a,
      [data-controller~="desktop-tabs"] input { -webkit-app-region: no-drag; app-region: no-drag; }
    `).catch(() => {})
  }

  contextMenu(view, params) {
    const contents = view.webContents
    const items = []
    // an image, as a video's own ⋮ menu has Download: saved as any download is (trackDownloads)
    if (params.mediaType === "image" && /^(https?|data|blob):/.test(params.srcURL)) {
      items.push(
        { label: "Save Image", click: () => contents.downloadURL(params.srcURL) },
        { label: "Copy Image", click: () => contents.copyImageAt(params.x, params.y) },
        { label: "Copy Image Address", click: () => clipboard.writeText(params.srcURL) },
        { type: "separator" },
      )
    }
    if (params.linkURL) items.push({ label: "Copy Link", click: () => clipboard.writeText(params.linkURL) })
    if (params.isEditable) {
      items.push(
        { label: "Cut", role: "cut", enabled: params.editFlags.canCut },
        { label: "Copy", role: "copy", enabled: params.editFlags.canCopy },
        { label: "Paste", role: "paste", enabled: params.editFlags.canPaste },
        { label: "Select All", role: "selectAll" },
      )
    } else if (params.selectionText) {
      items.push({ label: "Copy", role: "copy" })
    }
    if (items.length) items.push({ type: "separator" })
    items.push({ label: "Inspect Element", click: () => contents.inspectElement(params.x, params.y) })
    Menu.buildFromTemplate(items).popup()
  }

  // A project's name in the strip, right-clicked
  groupMenu(gid) {
    Menu.buildFromTemplate([
      { label: "Move to New Window", click: () => this.moveGroupToNewWindow(gid) },
      { type: "separator" },
      { label: "Close", click: () => this.run("close_group", { group: gid }) },
    ]).popup()
  }

  layout() {
    const { width, height } = this.win.getContentBounds()
    this.strip.setBounds({ x: 0, y: 0, width, height: STRIP_HEIGHT })
    // Only the tab that shows is laid out; the others when they're shown, so
    // a resize doesn't relayout every page
    if (this.visible) this.visible.view.setBounds({ x: 0, y: STRIP_HEIGHT, width, height: Math.max(0, height - STRIP_HEIGHT) })
    if (this.panelOpen) this.layoutPanel()
  }

  // Whether uri is overbee's sign-in page, where being signed out sends a tab
  isSignIn(uri) {
    return uri.startsWith(this.origin) && safePath(uri) === "/sign_in"
  }

  // Whether uri is where being signed out sends the strip: its own signed-out
  // page, or the sign-in page, from an overbee older than that
  isSignedOutStrip(uri) {
    return this.isSignIn(uri) || (uri.startsWith(this.origin) && safePath(uri) === "/desktop/signed_out")
  }

  openTab(uri, { after = null, show = true } = {}) {
    const tab = new Tab(this.makeView())
    tab.guess = this.identFor(uri)
    // the window it's in, as it moves
    const owner = () => tab.view.owner
    const contents = tab.view.webContents
    contents.on("will-navigate", (event) => owner().onNavigate(tab, event))
    contents.setWindowOpenHandler((details) => owner().onOpenWindow(tab, details))
    contents.on("page-title-updated", () => owner().changed())
    contents.on("did-navigate", () => contents.setZoomFactor(shared.zoom))
    contents.on("did-finish-load", () => owner().onLoad(tab))
    contents.on("did-fail-load", (_e, code, _d, _u, isMainFrame) => isMainFrame && code !== -3 && owner().onLoad(tab))
    contents.on("close", () => owner().closeTab(tab))
    // beside the rest of its project's tabs, or after the one it came from,
    // and the rest of that one's project's
    const group = tab.group
    let index = null
    if (group !== "home") this.tabs.forEach((t, i) => { if (t.group === group) index = i })
    if (index === null && after && this.tabs.includes(after)) index = this.tabs.findLastIndex((t) => t.group === after.group)
    this.attach(tab, index === null ? this.tabs.length : index + 1)
    contents.loadURL(uri)
    if (show) this.showTab(tab)
    else this.changed()
    return tab
  }

  // Puts a tab in this window, hidden, at index in the strip
  attach(tab, index = this.tabs.length) {
    tab.view.owner = this
    tab.view.setVisible(false)
    this.tabs.splice(index, 0, tab)
    this.win.contentView.addChildView(tab.view)
    // the downloads list stays on top
    if (this.panelOpen) this.win.contentView.addChildView(this.panel)
  }

  // Takes a tab out of this window, as it is, for another
  detach(tab) {
    this.tabs = this.tabs.filter((t) => t !== tab)
    this.history = this.history.filter((id) => id !== tab.id)
    if (this.visible === tab) this.visible = null
    this.win.contentView.removeChildView(tab.view)
  }

  showTab(tab) {
    if (this.visible !== tab) {
      const previous = this.visible
      this.visible = tab
      this.layout()
      tab.view.setVisible(true)
      if (previous && previous !== tab) previous.view.setVisible(false)
    }
    this.history = [...this.history.filter((id) => id !== tab.id), tab.id]
    tab.shownAt = ++shownCounter
    tab.view.webContents.focus()
    this.changed()
  }

  // The tab to show once the one shown has gone: the last shown, or the home
  // tab when there are none
  showLast() {
    if (!this.tabs.length) {
      this.openTab(`${this.base}/`)
      return
    }
    this.showTab((this.history.length && this.find(this.history.at(-1))) || this.tabs.at(-1))
  }

  closeTab(tab) {
    if (this.closed || !this.tabs.includes(tab)) return
    this.detach(tab)
    tab.view.webContents.close()
    this.showLast()
  }

  // A project's tabs, as they are, to a window of their own
  moveGroupToNewWindow(gid) {
    const tabs = this.groups().get(gid)
    if (!tabs || gid === "home") return
    for (const tab of tabs) this.detach(tab)
    this.showLast()
    new Window(this.base, this.icon, { adopt: tabs })
    saveState()
  }

  get current() {
    return this.visible && this.tabs.includes(this.visible) ? this.visible : null
  }

  find(tabId) {
    return this.tabs.find((t) => t.id === tabId) || null
  }

  tabFor(contents) {
    return this.tabs.find((t) => t.view.webContents === contents) || null
  }

  // Navigation: a project's tool goes to its own tab, and a page that's
  // no project's to the home tab, so each tab stays one tool

  identFor(uri) {
    if (!uri.startsWith(this.origin)) return null
    let pathname
    try { pathname = new URL(uri).pathname } catch { return null }
    let match = PROJECT_PATH.exec(pathname)
    if (match) return [safeDecode(match[1]), safeDecode(match[2]), match[3] || match[4] || (match[5] ? "rbbot" : "home")]
    match = SESSION_PATH.exec(pathname)
    if (match) return [safeDecode(match[1]), `session:${safeDecode(match[2])}`, "terminal"]
    return null
  }

  // A page's own navigation (a link, a form, or its script), before it goes;
  // the shell's loadURL and redirects don't come here
  onNavigate(tab, event) {
    if (!event.isMainFrame || event.isSameDocument) return
    const uri = event.url
    if (!/^https?:/.test(uri)) return
    const clicked = Date.now() - tab.view.clickedAt < GESTURE_MS
    const posted = tab.view.posted && Date.now() - tab.view.posted.at < GESTURE_MS && tab.view.posted.url === uri
    if (!uri.startsWith(this.origin)) {
      // Other sites open in the browser, but signing in goes through here: a
      // form a page posts (underbee's password or GitHub button, GitHub's own
      // login), which a browser would only GET, and a tab that's on another
      // site, signing in there, following its links on that site
      if (clicked && !posted && !this.signingIn(tab, uri)) {
        event.preventDefault()
        shell.openExternal(uri)
      }
      return
    }
    const pathname = new URL(uri).pathname
    if (PASS_THROUGH.test(pathname) || DOWNLOAD_PATH.test(pathname) || posted) return
    if (this.navigate(uri, { fromTab: tab, scripted: !clicked })) event.preventDefault()
  }

  // Whether tab is on another site, which only a sign-in's redirect takes it
  // to, and uri is on that site too
  signingIn(tab, uri) {
    if (tab.uri.startsWith(this.origin)) return false
    try { return new URL(tab.uri).origin === new URL(uri).origin } catch { return false }
  }

  // window.open, or a link to a new window
  onOpenWindow(tab, { url }) {
    if (!/^https?:/.test(url)) return { action: "deny" }
    if (!url.startsWith(this.origin)) shell.openExternal(url)
    else if (DOWNLOAD_PATH.test(new URL(url).pathname)) tab.view.webContents.downloadURL(url)
    else if (!PASS_THROUGH.test(new URL(url).pathname) && !this.navigate(url, { fromTab: tab })) tab.view.webContents.loadURL(url)
    return { action: "deny" }
  }

  // Goes to uri in the tab it belongs in. False when that's fromTab, to load there.
  navigate(uri, { fromTab = null, scripted = false } = {}) {
    const target = this.identFor(uri)
    const here = fromTab ? fromTab.ident : null
    if (target) {
      const same = this.tabs.find((t) => sameIdent(t.ident, target)) || null
      if (same && same === fromTab) return false
      if (same) {
        // Project's tab goes to the page or attachment, and rbbot's to the
        // chat, or to a new one with the message it's given (a pull request's
        // Review), as its tab's already on a new chat. A terminal or editor
        // stays as it was.
        const wanted = new URL(uri)
        if (["home", "rbbot"].includes(target[2]) && (wanted.pathname !== safePath(same.uri) || wanted.search)) same.view.webContents.loadURL(uri)
        this.showTab(same)
        return true
      }
      if (fromTab && here === null && ["", "about:blank"].includes(fromTab.uri)) {
        fromTab.guess = target
        return false
      }
      this.openTab(uri, { after: fromTab })
      return true
    }
    const page = pageTabFor(uri)
    if (page) {
      const same = this.tabs.find((t) => t.ident === null && pageTabFor(t.uri) === page) || null
      if (same && same === fromTab) return false
      if (same) {
        if (uri !== same.uri) same.view.webContents.loadURL(uri)
        this.showTab(same)
      } else {
        this.openTab(uri, { after: fromTab })
      }
      return true
    }
    if (fromTab && here === null && !pageTabFor(fromTab.uri)) return false
    const home = [...this.tabs].reverse().find((t) => t.ident === null && !pageTabFor(t.uri))
    if (home) {
      home.view.webContents.loadURL(uri)
      this.showTab(home)
    } else {
      this.openTab(uri, { after: fromTab })
    }
    // a page that went off by itself, like an ended terminal, is done
    if (scripted && fromTab) this.closeTab(fromTab)
    return true
  }

  onLoad(tab) {
    if (!this.tabs.includes(tab)) return
    if (tab.page === null) tab.guess = this.identFor(tab.uri) || tab.guess
    // signing in happened in a tab; the strip was asked before it, as were
    // the other windows' strips, signed out too
    if (!this.stripReady && tab.uri.startsWith(this.origin) && !PASS_THROUGH.test(safePath(tab.uri))) {
      for (const w of windows) if (w === this || w.signedOut) w.reloadStrip()
    } else if (this.isSignIn(tab.uri)) {
      // signed out, as only that lands on the sign-in page: every strip is too
      for (const w of windows) if (!w.signedOut) w.reloadStrip()
    }
    this.changed()
  }

  reloadStrip() {
    this.strip.webContents.loadURL(`${this.base}/desktop/tabs`)
  }

  // Messages from pages and the strip (preload.js)

  onMessage(contents, raw) {
    let message
    try { message = JSON.parse(raw) } catch { message = {} }
    if (!message || typeof message !== "object") return
    const kind = message.type
    if (kind === "notify") {
      notify(this, message)
      return
    }
    if (kind === "downloads") {
      this.onDownloads(contents, message)
      return
    }
    if (contents === this.strip.webContents) {
      if (kind === "strip-ready") {
        this.stripReady = true
        this.signedOut = false
        if (!this.restored) this.restoreAfterSignIn()
        this.changed()
        this.showDownloads()
      } else if (kind === "bindings") {
        shared.bindings = pageBindings(message.bindings)
      } else if (kind === "action") {
        this.run(message.action, message)
      }
      return
    }
    const tab = this.tabFor(contents)
    if (kind === "page" && tab) {
      tab.page = message.page && typeof message.page === "object" ? message.page : null
      this.regroup(tab)
      this.changed()
    } else if (kind === "bindings") {
      shared.bindings = pageBindings(message.bindings)
    } else if (kind === "recording") {
      this.recording = !!message.on
    } else if (kind === "action") {
      this.run(message.action, message)
    }
  }

  viewFor(contents) {
    if (contents === this.strip.webContents) return this.strip
    if (this.isPanel(contents)) return this.panel
    return this.tabFor(contents)?.view || null
  }

  // Downloads: the strip's button, and the list it opens under it, a page of
  // its own (/desktop/downloads) in a view over the tabs, as the strip's
  // view is only the strip's height. Clicking anywhere else closes it.

  onDownloads(contents, message) {
    const action = message.action
    if (contents === this.strip.webContents) {
      if (action === "toggle") this.togglePanel(message.rect)
      return
    }
    if (!this.isPanel(contents)) return
    const item = typeof message.id === "string" ? downloads.find(message.id) : null
    if (action === "ready") {
      this.showDownloads()
    } else if (action === "size") {
      const height = parseInt(message.height, 10)
      if (height > 0) this.panelHeight = height
      if (this.panelOpen) this.layoutPanel()
    } else if (action === "close") {
      this.closePanel({ refocus: true })
    } else if (action === "open" && item?.state === "completed") {
      shell.openPath(item.path)
    } else if (action === "show" && item?.state === "completed") {
      shell.showItemInFolder(item.path)
    } else if (action === "cancel" && item) {
      // gone from the list as it stops, along with the part it had
      liveDownloads.get(item.id)?.cancel()
      downloads.dismiss(item.id)
    } else if (action === "dismiss" && item) {
      downloads.dismiss(item.id)
    } else if (action === "dismiss_all") {
      downloads.dismissAll()
    } else if (action === "always" && downloads.lastFolder) {
      downloads.setFolder(downloads.lastFolder)
    } else if (action === "ask") {
      downloads.setFolder(null)
    } else if (action === "choose") {
      this.chooseDownloadsFolder()
    }
  }

  // The click on the button that closed it, as the list lost focus to the
  // strip, doesn't open it again
  togglePanel(rect) {
    if (this.panelOpen) {
      this.closePanel({ refocus: true })
      return
    }
    if (Date.now() - this.panelClosedAt < 300 || !downloads.items.length) return
    const { width } = this.win.getContentBounds()
    if (rect && Number.isFinite(rect.x) && Number.isFinite(rect.width)) this.panelRight = Math.max(0, width - (rect.x + rect.width))
    this.openPanel()
  }

  openPanel() {
    if (!this.panel) this.makePanel()
    this.panelOpen = true
    this.win.contentView.addChildView(this.panel) // on top of the tabs
    this.layoutPanel()
    this.panel.webContents.focus()
    downloads.seen()
    this.showDownloads()
  }

  closePanel({ refocus = false } = {}) {
    if (!this.panelOpen) return
    this.panelOpen = false
    this.panelClosedAt = Date.now()
    this.win.contentView.removeChildView(this.panel)
    if (refocus) this.current?.view.webContents.focus()
  }

  // Under its button, its right edge at the button's, as high as its page
  // asks for, up to the window's bottom
  layoutPanel() {
    const { width, height } = this.win.getContentBounds()
    const panelWidth = Math.min(PANEL_WIDTH, width)
    const right = width - this.panelRight + PANEL_MARGIN
    const x = Math.max(0, Math.min(right - panelWidth, width - panelWidth))
    const panelHeight = Math.max(0, Math.min(this.panelHeight, height - STRIP_HEIGHT))
    this.panel.setBounds({ x, y: STRIP_HEIGHT, width: panelWidth, height: panelHeight })
  }

  makePanel() {
    this.panel = this.makeView(stripSession(this.origin))
    const contents = this.panel.webContents
    this.panel.setBackgroundColor("#00000000")
    contents.on("dom-ready", () => {
      contents.insertCSS("html, body { background: transparent !important; }").catch(() => {})
    })
    contents.on("blur", () => this.closePanel())
    contents.on("will-navigate", (event) => event.preventDefault())
    contents.setWindowOpenHandler(() => ({ action: "deny" }))
    contents.loadURL(`${this.base}/desktop/downloads`)
  }

  // The strip's button, and the list, as they are now. Older strips have
  // no downloads, and don't hear of them.
  showDownloads(summary = downloads.summary(), view = null) {
    if (this.stripReady) {
      const script = `window.overbeeTabStrip && window.overbeeTabStrip.downloads && window.overbeeTabStrip.downloads(${JSON.stringify(summary)})`
      this.strip.webContents.executeJavaScript(script).catch(() => {})
    }
    if (!this.panelOpen) return
    if (!summary.count) {
      this.closePanel({ refocus: true })
      return
    }
    const script = `window.overbeeDownloads && window.overbeeDownloads.update(${JSON.stringify(view || downloads.view())})`
    this.panel.webContents.executeJavaScript(script).catch(() => {})
  }

  // A folder to save every download to, without asking, from the list's
  // Choose…, which opens again once it's picked
  async chooseDownloadsFolder() {
    const reopen = this.panelOpen
    const { canceled, filePaths } = await dialog.showOpenDialog(this.win, {
      title: "Save downloads to", buttonLabel: "Save here",
      defaultPath: downloads.folder || downloads.lastFolder || app.getPath("downloads"),
      properties: ["openDirectory", "createDirectory"],
    })
    if (!canceled && filePaths[0]) downloads.setFolder(filePaths[0])
    if (reopen && !this.closed && downloads.items.length) this.openPanel()
  }

  // Moves a tab beside the rest of its project's, as it says what it is
  regroup(tab) {
    const group = tab.group
    if (group === "home") return
    const others = this.tabs.map((t, i) => (t.group === group && t !== tab ? i : -1)).filter((i) => i >= 0)
    if (others.length && Math.abs(this.tabs.indexOf(tab) - others.at(-1)) > 1) {
      this.tabs = this.tabs.filter((t) => t !== tab)
      const last = this.tabs.findLastIndex((t) => t.group === group)
      this.tabs.splice(last + 1, 0, tab)
    }
  }

  // Groups, in the strip's order

  groups() {
    const groups = new Map()
    for (const tab of this.tabs) {
      if (!groups.has(tab.group)) groups.set(tab.group, [])
      groups.get(tab.group).push(tab)
    }
    const rank = (t) => (t.ident && TOOLS.includes(t.ident[2]) ? TOOLS.indexOf(t.ident[2]) : 0)
    for (const tabs of groups.values()) tabs.sort((a, b) => rank(a) - rank(b))
    return groups
  }

  changed() {
    const current = this.current
    if (current) this.win.setTitle(current.title || "Overbee")
    saveState()
    if (!this.stripReady) return
    let number = 0
    const out = []
    for (const [gid, tabs] of this.groups()) {
      const page = tabs.find((t) => t.page)?.page
      const home = gid === "home"
      if (!home) number += 1
      const ident = tabs[0].ident
      out.push({
        id: gid, home, number: home ? null : number,
        title: page?.name || (ident ? ident[1].replace(/^session:/, "") : "Overbee"),
        subtitle: ident ? ident[0] : "",
        local: page ? page.local !== false : true,
        active: tabs.includes(current),
        tools: page?.tools || {},
        tabs: tabs.map((t) => ({ id: t.id, title: t.title, tool: t.ident ? t.ident[2] : null, active: t === current })),
      })
    }
    // windows: what this app does that an older one doesn't, for the strip
    const state = { groups: out, windows: true }
    const script = `window.overbeeTabStrip && window.overbeeTabStrip.update(${JSON.stringify(state)})`
    this.strip.webContents.executeJavaScript(script).catch(() => {})
  }

  // Actions, from shortcuts, pages and the strip

  run(action, message = {}) {
    action = typeof action === "string" ? action : ""
    const current = this.current
    const groups = [...this.groups()]
    const ordered = groups.flatMap(([, tabs]) => tabs)
    const projects = groups.filter(([gid]) => gid !== "home")
    const lastShown = (tabs) => tabs.reduce((best, t) => (this.history.indexOf(t.id) > this.history.indexOf(best.id) ? t : best))
    const groupTabs = (gid) => groups.find(([id]) => id === gid)?.[1]
    let tab

    if (action === "switch" && (tab = this.find(message.tab))) {
      if (tab === current) this.restartTool(tab)
      this.showTab(tab)
    } else if (action === "switch_group") {
      const tabs = groupTabs(message.group)
      if (tabs) this.showTab(lastShown(tabs))
    } else if (action === "close" && (tab = this.find(message.tab))) {
      this.closeTab(tab)
    } else if (action === "close_group") {
      for (const t of groupTabs(message.group) || []) this.closeTab(t)
    } else if (action === "move_group" && groupTabs(message.group)) {
      // the strip's order, as a group was dropped in it
      const ids = groups.map(([gid]) => gid).filter((gid) => gid !== message.group)
      const at = Math.max(0, Math.min(parseInt(message.index, 10) || 0, ids.length))
      ids.splice(at, 0, message.group)
      const byGroup = this.groups()
      this.tabs = ids.flatMap((gid) => byGroup.get(gid))
      this.changed()
    } else if (action === "open" && typeof message.url === "string" && message.url) {
      const url = message.url
      this.navigate(url.startsWith("http") ? url : this.base + url)
    } else if (action === "new_tab") {
      // always at the strip's right end, never between projects' tabs
      this.openTab(`${this.base}/`)
    } else if (action === "new_window") {
      new Window(this.base, this.icon)
    } else if (action === "close_window") {
      this.win.close()
    } else if (action === "group_menu" && groupTabs(message.group) && message.group !== "home") {
      this.groupMenu(message.group)
    } else if (action === "move_group_to_window") {
      this.moveGroupToNewWindow(message.group)
    } else if (action === "close_tab" && current) {
      this.closeTab(current)
    } else if ((action === "next_tab" || action === "prev_tab") && ordered.includes(current)) {
      const step = action === "next_tab" ? 1 : -1
      this.showTab(ordered[(ordered.indexOf(current) + step + ordered.length) % ordered.length])
    } else if ((action === "next_project" || action === "prev_project") && groups.length) {
      // the strip's groups, in its order, the home tab's among them; with none
      // current, the first or last
      const step = action === "next_project" ? 1 : -1
      const ids = groups.map(([gid]) => gid)
      const here = current && ids.includes(current.group) ? ids.indexOf(current.group) : step === 1 ? -1 : 0
      this.showTab(lastShown(groups[(here + step + groups.length) % groups.length][1]))
    } else if (/^project_\d+$/.test(action)) {
      const n = parseInt(action.slice(8), 10) - 1
      if (n >= 0 && n < projects.length) this.showTab(lastShown(projects[n][1]))
    } else if ((action === "next_tool" || action === "prev_tool") && current && current.ident) {
      this.switchTool(current, action === "next_tool" ? 1 : -1)
    } else if (action === "quit") {
      app.quit()
    } else if (action === "maximize") {
      if (this.win.isMaximized()) this.win.unmaximize()
      else this.win.maximize()
    } else if (action === "move_window") {
      // the strip's app-region moves the window (dressStrip)
    } else if (action === "fullscreen") {
      this.win.setFullScreen(!this.win.isFullScreen())
    } else if (action === "zoom_in" || action === "zoom_out" || action === "zoom_reset") {
      setZoom(action)
    } else if ((action === "reload" || action === "reload_alt") && current) {
      current.view.webContents.reload()
    } else if (action === "back" && current?.view.webContents.navigationHistory.canGoBack()) {
      current.view.webContents.navigationHistory.goBack()
    } else if (action === "forward" && current?.view.webContents.navigationHistory.canGoForward()) {
      current.view.webContents.navigationHistory.goForward()
    } else if (action === "dashboard") {
      this.navigate(`${this.base}/`)
    } else if (action === "settings") {
      this.navigate(`${this.base}/settings`)
    } else if (PAGE_ACTIONS.has(action) && current) {
      current.view.webContents.executeJavaScript(
        `window.overbeeShortcuts && window.overbeeShortcuts.run(${JSON.stringify(action)})`).catch(() => {})
    }
  }

  // Takes a project's tool back to where it starts, as its tab is clicked
  // again: a new chat, the project's page. Not a terminal's, which would
  // start another session.
  restartTool(tab) {
    if (!tab.ident || tab.ident[2] === "terminal") return
    const page = tab.page || this.tabs.find((t) => t.group === tab.group && t.page)?.page
    const [host, key, tool] = tab.ident
    // an attachment's file, in a tab that's shown no page yet, says no tools
    const start = page?.tools?.[tool] || (tool === "home" && `/hosts/${encodeURIComponent(host)}/projects/${encodeURIComponent(key)}`)
    if (start && safePath(this.base + start) !== safePath(tab.uri)) tab.view.webContents.loadURL(this.base + start)
  }

  // The project's next tool, opening it when it has no tab yet
  switchTool(current, step) {
    const page = current.page || this.tabs.find((t) => t.group === current.group && t.page)?.page
    const tools = TOOLS.filter((tool) => (page && page.tools && tool in page.tools) ||
      this.tabs.some((t) => t.group === current.group && t.ident && t.ident[2] === tool))
    if (!tools.includes(current.ident[2])) return
    const tool = tools[(tools.indexOf(current.ident[2]) + step + tools.length) % tools.length]
    const tab = this.tabs.find((t) => t.group === current.group && t.ident && t.ident[2] === tool)
    if (tab) this.showTab(tab)
    else if (page) this.openTab(this.base + page.tools[tool], { after: current })
  }

  // Keys: the desktop shortcuts are the window's, before any page sees them

  onKey(event, input, view) {
    if (input.type !== "keyDown" || this.recording) return
    const combo = comboFor(input)
    if (!combo || plain(combo)) return
    const action = Object.keys(shared.bindings).find((a) => [combo, ALIASES[combo]].includes(shared.bindings[a]))
    if (!action) return
    // a focused terminal's, as its programs take it (XON, an editor's quit)
    if (action === "quit" && view?.focused === "terminal") return
    // a focused editor's, which closes its own tab
    if (action === "close_tab" && view?.focused === "editor") return
    // a focused terminal's or editor's, which move by word with them
    if ((action === "back" || action === "forward") && view?.focused) return
    event.preventDefault()
    this.run(action)
  }

  // What STATE keeps of it: its tabs onto this overbee, and which of them shows
  saved() {
    const tabs = this.tabs.filter((t) => t.uri.startsWith(this.origin))
    return { tabs: tabs.map((t) => t.uri), current: Math.max(0, tabs.indexOf(this.current)) }
  }

  // Opens the tabs it was given, as STATE kept them, or else the home tab
  restore() {
    const state = this.state || {}
    this.state = null
    const uris = Array.isArray(state.tabs) ? state.tabs.filter((u) => typeof u === "string") : []
    if (!uris.length) {
      this.openTab(`${this.base}/`)
      return
    }
    const before = this.tabs.length
    for (const uri of uris) this.openTab(uri, { show: false })
    const index = Number.isInteger(state.current) && state.current < uris.length ? state.current : 0
    this.showTab(this.tabs[before + index])
  }

  // Signed in, in the tab that opened for it: the window's own tabs, kept
  // from last time, in its place, or that tab, home by now, when there are none
  restoreAfterSignIn() {
    this.restored = true
    const signingIn = [...this.tabs]
    if (!Array.isArray(this.state?.tabs) || !this.state.tabs.length) {
      this.state = null
      return
    }
    this.restore()
    for (const tab of signingIn) this.closeTab(tab)
  }
}

// Every window's tabs, and the zoom, kept for next time
function saveState() {
  // nothing's been read back yet to overwrite, while a window hasn't opened its tabs
  if (!windows.length || windows.some((w) => !w.restored)) return
  try {
    fs.mkdirSync(STATE_DIR, { recursive: true })
    fs.writeFileSync(STATE, JSON.stringify({ base: windows[0].base, zoom: shared.zoom, windows: windows.map((w) => w.saved()) }))
  } catch {
    // kept next time, if it can be
  }
}

// What STATE kept: the zoom, and each window's tabs, when they're onto base,
// as their state ({ tabs, current }), or [null], one window of the home tab.
// One from before there were windows is the one window's.
function readState(base) {
  let state
  try { state = JSON.parse(fs.readFileSync(STATE, "utf8")) || {} } catch { state = {} }
  if (typeof state.zoom === "number" && state.zoom >= ZOOMS[0] && state.zoom <= ZOOMS.at(-1)) shared.zoom = state.zoom
  if (state.base !== base) return [null]
  const saved = Array.isArray(state.windows) ? state.windows : [{ tabs: state.tabs, current: state.current }]
  const kept = saved.filter((w) => w && Array.isArray(w.tabs) && w.tabs.length)
  return kept.length ? kept : [null]
}

// Every window's tabs zoomed in or out, as a browser zooms a site
function setZoom(action) {
  if (action === "zoom_reset") shared.zoom = 1.0
  else if (action === "zoom_in") shared.zoom = ZOOMS.find((z) => z > shared.zoom + 0.001) ?? ZOOMS.at(-1)
  else shared.zoom = [...ZOOMS].reverse().find((z) => z < shared.zoom - 0.001) ?? ZOOMS[0]
  for (const window of windows) {
    for (const tab of window.tabs) tab.view.webContents.setZoomFactor(shared.zoom)
  }
  saveState()
}

// Notifications, as a chat's model is done (app/javascript/notifications.js),
// which each window's strip passes on, so each is shown once, even while I'm
// looking at its chat. A click opens the chat, in the window last used.
const NOTIFIED_MS = 60_000
const notified = new Set()
// each kept until it's closed, as one that's garbage collected loses its clicks
const notifications = new Set()

function notify(from, message) {
  const text = (value, max) => (typeof value === "string" ? value.slice(0, max) : "")
  const id = text(message.id, 100)
  const url = text(message.url, 2000)
  if (!id || notified.has(id) || !url.startsWith("/") || !Notification.isSupported()) return
  notified.add(id)
  setTimeout(() => notified.delete(id), NOTIFIED_MS)

  const notification = new Notification({ title: text(message.title, 200), body: text(message.body, 500), icon: from.icon })
  notifications.add(notification)
  notification.on("click", () => {
    const target = lastFocused && !lastFocused.closed ? lastFocused : from
    target.focus()
    target.navigate(target.base + url)
  })
  notification.on("close", () => notifications.delete(notification))
  notification.show()
}

// Which page tab (PAGE_TAB) a URI is, or null
function pageTabFor(uri) {
  const match = PAGE_TAB.exec(safePath(uri))
  return match ? match[1] : null
}

function safePath(uri) {
  try { return new URL(uri).pathname } catch { return "" }
}

// Downloads: an attachment's, a chat's, an image saved from its right-click
// menu, a video's from its ⋮ menu. Each asks where to save it, in the system's
// Save dialog, until the downloads list sets a folder to save them all to,
// each under a name of its own there: "cat.png", then "cat (1).png". Every
// window's strip shows them (downloads.js), the last 20, kept for next time.
let downloads = null // made as the app's ready
const liveDownloads = new Map() // id => Electron's DownloadItem, while it's going
let downloadsShown = null // the next showing of them, a tenth of a second on

// Every window's button and list, a tenth of a second on: bytes come in far
// more often than that
function downloadsChanged() {
  downloadsShown ||= setTimeout(() => {
    downloadsShown = null
    const summary = downloads.summary()
    const view = windows.some((w) => w.panelOpen) ? downloads.view() : null
    for (const window of windows) window.showDownloads(summary, view)
  }, 100)
}

// Whether a window has the list open, where a download's seen as it comes
const downloadsSeen = () => windows.some((w) => w.panelOpen)

function trackDownloads(ses) {
  ses.on("will-download", (_event, item) => {
    const name = item.getFilename() || "download"
    let id = null
    // In the list once its file's chosen: at once, saved to the folder set,
    // or once it's picked in the Save dialog, which Electron shows itself
    // when there's no path. A dialog cancelled, and it's never listed.
    const start = (picked) => {
      id = downloads.add({
        name: path.basename(item.getSavePath()), file: item.getSavePath(), total: item.getTotalBytes(), received: item.getReceivedBytes(), picked, seen: downloadsSeen(),
      }).id
      liveDownloads.set(id, item)
    }
    const folder = downloads.defaultFolder()
    if (folder) {
      item.setSavePath(freePath(folder, name))
      start(false)
    } else {
      const dir = [downloads.lastFolder, app.getPath("downloads")].find((d) => d && fs.existsSync(d)) || os.homedir()
      item.setSaveDialogOptions({ title: "Save Download", defaultPath: path.join(dir, path.basename(name)) })
    }
    item.on("updated", () => {
      if (!id && item.getSavePath()) start(true)
      if (id) downloads.progress(id, { received: item.getReceivedBytes(), total: item.getTotalBytes() })
    })
    item.once("done", (_e, state) => {
      if (!id && item.getSavePath() && state === "completed") start(true)
      if (!id) return
      liveDownloads.delete(id)
      downloads.finish(id, state, { received: item.getReceivedBytes(), total: item.getTotalBytes(), seen: downloadsSeen() })
    })
  })
}

// The server

// Whether an overbee answers at base, or SearXNG, at its health check
function answering(base, check = "/up") {
  return new Promise((resolve) => {
    let url
    try { url = new URL(check, base) } catch { return resolve(false) }
    const request = (url.protocol === "https:" ? https : http).get(url, { timeout: 400 }, (response) => {
      response.resume()
      resolve(response.statusCode === 200)
    })
    request.on("timeout", () => request.destroy())
    request.on("error", () => resolve(false))
  })
}

const onPath = (name) => (process.env.PATH || "").split(":").some((dir) => {
  try { fs.accessSync(path.join(dir, name), fs.constants.X_OK); return true } catch { return false }
})

// How to run this machine's own overbee: from a checkout when root names
// one, for working on overbee, in its dev shell, or else the server setting,
// the packaged one by default. [command, args, cwd], or null.
function serverCommand() {
  const root = SETTINGS.root
  if (root) {
    if (!fs.existsSync(path.join(root, "bin/native"))) return null
    if (onPath("direnv")) return ["direnv", ["exec", root, "bin/native"], root]
    return ["nix", ["develop", root, "--command", "bin/native"], root]
  }
  const server = SETTINGS.server
  if (server) {
    try {
      fs.accessSync(server, fs.constants.X_OK)
      return [server, [], os.homedir()]
    } catch {
      return null
    }
  }
  return null
}

// SearXNG, for web_search, which the native overbee looks for on its port
// (searxng-port, 8888): the package's overbee-searxng, or the searxng
// setting, started beside the server when nothing answers there,
// and stopped with it. One that was running already is left as it is.
// [command, args, cwd], or null.
function searxngCommand() {
  const searxng = SETTINGS.searxng
  if (!searxng) return null
  try {
    fs.accessSync(searxng, fs.constants.X_OK)
    return [searxng, [], os.homedir()]
  } catch {
    return null
  }
}

// Runs a command with only stdin, stdout and stderr: a child of Chromium's
// would otherwise inherit every descriptor it holds open, its sockets, GPU
// device and data files, and pass them on to the tmux sessions it starts,
// which outlive the app
const BASH = process.env.OVERBEE_DESKTOP_BASH || "bash"
const CLEAN_EXEC = 'for fd in /proc/$$/fd/*; do fd=${fd##*/}; [ "$fd" -gt 2 ] && eval "exec $fd>&-"; done; exec "$@"'
function spawnClean(command, args, options) {
  return spawn(BASH, ["-c", CLEAN_EXEC, command, command, ...args], options)
}

// The server, in a process group of its own, which the app stops when it
// quits (stopStarted). tmux sessions it started outlive it, in their own
// systemd scopes. Its output goes to SERVER_LOG. It's told SearXNG's port,
// where it looks for it, as SearXNG is, however the port was set.
function startNative(found) {
  const env = { PORT: String(NATIVE_PORT), OVERBEE_SEARXNG_PORT: String(SEARXNG_PORT) }
  return startDetached(found, { log: SERVER_LOG, what: "the server", env })
}

// SearXNG, as the server is, with its output in SEARXNG_LOG
function startSearxng(found) {
  return startDetached(found, { log: SEARXNG_LOG, what: "SearXNG", env: { OVERBEE_SEARXNG_PORT: String(SEARXNG_PORT) } })
}

// A command in a process group of its own, with its output in log, which
// the app stops when it quits (stopStarted). what names it in the log.
function startDetached([command, args, cwd], { log: logPath, what, env: extra = {} }) {
  fs.mkdirSync(STATE_DIR, { recursive: true })
  const log = fs.openSync(logPath, "a")
  const env = { ...process.env, ...extra }
  // the wrapper's, for this app alone
  const wrappers = ["CHROME_DESKTOP", "OVERBEE_DESKTOP_BASH", "OVERBEE_PACKAGED_SERVER", "OVERBEE_PACKAGED_SEARXNG",
    "ELECTRON_FORCE_IS_PACKAGED", "ELECTRON_RUN_AS_NODE"]
  for (const name of wrappers) delete env[name]
  const child = spawnClean(command, args, { cwd, env, detached: true, stdio: ["ignore", log, log] })
  fs.closeSync(log)
  child.on("error", () => {})
  // A watchdog with the read end of a pipe only this process holds the
  // other end of, which stops the child's whole group when the app quits
  // or dies, however it dies, as the pipe closes. It gives the child 10
  // seconds, then kills it, and says in the log which it was.
  const watchdogLog = fs.openSync(logPath, "a")
  const watchdog = spawnClean("sh", ["-c", watchdogScript(child.pid, what)],
    { env, detached: true, stdio: ["pipe", watchdogLog, watchdogLog] })
  fs.closeSync(watchdogLog)
  watchdog.on("error", () => {})
  watchdog.unref()
  child.watchdog = watchdog
  child.logPath = logPath
  child.what = what
  return child
}

// The watchdog's script, for a child's process group: once its stdin
// closes, SIGTERM, up to 10 seconds to go, then SIGKILL
function watchdogScript(pid, what) {
  return `read _
kill -TERM -${pid} 2>/dev/null || exit 0
i=0
while kill -0 -${pid} 2>/dev/null; do
  if [ $i -ge 100 ]; then
    kill -KILL -${pid} 2>/dev/null
    echo "overbee-desktop: ${what} didn't stop within 10s of the app quitting, so it was killed"
    exit 0
  fi
  sleep 0.1
  i=$((i + 1))
done
echo "overbee-desktop: ${what} stopped $((i / 10)).$((i % 10))s after the app quit"`
}

function running(child) {
  return child && child.exitCode === null && child.signalCode === null
}

// The native server, or SearXNG, this started goes with it; one it found
// running stays. Resolves once it has exited, or after 10 seconds, when
// it's killed. It waits on the event loop, which is what collects the
// child's exit status: a loop polling `kill -0` here blocked it, so the
// server stayed a zombie, which kill -0 still finds, until it was killed
// after 10 seconds, and GNOME offered to force quit the app meanwhile.
function stopStarted(child) {
  if (!running(child)) return Promise.resolve()
  const started = Date.now()
  const log = (message) => logTo(child.logPath, `${child.what} ${message}`)
  return new Promise((resolve) => {
    const killer = setTimeout(() => {
      try { process.kill(-child.pid, "SIGKILL") } catch { /* gone */ }
      log("didn't stop within 10s of the app quitting, so it was killed")
      resolve()
    }, 10_000)
    child.once("exit", () => {
      clearTimeout(killer)
      log(`stopped ${((Date.now() - started) / 1000).toFixed(1)}s after the app quit`)
      resolve()
    })
    try {
      process.kill(-child.pid, "SIGTERM")
    } catch {
      clearTimeout(killer)
      resolve()
    }
  })
}

function logTo(logPath, message) {
  try { fs.appendFileSync(logPath, `overbee-desktop: ${message}\n`) } catch { /* no log, then */ }
}

// A window that waits for the server, then gives way to the real one
function waitingWindow(text) {
  const waiting = new BrowserWindow({ title: "Overbee", width: 1400, height: 900, backgroundColor: "#e5e7eb", autoHideMenuBar: true })
  const label = (t) => `<p id=label>${t.replace(/[&<>]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" })[c])}</p>`
  const html = `<!doctype html><meta charset=utf-8><title>Overbee</title>
    <style>
      html, body { height: 100%; margin: 0; font: 15px system-ui, sans-serif; color: #333c4d; }
      body { display: grid; place-content: center; justify-items: center; gap: 12px; }
      .spinner { width: 32px; height: 32px; border-radius: 50%; border: 3px solid #cbd0d8; border-top-color: #333c4d; animation: spin 1s linear infinite; }
      .stopped .spinner { animation: none; border-top-color: #cbd0d8; }
      p { max-width: 60ch; text-align: center; margin: 0; }
      @keyframes spin { to { transform: rotate(360deg) } }
    </style>
    <body><div class=spinner></div>${label(text)}</body>`
  waiting.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(html)}`)
  waiting.fail = (t) => waiting.webContents.executeJavaScript(
    `document.body.classList.add("stopped"); document.getElementById("label").textContent = ${JSON.stringify(t)}`).catch(() => {})
  return waiting
}

// Puts the package's desktop entry and icon in ~/.local/share, where GNOME
// finds them. On Wayland the shell ignores a window's own icon: it shows the
// icon of the desktop entry named for the window's app id (APP_ID), and run
// with nix run, the package's entry is in no XDG data dir, so the window got
// a generic one. Copies, rewritten only when they differ, so a later build's
// Exec and icon replace an earlier one's. Nothing when run from a checkout.
//
// Only for nix run, though: when the package is installed (a NixOS system
// package, say), its entry is already in an XDG data dir, and a copy here
// only masks it. Once a garbage collection takes the copy's Exec, GLib drops
// the copy and the entry it masks, so the app is in neither GNOME's grid nor
// its search; and GLib's search index leaves out what was masked when it was
// built, so search misses the app until the next login even after the copy
// goes. So then an earlier run's copies are removed instead.
//
// Either way, when the icon comes or goes, the icon theme's directory is
// touched: GNOME Shell indexes a theme's icons once, and only looks again
// when the theme directory's mtime changes, which adding or removing a file
// a few levels down doesn't do. Otherwise it goes on looking for a removed
// icon where it was, and draws nothing at any size it hadn't already drawn,
// such as Alt+Tab's.
function installDesktopEntry() {
  const share = path.resolve(__dirname, "..")
  const userShare = xdg("XDG_DATA_HOME", ".local/share")
  const entry = path.join("applications", `${APP_ID}.desktop`)
  const icon = path.join("icons/hicolor/scalable/apps", `${APP_ID}.svg`)
  const files = [entry, icon]
  const dataDirs = (process.env.XDG_DATA_DIRS || "/usr/local/share:/usr/share").split(":")
  const installed = dataDirs.some(dir => dir && path.resolve(dir) !== userShare && fs.existsSync(path.join(dir, entry)))
  if (installed) {
    for (const file of files) {
      const target = path.join(userShare, file)
      try {
        if (!fs.existsSync(target)) continue
        fs.rmSync(target, { force: true })
        if (file === icon) touchIconTheme(userShare)
      } catch (error) {
        process.stderr.write(`overbee-desktop: couldn't remove ${target}: ${error.message}\n`)
      }
    }
    return
  }
  for (const file of files) {
    const source = path.join(share, file)
    const target = path.join(userShare, file)
    try {
      if (!fs.statSync(source, { throwIfNoEntry: false })?.isFile()) continue
      const content = fs.readFileSync(source)
      if (fs.statSync(target, { throwIfNoEntry: false })?.isFile() && content.equals(fs.readFileSync(target))) continue
      fs.mkdirSync(path.dirname(target), { recursive: true })
      const temporary = path.join(path.dirname(target), `.${path.basename(target)}.tmp`)
      // the store's copy is read-only
      fs.writeFileSync(temporary, content, { mode: 0o644 })
      fs.chmodSync(temporary, 0o644)
      fs.renameSync(temporary, target)
      if (file === icon) touchIconTheme(userShare)
    } catch (error) {
      process.stderr.write(`overbee-desktop: couldn't install ${target}: ${error.message}\n`)
    }
  }
}

// Bumps the mtime of the user's hicolor theme, so GNOME Shell (and GTK) look
// at its icons again
function touchIconTheme(userShare) {
  const theme = path.join(userShare, "icons", "hicolor")
  try {
    const now = new Date()
    fs.utimesSync(theme, now, now)
  } catch (error) {
    process.stderr.write(`overbee-desktop: couldn't touch ${theme}: ${error.message}\n`)
  }
}

// The app: one instance. Launching it again presents the window of the one
// that's running, which owns the server, if it started one.

function main() {
  const url = SETTINGS.url
  const base = (url || `http://localhost:${NATIVE_PORT}`).replace(/\/+$/, "")
  const native = !url

  app.setName("Overbee")
  app.setPath("userData", path.join(DATA, "chromium"))
  app.setPath("sessionData", path.join(DATA, "chromium"))
  app.commandLine.appendSwitch("disk-cache-dir", path.join(CACHE, "chromium"))
  if (process.platform === "linux") app.setDesktopName(`${APP_ID}.desktop`)
  // Chrome's user agent, not Electron's, which some sign-ins turn away, and
  // OverbeeDesktop, which overbee looks for
  app.userAgentFallback = app.userAgentFallback.replace(/ (Electron|Overbee|overbee-desktop)\/\S+/g, "") + " OverbeeDesktop/1"

  if (!app.requestSingleInstanceLock()) {
    app.quit()
    return
  }
  installDesktopEntry()

  let server = null
  let searxng = null
  let failure = null

  // the window last used, or the one waiting for the server
  app.on("second-instance", () => {
    if (lastFocused) {
      lastFocused.focus()
      return
    }
    const shown = BrowserWindow.getAllWindows()[0]
    if (shown) {
      if (shown.isMinimized()) shown.restore()
      shown.show()
      shown.focus()
    }
  })

  // Only overbee's own pages talk to the shell, not a sign-in's on another
  // site, each to the window it's in
  const origin = new URL(base).origin
  ipcMain.on("overbee", (event, raw) => {
    if (typeof raw !== "string" || event.senderFrame?.origin !== origin) return
    windowFor(event.sender)?.onMessage(event.sender, raw)
  })
  // a click, or a form posted, in a page: what the navigation that follows came from
  ipcMain.on("overbee-gesture", (event, kind, url) => {
    const view = windowFor(event.sender)?.viewFor(event.sender)
    if (!view) return
    if (kind === "click") view.clickedAt = Date.now()
    else if (kind === "post" && typeof url === "string") view.posted = { url, at: Date.now() }
  })
  // what has a page's focus: a terminal keeps Ctrl+Q (quit) its own, the
  // editor Ctrl+W (close tab)
  ipcMain.on("overbee-focus", (event, focused) => {
    if (event.senderFrame !== event.sender.mainFrame) return
    const view = windowFor(event.sender)?.viewFor(event.sender)
    if (view) view.focused = ["terminal", "editor"].includes(focused) ? focused : null
  })

  // SIGTERM or Ctrl+C quits as the X does, stopping the server this started
  for (const signal of ["SIGTERM", "SIGINT"]) process.on(signal, () => app.quit())
  app.on("window-all-closed", () => app.quit())
  // every window stays in STATE as it closes, to open again next time
  app.on("before-quit", () => { quitting = true })
  // The windows are gone by now; the app waits for the server, then quits
  // again, which goes through. A quit while it waits waits for the same stop.
  let stopping = null
  let serverStopped = false
  app.on("will-quit", (event) => {
    if (serverStopped || (!running(server) && !running(searxng))) return
    event.preventDefault()
    stopping ||= Promise.all([stopStarted(server), stopStarted(searxng)]).then(() => {
      serverStopped = true
      app.quit()
    })
  })

  app.whenReady().then(async () => {
    // No menu: its accelerators (Ctrl+W, Ctrl+R...) would be the window's
    // before the bindings are
    Menu.setApplicationMenu(null)
    const iconPath = path.join(__dirname, "..", "icons", "hicolor", "256x256", "apps", `${APP_ID}.png`)
    const icon = fs.existsSync(iconPath) ? nativeImage.createFromPath(iconPath) : undefined

    const trusted = (url) => typeof url === "string" && (url === origin || url.startsWith(`${origin}/`))
    // clipboard reads and the like, for overbee's own pages
    for (const ses of [session.defaultSession, session.fromPartition("overbee-strip")]) {
      ses.setPermissionRequestHandler((_contents, _permission, callback, details) => callback(trusted(details.requestingUrl)))
      ses.setPermissionCheckHandler((_contents, _permission, requestingOrigin) => trusted(requestingOrigin))
    }
    downloads = new Downloads({ file: DOWNLOADS, onChange: downloadsChanged })
    trackDownloads(session.defaultSession)

    // Only the primary instance gets here, so only it starts a server, and
    // SearXNG beside it, when one's packaged and none answers on its port
    if (native) {
      answering(`http://127.0.0.1:${SEARXNG_PORT}`, "/healthz").then((found) => {
        const command = !found && !quitting && searxngCommand()
        if (command) searxng = startSearxng(command)
      })
    }
    if (native && !(await answering(base))) {
      const found = serverCommand()
      if (found) server = startNative(found)
      else failure = `No overbee answers here, and there's none to start. Set root to a checkout, or url, in ${settings.configPath()}.`
    }

    // the windows open last time, or one of the home tab
    const openWindows = () => {
      for (const state of readState(base)) new Window(base, icon, { state })
    }

    if (!server && !failure) {
      openWindows()
      return
    }
    const waiting = waitingWindow(failure || "Starting overbee on this machine…")
    if (failure) return
    const started = Date.now()
    const check = async () => {
      if (await answering(base)) {
        openWindows()
        waiting.destroy()
        return
      }
      if (!running(server) || Date.now() - started > 180_000) {
        waiting.fail(`overbee didn't start. See ${SERVER_LOG}`)
        return
      }
      setTimeout(check, 250)
    }
    check()
  })
}

main()

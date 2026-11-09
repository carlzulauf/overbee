// The WebSocket to the PTY: binary frames for terminal bytes, JSON text frames
// for control. Reconnects by itself, as tmux redraws on every attach.
const MAX_BACKOFF = 5000
const HEARTBEAT = 20000
const HEARTBEAT_LIMIT = 4000

export class Connection {
  constructor({ url, size, onOutput, onControl, onState, onUnauthorized }) {
    Object.assign(this, { url, size, onOutput, onControl, onState, onUnauthorized })
    this.backoff = 250
    this.finished = false
    this.heartbeatId = 0
  }

  // A launch param, for instance, should only apply to the first connection
  open(firstParams = {}) {
    this.firstParams = firstParams
    this.connect()
    this.heartbeat = setInterval(() => this.checkAlive(), HEARTBEAT)
    this.wake = () => this.resume()
    document.addEventListener("visibilitychange", this.wake)
    window.addEventListener("online", this.wake)
    // A page kept in the back/forward cache would hold its tmux client open
    this.leave = () => this.dropSocket()
    window.addEventListener("pagehide", this.leave)
    window.addEventListener("pageshow", this.wake)
  }

  close() {
    this.finished = true
    clearInterval(this.heartbeat)
    clearTimeout(this.retry)
    document.removeEventListener("visibilitychange", this.wake)
    window.removeEventListener("online", this.wake)
    window.removeEventListener("pagehide", this.leave)
    window.removeEventListener("pageshow", this.wake)
    this.socket?.close()
  }

  dropSocket() {
    if (!this.socket) return
    this.socket.onclose = null
    this.socket.close()
    this.socket = null
  }

  // The session ended on the server, so don't come back on our own
  finish() {
    this.finished = true
    clearInterval(this.heartbeat)
    clearTimeout(this.retry)
  }

  get isOpen() {
    return this.socket?.readyState === WebSocket.OPEN
  }

  connect() {
    if (this.finished) return
    clearTimeout(this.retry)
    this.opened = false
    this.onState(this.everOpened ? "reconnecting" : "connecting")

    const { cols, rows } = this.size()
    const params = new URLSearchParams({ cols, rows, ...(this.firstParams || {}) })
    const scheme = location.protocol === "https:" ? "wss:" : "ws:"
    const socket = new WebSocket(`${scheme}//${location.host}${this.url}?${params}`)
    socket.binaryType = "arraybuffer"
    this.socket = socket

    socket.onopen = () => {
      if (socket !== this.socket) return
      this.opened = this.everOpened = true
      this.firstParams = {}
      this.backoff = 250
      this.onState("connected")
      this.sendControl({ type: "resize", ...this.size() })
    }
    socket.onmessage = ({ data }) => {
      if (socket !== this.socket) return
      if (typeof data === "string") this.receiveControl(JSON.parse(data))
      else this.onOutput(new Uint8Array(data))
    }
    socket.onclose = () => {
      if (socket !== this.socket) return
      this.scheduleReconnect()
    }
  }

  receiveControl(message) {
    if (message.type === "pong") clearTimeout(this.pongTimeout)
    else this.onControl(message)
  }

  async scheduleReconnect() {
    if (this.finished) return
    this.onState("reconnecting")
    if (!this.opened && await this.signedOut()) return this.onUnauthorized()
    this.retry = setTimeout(() => this.connect(), this.backoff)
    this.backoff = Math.min(this.backoff * 2, MAX_BACKOFF)
  }

  async signedOut() {
    try {
      return (await fetch("/auth/status")).status === 401
    } catch {
      return false
    }
  }

  // Coming back from the background, or onto a network, skips the wait. A
  // socket can look open long after its connection died, so that gets checked.
  resume() {
    if (document.hidden || this.finished) return
    if (this.isOpen) this.checkAlive()
    else {
      this.backoff = 250
      this.connect()
    }
  }

  checkAlive() {
    if (!this.isOpen) return
    clearTimeout(this.pongTimeout)
    this.sendControl({ type: "ping", id: ++this.heartbeatId })
    const socket = this.socket
    this.pongTimeout = setTimeout(() => {
      if (socket !== this.socket) return
      this.dropSocket()
      this.scheduleReconnect()
    }, HEARTBEAT_LIMIT)
  }

  sendInput(bytes) {
    if (this.isOpen) this.socket.send(bytes)
  }

  sendControl(message) {
    if (this.isOpen) this.socket.send(JSON.stringify(message))
  }
}

// OSC 52, how programs in the terminal set the clipboard: ESC ] 52 ; c ; <base64> BEL
// (or ST, ESC \). tmux sends one to each client whenever something is copied,
// claude's selections included, as its clients' terminal-features have
// "clipboard". None of the emulators act on it, so this watches the bytes
// going to them and sets this machine's clipboard, wherever tmux is running.
const START = [0x1b, 0x5d, 0x35, 0x32, 0x3b] // ESC ] 5 2 ;
const BEL = 0x07
const ESC = 0x1b
const BACKSLASH = 0x5c
// A sequence that never ends shouldn't keep growing
const MAX_LENGTH = 8 * 1024 * 1024

export class Osc52Watcher {
  constructor(onCopy) {
    this.onCopy = onCopy
    this.pending = null
  }

  // Each chunk of output, which a sequence may be split across
  scan(bytes) {
    let from = 0
    if (this.pending) {
      bytes = concat(this.pending, bytes)
      this.pending = null
    }
    while (from < bytes.length) {
      const start = indexOfStart(bytes, from)
      if (start === -1) return this.keepPartialStart(bytes)
      const end = indexOfEnd(bytes, start + START.length)
      if (end === -1) {
        if (bytes.length - start <= MAX_LENGTH) this.pending = bytes.slice(start)
        return
      }
      this.decode(bytes.subarray(start + START.length, end.at))
      from = end.after
    }
  }

  // ESC ] 5 at a chunk's end may be the start of a sequence
  keepPartialStart(bytes) {
    for (let length = Math.min(START.length - 1, bytes.length); length > 0; length--) {
      const tail = bytes.subarray(bytes.length - length)
      if (tail.every((byte, i) => byte === START[i])) {
        this.pending = bytes.slice(bytes.length - length)
        return
      }
    }
  }

  // "c;<base64>", or "?" when a program asks to read the clipboard, which
  // isn't answered
  decode(body) {
    const text = new TextDecoder().decode(body)
    const separator = text.indexOf(";")
    if (separator === -1) return
    const data = text.slice(separator + 1)
    if (data === "?" || data === "") return
    try {
      const binary = atob(data)
      this.onCopy(new TextDecoder().decode(Uint8Array.from(binary, char => char.charCodeAt(0))))
    } catch {
      // not base64: nothing to copy
    }
  }
}

// The browser's clipboard, which needs a secure context (or overbee desktop)
// and a focused page
export async function writeClipboard(text) {
  try {
    await navigator.clipboard.writeText(text)
  } catch (error) {
    console.warn("couldn't set the clipboard", error)
  }
}

function indexOfStart(bytes, from) {
  for (let i = bytes.indexOf(ESC, from); i !== -1 && i <= bytes.length - START.length; i = bytes.indexOf(ESC, i + 1)) {
    if (START.every((byte, j) => bytes[i + j] === byte)) return i
  }
  return -1
}

function indexOfEnd(bytes, from) {
  for (let i = from; i < bytes.length; i++) {
    if (bytes[i] === BEL) return { at: i, after: i + 1 }
    if (bytes[i] === ESC) {
      if (i + 1 === bytes.length) return -1
      if (bytes[i + 1] === BACKSLASH) return { at: i, after: i + 2 }
    }
  }
  return -1
}

function concat(a, b) {
  const joined = new Uint8Array(a.length + b.length)
  joined.set(a)
  joined.set(b, a.length)
  return joined
}

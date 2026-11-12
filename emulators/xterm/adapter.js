import { Terminal } from "@xterm/xterm"
import { FitAddon } from "@xterm/addon-fit"
import { WebglAddon } from "@xterm/addon-webgl"
import { Unicode11Addon } from "@xterm/addon-unicode11"
import { WebLinksAddon } from "@xterm/addon-web-links"

export async function mount(element, { fontSize, fontFamily, theme }) {
  const term = new Terminal({
    fontSize, fontFamily, theme, cursorBlink: true, allowProposedApi: true,
    // tmux owns the scrollback
    scrollback: 0,
  })
  const fitAddon = new FitAddon()
  term.loadAddon(fitAddon)
  term.loadAddon(new WebLinksAddon())
  term.open(element)

  term.loadAddon(new Unicode11Addon())
  term.unicode.activeVersion = "11"

  try {
    const webgl = new WebglAddon()
    // the DOM renderer takes over when a phone reclaims the GPU context
    webgl.onContextLoss(() => webgl.dispose())
    term.loadAddon(webgl)
  } catch (error) {
    console.warn("xterm: WebGL unavailable", error)
  }

  return {
    write(bytes) { term.write(bytes) },
    onInput(callback) {
      term.onData(callback)
      term.onBinary(data => callback(Uint8Array.from(data, char => char.charCodeAt(0))))
    },
    onResize(callback) { term.onResize(callback) },
    fit() {
      fitAddon.fit()
      return { cols: term.cols, rows: term.rows }
    },
    focus() { term.focus() },
    setFontSize(px) { term.options.fontSize = px },
    setTheme(theme) { term.options.theme = theme },
  }
}

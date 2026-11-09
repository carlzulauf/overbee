import { init, Terminal, FitAddon } from "ghostty-web"

export async function mount(element, { fontSize, fontFamily, theme }) {
  await init()
  const term = new Terminal({ fontSize, fontFamily, theme, cursorBlink: true, scrollback: 0 })
  const fitAddon = new FitAddon()
  term.loadAddon(fitAddon)
  term.open(element)

  return {
    write(bytes) { term.write(bytes) },
    onInput(callback) { term.onData(callback) },
    onResize(callback) { term.onResize(callback) },
    fit() {
      fitAddon.fit()
      return { cols: term.cols, rows: term.rows }
    },
    focus() { term.focus() },
    setFontSize(px) {
      term.options.fontSize = px
      fitAddon.fit()
    },
  }
}

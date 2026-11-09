import { WTerm } from "wterm"

export async function mount(element, { fontSize }) {
  element.style.setProperty("--terminal-font-size", `${fontSize}px`)

  let inputCallback = () => {}
  let resizeCallback = () => {}
  const term = new WTerm(element, {
    autoResize: false,
    // tmux owns the scrollback
    scrollbackLines: 0,
    onData: data => inputCallback(data),
    onBinary: data => inputCallback(data),
    onResize: (cols, rows) => resizeCallback({ cols, rows }),
  })
  await term.init()

  const fit = () => {
    term.fit()
    return { cols: term.cols, rows: term.rows }
  }

  return {
    write(bytes) { term.write(bytes) },
    onInput(callback) { inputCallback = callback },
    onResize(callback) { resizeCallback = callback },
    fit,
    focus() { term.focus() },
    setFontSize(px) {
      element.style.setProperty("--terminal-font-size", `${px}px`)
      fit()
    },
  }
}

import { WTerm } from "wterm"

const ANSI_NAMES = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white",
  "brightBlack", "brightRed", "brightGreen", "brightYellow", "brightBlue", "brightMagenta", "brightCyan", "brightWhite"]

// Its colors are CSS variables, and any the theme leaves out fall back to its own
function applyTheme(element, theme) {
  const variables = { "--term-bg": theme.background, "--term-fg": theme.foreground, "--term-cursor": theme.cursor }
  ANSI_NAMES.forEach((name, index) => variables[`--term-color-${index}`] = theme[name])
  for (const [name, value] of Object.entries(variables)) {
    if (value) element.style.setProperty(name, value)
    else element.style.removeProperty(name)
  }
}

export async function mount(element, { fontSize, theme }) {
  element.style.setProperty("--terminal-font-size", `${fontSize}px`)
  applyTheme(element, theme)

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
    setTheme(theme) { applyTheme(element, theme) },
  }
}

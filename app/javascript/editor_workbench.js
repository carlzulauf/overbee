// Runs in the editor's own page, VS Code's workbench, which overbee's proxy
// adds it to ahead of VS Code's scripts. It's how the editor gets back to
// overbee: buttons beside VS Code's icon in the title bar, among them the
// pill of tools overbee's pages have (Project, rbbot, Terminal and Editor, see
// ToolSwitcherComponent), and one for full screen, as VS Code goes with a
// double click on its title bar, and the commands
// of overbee's extension (Overbee: Back to Projects, Open the Project's
// rbbot, Open the Project's Terminal, and Exit), which can only open URLs,
// and send them to overbee.invalid. Exit goes back too, stopping the host's
// editor server.
//
// Overbee's page around the editor knows where the project's page and
// terminal are, so this asks it to go there. Opened on its own, it can only
// go back.
(() => {
  const LINKS = "https://overbee.invalid/"

  const go = (where) => {
    if (window.parent !== window) window.parent.postMessage({ overbee: where }, location.origin)
    else location.assign("/")
  }

  const open = window.open
  window.open = function (url, ...rest) {
    // Safari's way opens a window first, and gives it the URL after
    if (url === undefined) {
      return {
        opener: null,
        location: {
          set href(url) {
            String(url).startsWith(LINKS) ? go(String(url).slice(LINKS.length)) : open.call(window, url, "_blank", "noopener")
          },
        },
      }
    }
    if (String(url).startsWith(LINKS)) {
      go(String(url).slice(LINKS.length))
      return null
    }
    return open.call(this, url, ...rest)
  }

  // Overbee's page, around the editor, is what goes full screen. It's full
  // screen with VS Code's own too (F11), which makes the editor's frame so.
  const page = window.top.document
  const fullScreen = () => {
    if (page.fullscreenElement) page.exitFullscreen()
    else page.documentElement.requestFullscreen().catch(() => {})
  }

  // rbbot's logo in one color (app/assets/images/rbbot-icon.svg), as there's
  // no codicon for it
  const RBBOT = `<svg aria-hidden="true" width="16" height="16" viewBox="0 0 16 16" fill="currentColor"><path d="M6.5 1.5a1.5 1.5 0 1 1 3 0a1.5 1.5 0 1 1 -3 0ZM7 2h2v6H7ZM2.5 3H4.5a1.5 1.5 0 0 1 1.5 1.5V6.5a1.5 1.5 0 0 1 -1.5 1.5H2.5a1.5 1.5 0 0 1 -1.5 -1.5V4.5a1.5 1.5 0 0 1 1.5 -1.5ZM11.5 3H13.5a1.5 1.5 0 0 1 1.5 1.5V6.5a1.5 1.5 0 0 1 -1.5 1.5H11.5a1.5 1.5 0 0 1 -1.5 -1.5V4.5a1.5 1.5 0 0 1 1.5 -1.5ZM2.5 7H13.5a2.5 2.5 0 0 1 2.5 2.5V12.5a2.5 2.5 0 0 1 -2.5 2.5H2.5a2.5 2.5 0 0 1 -2.5 -2.5V9.5a2.5 2.5 0 0 1 2.5 -2.5ZM2 5.5a1.5 1.5 0 1 0 3 0a1.5 1.5 0 1 0 -3 0ZM11 5.5a1.5 1.5 0 1 0 3 0a1.5 1.5 0 1 0 -3 0ZM4.5 10a0.5 0.5 0 0 0 -0.5 0.5V11.5a0.5 0.5 0 0 0 0.5 0.5H11.5a0.5 0.5 0 0 0 0.5 -0.5V10.5a0.5 0.5 0 0 0 -0.5 -0.5Z"/></svg>`

  // The project's logo in one color (app/assets/images/project-icon.svg)
  const HOME = `<svg aria-hidden="true" width="16" height="16" viewBox="0 0 16 16" fill="currentColor"><path fill-rule="evenodd" d="M8 .5 14.5 4.25v7.5L8 15.5 1.5 11.75v-7.5ZM4.5 5.75a.5.5 0 0 1 .5-.5H7l.75.75H11a.5.5 0 0 1 .5.5V10.5a.5.5 0 0 1-.5.5H5a.5.5 0 0 1-.5-.5Z"/></svg>`

  // A codicon's name, or an icon's markup
  const button = (icon, title, action) => {
    const link = document.createElement("a")
    if (icon.startsWith("<")) {
      link.className = "overbee-link"
      link.innerHTML = icon
    } else {
      link.className = `overbee-link codicon codicon-${icon}`
    }
    link.href = "#"
    link.role = "button"
    link.title = title
    link.ariaLabel = title
    link.addEventListener("click", (event) => {
      event.preventDefault()
      action()
    })
    return link
  }

  // overbee's tools, as on its pages: rbbot, Terminal and Editor, the editor
  // active
  const tools = () => {
    const pill = document.createElement("span")
    pill.className = "overbee-tools"
    pill.role = "navigation"
    pill.ariaLabel = "Tools"
    const editor = button("code", "Editor", () => {})
    editor.setAttribute("aria-current", "page")
    pill.append(
      button(HOME, "Project", () => go("home")),
      button(RBBOT, "rbbot", () => go("project")),
      button("terminal", "Terminal", () => go("terminal")),
      editor,
    )
    return pill
  }

  const fullScreenButton = button("screen-full", "Full screen", fullScreen)
  page.addEventListener("fullscreenchange", () => {
    const full = !!page.fullscreenElement
    fullScreenButton.classList.toggle("codicon-screen-full", !full)
    fullScreenButton.classList.toggle("codicon-screen-normal", full)
    fullScreenButton.title = fullScreenButton.ariaLabel = full ? "Leave full screen" : "Full screen"
  })

  // A double click on the title bar's empty parts too, as a desktop's
  // maximizes. Taken on the way down, before VS Code's title bar stops it.
  window.addEventListener("dblclick", (event) => {
    const target = event.target
    if (!(target instanceof Element) || !target.closest(".part.titlebar")) return
    if (target.closest("a, button, input, .action-item, .command-center, .menubar, .window-controls-container")) return
    fullScreen()
  }, true)

  // Over the title bar's drag region, as VS Code's own items are, or it takes
  // the pointer from them
  const style = document.createElement("style")
  style.textContent = `
    .monaco-workbench .part.titlebar .titlebar-left .overbee-link {
      display: flex; align-items: center; justify-content: center; flex: none;
      position: relative; z-index: 2500;
      width: 30px; height: 100%; color: inherit; opacity: 0.8; font-size: 16px;
      text-decoration: none; -webkit-app-region: no-drag; app-region: no-drag;
    }
    .monaco-workbench .part.titlebar .titlebar-left .overbee-link:hover {
      opacity: 1; background-color: var(--vscode-toolbar-hoverBackground);
    }
    .monaco-workbench .part.titlebar .titlebar-left .overbee-tools {
      display: flex; flex: none; align-self: center; height: 22px; margin: 0 4px;
      position: relative; z-index: 2500; overflow: hidden; border-radius: 9999px;
      border: 1px solid var(--vscode-widget-border, var(--vscode-contrastBorder, rgba(128, 128, 128, 0.35)));
      -webkit-app-region: no-drag; app-region: no-drag;
    }
    .monaco-workbench .part.titlebar .titlebar-left .overbee-tools .overbee-link {
      width: 28px; height: 100%; font-size: 14px;
    }
    .monaco-workbench .part.titlebar .titlebar-left .overbee-tools .overbee-link + .overbee-link {
      border-left: 1px solid var(--vscode-widget-border, var(--vscode-contrastBorder, rgba(128, 128, 128, 0.35)));
    }
    .monaco-workbench .part.titlebar .titlebar-left .overbee-tools .overbee-link svg { width: 14px; height: 14px; }
    .monaco-workbench .part.titlebar .titlebar-left .overbee-tools .overbee-link[aria-current] {
      opacity: 1; cursor: default;
      background-color: var(--vscode-button-background); color: var(--vscode-button-foreground);
    }
  `

  // The title bar comes and goes with VS Code's layout, so they're put back
  // whenever it's redrawn without them
  const place = () => {
    const icon = document.querySelector(".part.titlebar .titlebar-left .window-appicon")
    if (!icon || icon.parentElement.querySelector(".overbee-link")) return
    icon.after(
      button("arrow-left", "Back to projects", () => go("projects")),
      tools(),
      button("sign-out", "Exit, stopping the editor on this machine", () => go("exit")),
      fullScreenButton,
    )
  }

  document.addEventListener("DOMContentLoaded", () => {
    document.head.append(style)
    new MutationObserver(place).observe(document.body, { childList: true, subtree: true })
  })
})()

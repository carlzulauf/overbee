// Runs in the editor's own page, VS Code's workbench, which overbee's proxy
// adds it to ahead of VS Code's scripts. It's how the editor gets back to
// overbee: buttons beside VS Code's icon in the title bar (and one for full
// screen, as VS Code goes with a double click on its title bar), and the commands
// of overbee's extension (Overbee: Back to Sessions, Open the Session's
// Terminal, and Exit), which can only open URLs, and send them to
// overbee.invalid. Exit goes back too, stopping the host's editor server.
//
// Overbee's page around the editor knows where the session's terminal is,
// so this asks it to go there. Opened on its own, it can only go back.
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

  const button = (icon, title, action) => {
    const link = document.createElement("a")
    link.className = `overbee-link codicon codicon-${icon}`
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
  `

  // The title bar comes and goes with VS Code's layout, so they're put back
  // whenever it's redrawn without them
  const place = () => {
    const icon = document.querySelector(".part.titlebar .titlebar-left .window-appicon")
    if (!icon || icon.parentElement.querySelector(".overbee-link")) return
    icon.after(
      button("arrow-left", "Back to sessions", () => go("sessions")),
      button("terminal", "The session's terminal", () => go("terminal")),
      button("sign-out", "Exit, stopping the editor on this machine", () => go("exit")),
      fullScreenButton,
    )
  }

  document.addEventListener("DOMContentLoaded", () => {
    document.head.append(style)
    new MutationObserver(place).observe(document.body, { childList: true, subtree: true })
  })
})()

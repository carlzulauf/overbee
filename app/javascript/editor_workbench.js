// Runs in the editor's own page, VS Code's workbench, which overbee's proxy
// adds it to ahead of VS Code's scripts. It's how the editor gets back to
// overbee: buttons beside VS Code's icon in the title bar, and the commands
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

  const button = (where, icon, title) => {
    const link = document.createElement("a")
    link.className = `overbee-link codicon codicon-${icon}`
    link.href = "#"
    link.role = "button"
    link.title = title
    link.ariaLabel = title
    // On the press, as a first click into the editor redraws the title bar
    // before it's let go, which is then where the click lands
    link.addEventListener("mousedown", (event) => {
      if (event.button !== 0) return
      event.preventDefault()
      go(where)
    })
    // and the keyboard's, which has no press
    link.addEventListener("click", (event) => {
      event.preventDefault()
      if (event.detail === 0) go(where)
    })
    return link
  }

  const style = document.createElement("style")
  style.textContent = `
    .monaco-workbench .part.titlebar .titlebar-left .overbee-link {
      display: flex; align-items: center; justify-content: center; flex: none;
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
      button("sessions", "arrow-left", "Back to sessions"),
      button("terminal", "terminal", "The session's terminal"),
      button("exit", "sign-out", "Exit, stopping the editor on this machine"),
    )
  }

  document.addEventListener("DOMContentLoaded", () => {
    document.head.append(style)
    new MutationObserver(place).observe(document.body, { childList: true, subtree: true })
  })
})()

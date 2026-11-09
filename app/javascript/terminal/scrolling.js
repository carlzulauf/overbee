// tmux owns the scrollback, and its `mouse` option is off, so swipes and the
// wheel can't scroll by themselves. They become line counts for the server.
const SWIPE_THRESHOLD = 8
const FLUSH_MS = 40

export function attachScrolling(element, { lineHeight, onScroll, onTap }) {
  let pending = 0
  let timer = null
  const add = lines => {
    pending += lines
    timer ??= setTimeout(() => {
      if (pending) onScroll(pending)
      pending = 0
      timer = null
    }, FLUSH_MS)
  }

  let lastY = null
  let startY = null
  let swiping = false
  let remainder = 0

  element.addEventListener("touchstart", event => {
    if (event.touches.length !== 1) return
    startY = lastY = event.touches[0].clientY
    swiping = false
    remainder = 0
  }, { capture: true, passive: true })

  element.addEventListener("touchmove", event => {
    if (lastY === null || event.touches.length !== 1) return
    const y = event.touches[0].clientY
    if (!swiping && Math.abs(y - startY) < SWIPE_THRESHOLD) return
    // leave a long-press text selection alone
    if (!swiping && !document.getSelection()?.isCollapsed) return
    swiping = true
    event.preventDefault()
    event.stopPropagation()
    remainder += y - lastY
    lastY = y
    const lines = Math.trunc(remainder / lineHeight())
    if (lines) {
      remainder -= lines * lineHeight()
      add(lines)
    }
  }, { capture: true, passive: false })

  element.addEventListener("touchend", event => {
    if (!swiping && startY !== null && document.getSelection()?.isCollapsed !== false) onTap()
    if (swiping) event.preventDefault()
    lastY = startY = null
  }, { capture: true, passive: false })

  let wheelRemainder = 0
  element.addEventListener("wheel", event => {
    event.preventDefault()
    event.stopPropagation()
    const pixels = event.deltaMode === WheelEvent.DOM_DELTA_LINE ? event.deltaY * lineHeight() : event.deltaY
    wheelRemainder -= pixels
    const lines = Math.trunc(wheelRemainder / lineHeight())
    if (lines) {
      wheelRemainder -= lines * lineHeight()
      add(lines)
    }
  }, { capture: true, passive: false })
}

// The composer's Markdown, shown as it'll look while it's typed: code in
// backticks as code, and fenced code blocks as blocks. The text is the
// message itself, every character of it kept, backticks too, so the HTML
// here only styles it: what's typed, the caret and undo all work on the
// text (ComposerController).

// The code in a message's text, in order, as [{ kind, start, end, ... }]:
// "block" for a fenced block, from its opening fence's line to its closing
// fence's, with the line break after it, or to the end of the text when it's
// not closed yet, as Markdown has it, closed saying which; "code" for code in backticks on one
// line, as `this` or ``with a ` in it``, its run of backticks "ticks" long.
export function codeIn(text) {
  const found = []
  let at = 0
  while (at < text.length) {
    const block = atLineStart(text, at) && fenceAt(text, at)
    if (block) {
      found.push(block)
      at = block.end
      continue
    }
    const code = text[at] === "`" && inlineAt(text, at)
    if (code) {
      found.push(code)
      at = code.end
    } else {
      at = text[at] === "`" ? runEnd(text, at) : at + 1
    }
  }
  return found
}

function atLineStart(text, at) {
  return at === 0 || text[at - 1] === "\n"
}

function runEnd(text, at) {
  while (text[at] === "`") at++
  return at
}

function lineEnd(text, at) {
  const end = text.indexOf("\n", at)
  return end === -1 ? text.length : end
}

const OPENING_FENCE = /^ {0,3}(`{3,})[^`]*$/

function fenceAt(text, start) {
  const open = text.slice(start, lineEnd(text, start)).match(OPENING_FENCE)
  if (!open) return null
  const closing = new RegExp(`^ {0,3}\`{${open[1].length},}[ \\t]*$`)
  const openEnd = Math.min(lineEnd(text, start) + 1, text.length)
  for (let line = openEnd; line < text.length; line = lineEnd(text, line) + 1) {
    const end = lineEnd(text, line)
    if (closing.test(text.slice(line, end))) {
      return { kind: "block", start, end: Math.min(end + 1, text.length), openEnd, closeStart: line, closeEnd: end, closed: true }
    }
  }
  return { kind: "block", start, end: text.length, openEnd, closeStart: text.length, closeEnd: text.length, closed: false }
}

function inlineAt(text, start) {
  const ticks = runEnd(text, start) - start
  const end = lineEnd(text, start)
  for (let at = start + ticks; at < end; at++) {
    if (text[at] !== "`") continue
    const run = runEnd(text, at)
    if (run - at === ticks) return at > start + ticks ? { kind: "code", start, end: run, ticks } : null
    at = run - 1
  }
  return null
}

const ESCAPES = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }

function escape(text) {
  return text.replace(/[&<>"]/g, (character) => ESCAPES[character])
}

// The HTML showing the text: a <div> for each of its lines, every character
// in them, with spans for the code. A line break is the edge between two
// lines, never a character in the DOM, so the caret's always on the line it
// looks to be on.
export function markupOf(text) {
  const parts = codeIn(text)
  const blocks = parts.filter((part) => part.kind === "block")
  const codes = parts.filter((part) => part.kind === "code")
  let start = 0
  return text.split("\n").map((line) => {
    const end = start + line.length
    const block = blocks.find((part) => start >= part.start && start <= part.closeEnd)
    const html = block ? blockLine(line, start, end, block, text) : codeLine(text, start, end, codes)
    start = end + 1
    return html
  }).join("")
}

// The editor's lines made these, changing only the ones that differ, and
// saying whether any did. Typing changes the DOM itself, so the line typed
// in is already what it should be, and nothing's replaced: the caret stays
// where the browser put it, and the spelling the browser's marked in each
// line stays marked, rather than being checked all over again. The lines
// the same at the start and the end are kept, so a line added or taken
// away leaves the ones after it alone too.
export function patch(root, lines) {
  const old = [...root.childNodes]
  let head = 0
  while (head < old.length && head < lines.length && old[head].isEqualNode(lines[head])) head++
  let tail = 0
  while (tail < old.length - head && tail < lines.length - head &&
    old[old.length - 1 - tail].isEqualNode(lines[lines.length - 1 - tail])) tail++

  const stale = old.slice(head, old.length - tail)
  const fresh = lines.slice(head, lines.length - tail)
  const after = old[old.length - tail] || null
  let changed = false
  for (let index = 0; index < Math.max(stale.length, fresh.length); index++) {
    const [was, line] = [stale[index], fresh[index]]
    if (was && line && was.isEqualNode(line)) continue
    if (was && line) root.replaceChild(line, was)
    else if (line) root.insertBefore(line, after)
    else was.remove()
    changed = true
  }
  return changed
}

function lineMarkup(content, classes = "") {
  return `<div class="composer-line${classes}">${content || "<br>"}</div>`
}

function blockLine(line, start, end, block, text) {
  const closing = block.closed && start === block.closeStart
  let classes = " composer-block"
  if (start === block.start) classes += " composer-block-first"
  if (closing || (!block.closed && end === text.length)) classes += " composer-block-last"
  const fence = start === block.start || closing
  const content = fence && line ? `<span class="composer-fence">${escape(line)}</span>` : escape(line)
  return lineMarkup(content, classes)
}

function codeLine(text, start, end, codes) {
  let html = ""
  let at = start
  for (const code of codes.filter((part) => part.start >= start && part.end <= end)) {
    html += escape(text.slice(at, code.start)) + codeMarkup(text, code, start)
    at = code.end
  }
  return lineMarkup(html + escape(text.slice(at, end)))
}

// Code's start and end are where it is in its line, not the text, so typing
// on another line leaves its line the same (patch), and codeSpansIn adds
// the line's start back in.
function codeMarkup(text, { start, end, ticks }, lineStart) {
  const tick = (from, to) => `<span class="composer-tick">${escape(text.slice(from, to))}</span>`
  return `<code class="composer-code" data-start="${start - lineStart}" data-end="${end - lineStart}">` +
    tick(start, start + ticks) + escape(text.slice(start + ticks, end - ticks)) + tick(end - ticks, end) +
    "</code>"
}

// The code in an editor's lines, each with where it starts and ends in the
// text, as [{ code, start, end }]
export function codeSpansIn(root) {
  const spans = []
  let base = 0
  for (const line of linesOf(root)) {
    for (const node of line) {
      if (node.nodeType !== Node.ELEMENT_NODE) continue
      for (const code of node.querySelectorAll(".composer-code")) {
        spans.push({ code, start: base + Number(code.dataset.start), end: base + Number(code.dataset.end) })
      }
    }
    base += lengthOf(line) + 1
  }
  return spans
}

// An editor's lines, as the browser's left them: its <div>s, each a line,
// and anything between them, as text typed in an emptied editor, a line
// of its own. A <br> is only there to hold an empty line open.
function linesOf(root) {
  const lines = []
  let loose = null
  for (const node of root.childNodes) {
    if (node.nodeName === "DIV" || node.nodeName === "P") {
      lines.push([node])
      loose = null
    } else {
      if (!loose) lines.push(loose = [])
      loose.push(node)
    }
  }
  return lines
}

function textNodesIn(nodes) {
  const found = []
  for (const node of nodes) {
    if (node.nodeType === Node.TEXT_NODE) {
      found.push(node)
      continue
    }
    const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT)
    for (let text = walker.nextNode(); text; text = walker.nextNode()) found.push(text)
  }
  return found
}

function lengthOf(line) {
  return textNodesIn(line).reduce((sum, node) => sum + node.data.length, 0)
}

export function textOf(root) {
  return linesOf(root).map((line) => textNodesIn(line).map((node) => node.data).join("")).join("\n")
}

// Where a point in the DOM, as a selection has it, is in the text
export function offsetOf(root, node, offset) {
  const lines = linesOf(root)
  let base = 0
  for (const line of lines) {
    if (line.some((top) => top === node || top.contains(node))) return base + offsetInLine(line, node, offset)
    if (node === root && line.includes(root.childNodes[offset])) return base
    base += lengthOf(line) + 1
  }
  return Math.max(0, base - 1)
}

function offsetInLine(line, node, offset) {
  const point = document.createRange()
  point.setStart(node, offset)
  let count = 0
  for (const text of textNodesIn(line)) {
    if (text === node) return count + offset
    if (point.comparePoint(text, text.data.length) > 0) break
    count += text.data.length
  }
  return count
}

// The point in the DOM at an offset in the text: on its line, at the end
// of a text node rather than the start of the next one's, so the caret
// goes after what it's after.
export function pointAt(root, offset) {
  const lines = linesOf(root)
  let base = 0
  for (const line of lines) {
    const length = lengthOf(line)
    if (offset <= base + length) {
      let count = base
      for (const text of textNodesIn(line)) {
        if (offset <= count + text.data.length) return [text, offset - count]
        count += text.data.length
      }
      return line[0].nodeName === "DIV" ? [line[0], 0] : [root, [...root.childNodes].indexOf(line[0])]
    }
    base += length + 1
  }
  return [root, root.childNodes.length]
}

// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"
import "shortcuts"
import "notifications"

// Action Cable's async adapter can deliver broadcasts out of order, so one
// carrying an older data-version than the element it would replace is
// dropped (see ApplicationRecord#broadcast_version). Turbo renders a stream
// a frame after this event, so it's checked then.
document.addEventListener("turbo:before-stream-render", (event) => {
  const render = event.detail.render
  event.detail.render = (stream) => stale(stream) || render(morphingMedia(stream))
})

function stale(stream) {
  const incoming = stream.templateContent.firstElementChild
  // content without an id, like a flash message, is never stale
  const current = incoming?.id ? document.getElementById(incoming.id) : null
  if (!current?.dataset.version || !incoming.dataset.version) return false
  return Number(incoming.dataset.version) < Number(current.dataset.version)
}

// A message showing images, video, audio or embeds (Markdown::Media) is
// morphed rather than replaced, so they stay as they are, playing or not,
// as it streams, rather than loading again with each broadcast. Each has
// an id, which keeps it matched. Media I clicked to load stays loaded,
// rather than going back to the button the server sends.
function morphingMedia(stream) {
  // Only a replace is morphed; any other action (an append adding a reply)
  // renders as it came
  if (stream.action !== "replace") return stream
  const current = document.getElementById(stream.target)
  if (current?.classList.contains("message") && current.querySelector(".markdown :is(img, video, audio, iframe, .media-blocked)")) {
    stream.setAttribute("method", "morph")
  }
  return stream
}

document.addEventListener("turbo:before-morph-element", (event) => {
  if (event.target.dataset?.mediaLoaded !== undefined) event.preventDefault()
})

// A tweet's embed says how tall it is as it lays itself out. Its height
// is kept through a morph, which would otherwise take the style away.
window.addEventListener("message", (event) => {
  if (event.origin !== "https://platform.twitter.com") return
  let data = event.data
  if (typeof data === "string") {
    try { data = JSON.parse(data) } catch { return }
  }
  const embed = data?.["twttr.embed"]
  const height = embed?.method === "twttr.private.resize" && embed.params?.[0]?.height
  if (!height) return
  const frame = [...document.querySelectorAll("iframe.media-tweet")].find((iframe) => iframe.contentWindow === event.source)
  if (frame) frame.style.height = `${Math.ceil(height)}px`
})

// An embed (Markdown::Embed) says how tall its page is, from its sandbox,
// whose origin is opaque ("null")
window.addEventListener("message", (event) => {
  if (event.origin !== "null") return
  const height = Number(event.data?.overbeeEmbedHeight)
  if (!Number.isFinite(height) || height <= 0) return
  const frame = [...document.querySelectorAll("iframe.media-embed")].find((iframe) => iframe.contentWindow === event.source)
  if (frame) frame.style.height = `${Math.min(Math.ceil(height) + 2, 960)}px`
})

// A tweet's or an embed's height, set above, is kept through a morph, as is
// the theme a tweet's src was given (tweet_controller.js), which would
// otherwise reload it dark
document.addEventListener("turbo:before-morph-attribute", (event) => {
  if (event.target.matches?.("iframe.media-tweet, iframe.media-embed") && event.detail.attributeName === "style") event.preventDefault()
  if (event.target.matches?.("iframe.media-tweet") && event.detail.attributeName === "src") event.preventDefault()
  // Tool calls and thinking I opened stay open through a morph (one waiting
  // on my approval still opens)
  const { attributeName, mutationType } = event.detail
  if (event.target.matches?.("details.tool-call, details.thinking") && attributeName === "open" && mutationType === "remove") event.preventDefault()
})

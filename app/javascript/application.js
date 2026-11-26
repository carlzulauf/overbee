// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"
import "shortcuts"

// Action Cable's async adapter can deliver broadcasts out of order, so one
// carrying an older data-version than the element it would replace is
// dropped (see ApplicationRecord#broadcast_version). Turbo renders a stream
// a frame after this event, so it's checked then.
document.addEventListener("turbo:before-stream-render", (event) => {
  const render = event.detail.render
  event.detail.render = (stream) => stale(stream) || render(stream)
})

function stale(stream) {
  const incoming = stream.templateContent.firstElementChild
  // content without an id, like a flash message, is never stale
  const current = incoming?.id ? document.getElementById(incoming.id) : null
  if (!current?.dataset.version || !incoming.dataset.version) return false
  return Number(incoming.dataset.version) < Number(current.dataset.version)
}

import { Controller } from "@hotwired/stimulus"

// The project landing page's drop area: files dropped on it, or chosen with
// a click, are posted to its form's URL with their progress shown. The
// Files widget's list updates itself, by its broadcast (ProjectUploads).
export default class extends Controller {
  static targets = ["area", "input", "status", "progress", "message"]
  static classes = ["active"]

  connect() {
    this.depth = 0
  }

  enter(event) {
    if (!this.hasFiles(event)) return
    event.preventDefault()
    this.depth++
    this.areaTarget.classList.add(...this.activeClasses)
  }

  over(event) {
    if (!this.hasFiles(event)) return
    event.preventDefault()
    event.dataTransfer.dropEffect = "copy"
  }

  leave() {
    this.depth = Math.max(0, this.depth - 1)
    if (this.depth === 0) this.areaTarget.classList.remove(...this.activeClasses)
  }

  drop(event) {
    if (!this.hasFiles(event)) return
    event.preventDefault()
    this.depth = 0
    this.areaTarget.classList.remove(...this.activeClasses)
    this.upload([...event.dataTransfer.files])
  }

  choose() {
    this.upload([...this.inputTarget.files])
    this.inputTarget.value = ""
  }

  hasFiles(event) {
    return event.dataTransfer?.types?.includes("Files")
  }

  upload(files) {
    if (files.length === 0 || this.busy) return
    this.busy = true
    clearTimeout(this.hideTimer)
    this.progressTarget.classList.replace("progress-error", "progress-primary")
    const data = new FormData()
    for (const file of files) data.append("files[]", file)

    const request = new XMLHttpRequest()
    request.open("POST", this.element.action)
    request.setRequestHeader("X-CSRF-Token", document.querySelector("meta[name=csrf-token]")?.content)
    request.setRequestHeader("X-Requested-With", "XMLHttpRequest")
    request.upload.addEventListener("progress", (event) => {
      if (event.lengthComputable) this.show(Math.round((event.loaded / event.total) * 100))
    })
    request.addEventListener("load", () => {
      if (request.status >= 200 && request.status < 300) {
        this.show(100, "Done")
        this.busy = false
        clearTimeout(this.hideTimer)
        this.hideTimer = setTimeout(() => { this.statusTarget.hidden = true }, 2000)
      } else if (request.status === 413) {
        this.fail("Upload failed: too large (5 GB at most)")
      } else {
        this.fail(`Upload failed (${request.status})`)
      }
    })
    request.addEventListener("error", () => this.fail("Upload failed"))
    this.show(0, `Uploading ${files.length === 1 ? files[0].name : `${files.length} files`}…`)
    request.send(data)
  }

  show(percent, message) {
    this.statusTarget.hidden = false
    this.progressTarget.value = percent
    if (message) this.messageTarget.textContent = message
  }

  fail(message) {
    this.busy = false
    this.messageTarget.textContent = message
    this.progressTarget.classList.replace("progress-primary", "progress-error")
  }
}

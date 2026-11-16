import { Controller } from "@hotwired/stimulus"

// The Models page's list of a server's models: the filter box narrows it by
// name, and a model's toggle saves as soon as it's switched
export default class extends Controller {
  static targets = ["filter", "row", "empty"]

  filter() {
    const words = this.filterTarget.value.toLowerCase().split(/\s+/).filter(Boolean)
    let shown = 0
    this.rowTargets.forEach(row => {
      const match = words.every(word => row.dataset.search.includes(word))
      row.hidden = !match
      if (match) shown++
    })
    if (this.hasEmptyTarget) this.emptyTarget.classList.toggle("hidden", shown > 0)
  }

  submit({ target }) {
    target.form.requestSubmit()
  }

  // A row replaced after its toggle saves keeps to the filter
  rowTargetConnected(row) {
    if (this.hasFilterTarget && this.filterTarget.value) this.filter()
  }
}

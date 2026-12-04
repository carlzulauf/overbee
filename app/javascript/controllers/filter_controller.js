import { Controller } from "@hotwired/stimulus"

// Shows the items whose text has what's typed, as the widget picker's
// search, hiding a group with none left, and saying so when nothing's left
export default class extends Controller {
  static targets = ["input", "item", "group", "empty"]

  filter() {
    const query = this.inputTarget.value.trim().toLowerCase()
    this.itemTargets.forEach((item) => {
      item.hidden = query !== "" && !item.dataset.filterText.includes(query)
    })
    this.groupTargets.forEach((group) => {
      group.hidden = !this.itemTargets.some((item) => group.contains(item) && !item.hidden)
    })
    if (this.hasEmptyTarget) this.emptyTarget.hidden = this.groupTargets.some((group) => !group.hidden)
  }
}

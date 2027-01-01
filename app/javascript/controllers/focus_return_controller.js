import { Controller } from "@hotwired/stimulus"

// When a Turbo Frame inside swaps out the focused element, focus moves to the restoreTo target.
// Focus that is already somewhere else stays there.
export default class extends Controller {
  static targets = ["restoreTo"]

  connect() {
    this.handler = this.restore.bind(this)
    this.element.addEventListener("turbo:frame-render", this.handler)
  }

  disconnect() {
    this.element.removeEventListener("turbo:frame-render", this.handler)
  }

  restore() {
    if (document.activeElement === document.body && this.hasRestoreToTarget) {
      this.restoreToTarget.focus()
    }
  }
}

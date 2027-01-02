import { Controller } from "@hotwired/stimulus"

// Starts an operator's own words from the last ready-made wording they picked.
export default class extends Controller {
  static values = { words: Object }

  connect() {
    this.remember()
  }

  remember() {
    const picked = this.element.querySelector("input[type=radio]:checked")?.value
    if (picked in this.wordsValue) this.picked = picked
  }

  choose({ target }) {
    if (target.type !== "radio" || !target.checked) return

    if (target.value === "own") this.#handOver()
    else this.remember()
  }

  // INVARIANT: only a ready-made wording is replaced. Anything else was typed, published or kept in a draft.
  #handOver() {
    const editor = this.element.querySelector("lexxy-editor")
    const words = this.wordsValue[this.picked]
    const held = this.#comparable(editor.value)
    if (!words || held === this.#comparable(words)) return

    if (Object.values(this.wordsValue).some((wording) => held === this.#comparable(wording))) editor.value = words
  }

  // The editor writes the same words with attributes of its own, such as a number on each list item.
  #comparable(html) {
    const { body } = new DOMParser().parseFromString(html, "text/html")
    body.querySelectorAll("*").forEach((element) => {
      element.getAttributeNames().filter((name) => name !== "href").forEach((name) => element.removeAttribute(name))
    })
    return body.innerHTML.replace(/\s+/g, " ").trim()
  }
}

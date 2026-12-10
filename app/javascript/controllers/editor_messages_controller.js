import { Controller } from "@hotwired/stimulus"

// Says plainly why the editor did not add a file; see /docs/developer/stored-files.
export default class extends Controller {
  static targets = ["status", "message"]
  static values = {
    types: Array,
    imageLimit: Number,
    pdfLimit: Number,
    imageLimitLabel: String,
    pdfLimitLabel: String,
    messages: Object
  }

  refuse(event) {
    const { file } = event.detail
    const message = this.#refusal(file)
    if (!message) return this.#clear()

    event.preventDefault()
    this.#show(message)
  }

  uploaded(event) {
    const { file, error } = event.detail
    if (error) this.#show(this.#format(this.messagesValue.upload_failed, { name: file.name }))
    else this.#clear()
  }

  #refusal(file) {
    if (!this.typesValue.includes(file.type)) {
      return this.#format(this.messagesValue.type_not_allowed, { name: file.name })
    }

    const pdf = file.type === "application/pdf"
    const limit = pdf ? this.pdfLimitValue : this.imageLimitValue
    if (file.size <= limit) return null

    return this.#format(pdf ? this.messagesValue.too_large_pdf : this.messagesValue.too_large_image, {
      name: file.name,
      size: this.#megabytes(file.size),
      limit: pdf ? this.pdfLimitLabelValue : this.imageLimitLabelValue
    })
  }

  #megabytes(bytes) {
    const formatter = new Intl.NumberFormat(document.documentElement.lang || undefined, {
      style: "unit", unit: "megabyte", unitDisplay: "short", maximumFractionDigits: 1
    })
    return formatter.format(bytes / (1024 * 1024))
  }

  #format(template, values) {
    return template.replace(/%\{(\w+)\}/g, (_, key) => values[key])
  }

  #show(text) {
    const paragraph = this.messageTarget.content.firstElementChild.cloneNode(true)
    paragraph.textContent = text
    this.statusTarget.replaceChildren(paragraph)
  }

  #clear() {
    this.statusTarget.replaceChildren()
  }
}

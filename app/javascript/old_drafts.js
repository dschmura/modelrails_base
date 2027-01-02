// Removes a draft its form no longer offers, whichever page is opened and signed in or not.
// Only its form can read a draft, so the time it ends is kept beside it.
const DRAFT = "draft:v1:"
const ENDS = "draft-ends:"
const MINUTE = 60 * 1000
const HOUR = 60 * MINUTE
// For a draft with no end beside it, such as one from before the app kept any.
const UNKNOWN = 7 * 24 * HOUR

// Storage can be switched off or full, and a page must work without it.
const safely = (work) => {
  try { work() } catch { /* the draft goes when its form is next opened */ }
}

const keepEnd = (key, length) => safely(() => localStorage.setItem(ENDS + key, Date.now() + length))

const endOf = (key) => Number(localStorage.getItem(ENDS + key))
const over = (key) => endOf(key) > 0 && Date.now() > endOf(key)

// An end outlives its draft by one page, so other tabs can tell why the draft went.
function removeOldDrafts() {
  const keys = Object.keys(localStorage)
  keys.filter((key) => key.startsWith(ENDS + DRAFT)).forEach((key) => {
    if (localStorage.getItem(key.slice(ENDS.length)) === null) localStorage.removeItem(key)
  })
  keys.filter((key) => key.startsWith(DRAFT)).forEach((key) => {
    if (!endOf(key)) keepEnd(key, UNKNOWN)
    else if (over(key)) localStorage.removeItem(key)
  })
}

// A form stops keeping drafts when another tab sends or discards its draft. One that only ran out is neither.
function hideFromForms(event) {
  if (event.newValue !== null || !event.key?.startsWith(DRAFT)) return

  safely(() => { if (over(event.key)) event.stopImmediatePropagation() })
}

document.addEventListener("form-draft:saved", ({ detail: { key, hours } }) => keepEnd(key, hours * HOUR + MINUTE))
window.addEventListener("storage", hideFromForms, { capture: true })
document.addEventListener("turbo:load", () => safely(removeOldDrafts))

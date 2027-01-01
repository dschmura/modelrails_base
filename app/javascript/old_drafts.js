// Removes a draft its form no longer offers, whichever page is opened and signed in or not.
// Only its form can read a draft, so the time it ends is kept beside it.
import { application } from "controllers/application"

const DRAFT = "draft:v1:"
const ENDS = "draft-ends:"
const MINUTE = 60 * 1000
const HOUR = 60 * MINUTE
// For a draft with no end beside it, such as one from before the app kept any.
const UNKNOWN = 7 * 24 * HOUR
const DRAFT_FORM = "form[data-controller~='form-draft']"

// Storage can be switched off or full, and a page must work without it.
const safely = (work) => {
  try { work() } catch { /* the draft goes when its form is next opened */ }
}

const keepEnd = (key, length) => safely(() => localStorage.setItem(ENDS + key, Date.now() + length))

// While an older draft is on offer, what is typed is not saved and the offer's end stays.
function noteEnd(draft) {
  if (draft.enabled && !draft.offering) keepEnd(draft.storageKey, draft.expiresInHoursValue * HOUR + MINUTE)
}

// Once more a second later: the draft is saved after a pause, which lasts as long as a closed laptop.
function wordsChanged({ target }) {
  const form = target.closest?.(DRAFT_FORM)
  const draft = form && application.getControllerForElementAndIdentifier(form, "form-draft")
  if (!draft) return

  noteEnd(draft)
  setTimeout(() => noteEnd(draft), 1000)
}

function removeOldDrafts() {
  const keys = Object.keys(localStorage)
  keys.filter((key) => key.startsWith(DRAFT)).forEach((key) => {
    const ends = Number(localStorage.getItem(ENDS + key))
    if (!ends) keepEnd(key, UNKNOWN)
    else if (Date.now() > ends) localStorage.removeItem(key)
  })
  keys.filter((key) => key.startsWith(ENDS + DRAFT)).forEach((key) => {
    if (localStorage.getItem(key.slice(ENDS.length)) === null) localStorage.removeItem(key)
  })
}

for (const event of [ "input", "change", "lexxy:change" ]) document.addEventListener(event, wordsChanged)
document.addEventListener("click", (event) => {
  if (event.target.closest?.("[data-action*='form-draft#discard']")) wordsChanged(event)
})
document.addEventListener("turbo:load", () => safely(removeOldDrafts))

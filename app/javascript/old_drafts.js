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

document.addEventListener("form-draft:saved", ({ detail: { key, hours } }) => keepEnd(key, hours * HOUR + MINUTE))
document.addEventListener("turbo:load", () => safely(removeOldDrafts))

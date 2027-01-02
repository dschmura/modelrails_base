---
title: Form drafts
description: Opt-in, client-side recovery for long forms — encrypted snapshots saved to localStorage, expired after 48 hours — and what stays put when a page refreshes itself
keywords: form drafts client-side recovery localStorage encryption draft recovery refresh morph open menu dialog state
---

# Form drafts

Opt-in, client-side draft recovery for long forms. As the user types, an encrypted snapshot of the form is saved to the browser's localStorage; on return, a notice offers **Recover** / **Discard**. Drafts expire after 48 hours and never leave the browser.

## When to use it

- Losing the words would hurt: a document, an application, an invitation with a message.
- The form takes long enough to fill in that someone may be interrupted or signed out.

## When not to use it

- **Auth forms** (sign-in, password change, passkeys): never.
- **A short form** that is quick to fill in again. The notice would cost more than it saves.
- **Auto-submit forms.** Recovery dispatches `change`, which would trigger submission.
- **Hidden-backed widgets.** A widget whose value lives in a bare hidden input with no visible control cannot recover: `recover()` never writes hidden fields back, and the announcement degrades to "could not be restored". Draftable fields must be DOM descendants of the form (`form=`-attribute outsiders are excluded).
- **Words that must follow someone to another device, or must never be lost.** Save those on your server.

## Opting a form in

```erb
<%= form_with model: @thing, id: "thing_form", data: form_draft do |form| %>
  <%= render "shared/form_draft_notice" %>
  ...fields...
<% end %>
```

**Key requirements:**

- **Form must have an `id`** — `form_with` does not auto-id the form element; the default draft key falls back to `action:method`. Assign an explicit `id:` so drafts are keyed consistently.
- Repeated identical forms on one page must each name their draft, such as `data: form_draft(key: dom_id(record, :draft))`, to avoid collisions.
- Pass other `data:` settings through `form_draft`, such as `data: form_draft(controller: "quote", turbo_frame: "_top")`. The form's own controllers and actions are kept beside the draft's.
- Exclude any field with `data-form-draft-ignore`. Passwords are always excluded, regardless.
- On a form that starts empty and has choices to make, such as a role, mark every field that holds what someone writes with `data-form-draft-content`. A draft is then kept only while one of them has something in it. Mark all of them: words in a field without the mark don't count, and are not kept on their own. Without any mark, every change to the form keeps a draft.
- Override expiry per form: `data: form_draft(expires_in: 1.day)` (default 48 hours).

`form_draft` is in `app/helpers/form_draft_helper.rb`. A form that lists the controller and its actions by hand still works.

## While a draft is on offer

An earlier draft stays as it is until the person picks **Recover** or **Discard**, even if they start typing first. Until they pick, what they type is not backed up.

- **Recover** puts the draft back in the form, over anything typed in the same fields.
- **Discard** deletes the draft and starts backing up what they typed meanwhile.
- **Sending the form** deletes the draft. If the server refuses the form, the draft stays on offer.

## When the app sends someone elsewhere first

If the session has ended, sending a form leads to the sign-in page, and nothing is saved. The draft is kept, and is offered when they open the form again. The same goes for a form stopped to confirm who they are, to agree to the code of conduct, or because the record is gone or they may not change it.

This needs no markup. When a form is stopped before its controller action finishes, the page it's redirected to carries the header `X-Form-Refused`, and the draft stays (`app/controllers/concerns/reports_refused_forms.rb`). An action that finishes and redirects counts as accepted, even with an alert. To refuse a form from inside an action, render it again with a 422.

## Rich text (Lexxy)

Lexxy recovers, with nothing extra to set. `<lexxy-editor>` is a form-associated custom element: it carries the `name`, it participates in `FormData`, and its `value` setter re-renders the editor, so the generic restore path handles it. It does not emit `input` or `change`, so `form_draft` also listens for its own `lexxy:change`.

One thing to watch on a form with an editor:

- **Mark hidden routing fields `data-form-draft-ignore`.** A hidden field with no visible sibling (a `type` discriminator carried from the URL, say) downgrades every restore to the partial announcement — telling the user content was left behind when the editor was in fact refilled.

## Refreshes while someone types

A change by one member refreshes every open page in the workspace. From the first change to a form until it's sent, `app/javascript/unsaved_forms.js` keeps that form as it is, with any field outside it that joins it by `form=`, and lets the rest of the page update. This covers every form, with or without a draft, including the rich text editor and pickers, and needs no markup.

- **After it's sent,** the form takes the server's answer again. If the request never reached the server, the words stay.
- **Until then,** the form doesn't show changes someone else saves to the same record, and the last save wins.
- **In your own controller,** `hasUnsavedChanges(form)` from `unsaved_forms` says whether a form is being kept. Setting a field from JavaScript counts only if you dispatch `input` or `change` on it.

## Refreshes while something is open

Apart from a form being filled in, the same refresh sets the page back to what the server sent. Anything the browser changed on its own is lost unless its controller keeps it.

- **A dialog stays open,** with the focus inside it, if its `id` is the same on every render, such as `id: dom_id(record, :remove)`. Without one the partial makes up a new `id` each time, and a refresh swaps the open dialog for a closed one. After a form in it saves and redirects, the dialog closes.
- **A menu closes,** and one click opens it again. So does a fold made with `<details>`.
- **In your own controller,** the element stays connected through a refresh, so `connect()` doesn't run again. If it writes text or attributes that must not go back, write them again on `turbo:morph-element`, as `confirm_input_controller.js` does. Decide whether something is open by looking at the page, not at a field of the controller, or the two can disagree after a refresh.

## Security posture

Encryption protects drafts at rest on the device; it does not protect a live session from XSS — CSP and output escaping do.

Drafts are AES-256-GCM-encrypted per user (key derived server-side, delivered via meta tag, imported once and scrubbed from the DOM). A different user on the same browser cannot read them, and their entries are swept on the next user's first draft-enabled page view. Rotating `secret_key_base` invalidates outstanding drafts. Concurrent tabs are last-write-wins. If you add session-replay or DOM-capturing telemetry, scrub the `form-draft-key` before sending. If a form needs drafts with real retention guarantees, use server-side autosave instead — this feature is deliberately not that.

## Expiry and cleanup

Drafts expire after 48 hours. The stored entry is deleted on **Discard**, on a successful submit, when any page of the app is opened after it has expired, or when a read finds it expired or invalid — **Recover** fills the form but leaves the entry in place until one of those events (or the next autosave overwrites it). Pending edits are flushed to storage on Turbo navigation (`turbo:before-visit`) and when the tab is hidden (`visibilitychange`); recovery itself is offered only on the next page render.

`app/javascript/old_drafts.js` removes the expired ones, signed in or not. It can't read a draft, so each time one is written it keeps the time it ends under `draft-ends:` beside it, and a form's own `expires_in` counts. That time goes one page after its draft. A form still open in another tab goes on keeping drafts. Two cases take longer:

- A draft from before the app kept that time goes a week after the next visit, or as soon as its form is opened.
- A draft stays in a browser that never opens the app again.

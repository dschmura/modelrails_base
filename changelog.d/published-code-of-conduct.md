### Changed

- The code of conduct page shows its date right under the title, now as "Last updated", and its opening words sit under a new heading, "About this code".
- The code of conduct page is drawn from the sections listed in `config/policies.yml`. Words you changed in your default language's locale files still show, except the date line, which is now `policy_documents.version.last_updated_html`. If you changed the page's view to add, drop or reorder sections, list your own in `config/policies.local.yml` instead.
- If you keep your own copy of `app/views/code_of_conducts/show.html.erb`, start again from the template's. An old copy shows the words in your locale files, never a published version, and nobody can agree from it once a version is published. It also uses `code_of_conducts.show.revised`, which is gone.
- The title and sections of the code of conduct always show in the app's default language, even if you translated them.
- With the code of conduct on, people can read the privacy page before they agree.

### Added

- Public pages for a policy's published versions, at `/policies/code-of-conduct/versions`. They return 404 while the code of conduct is off and until a version is published, and there is no screen for publishing yet. Their routes are named `policy_versions` and `policy_version`. If your app already uses those names, yours win, and the links to these pages go to your routes.
- Once a version of the code of conduct is published, that version decides who is asked to agree again. Until then `revised_on` decides, by the day, as before.
- Someone who presses "I agree" after a newer version came out is told the words changed and asked to read them again. Nothing is recorded until they agree to the newer words.

### Fixed

- With a `revised_on` in the future, someone who agreed was sent back to the code of conduct page each time, until that day. Now they can carry on, and are asked again when the day comes.
- The docs at `/docs` showed an error to someone signed in who still had to agree to the code of conduct. Now they are sent to agree. Under the `none` preset with the code of conduct on, someone who had agreed but not finished onboarding got an error there too, and is now sent to onboarding.

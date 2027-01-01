### Changed

- The code of conduct page shows its date right under the title, now as "Last updated", and its opening words sit under a new heading, "About this code".
- The code of conduct page is drawn from the sections listed in `config/policies.yml`. Words you changed in the locale files still show, except the date line, which is now `policy_documents.version.last_updated_html`. If you changed the page's view, list your own sections in `config/policies.local.yml` instead.

### Added

- Public pages for a policy's published versions, at `/policies/code-of-conduct/versions`. They return 404 while the code of conduct is off and until a version is published, and there is no screen for publishing yet.
- Once a version of the code of conduct is published, that version decides who is asked to agree again. Until then `revised_on` decides, by the day, as before.

### Fixed

- With a `revised_on` in the future, someone who agreed was sent back to the code of conduct page each time, until that day. Now they can carry on, and are asked again when the day comes.
- The docs at `/docs` showed an error to someone signed in who still had to agree to the code of conduct. Now they are sent to agree. Under the `none` preset with the code of conduct on, someone who had agreed but not finished onboarding got an error there too, and is now sent to onboarding.

### Added

- Operators can edit the privacy policy in the app, under Policies in the operations area. They write their own words or keep the standard ones, and choose how long deleted things are kept before they are removed for good.
- Two promises, on selling information and on closing an account, stay hidden until an operator publishes the privacy policy. The second also needs `OPERATOR_CONTACT`, since it says who to write to.
- After an operator shortens how long deleted things are kept, the privacy page says what was deleted earlier and is still kept longer, unless its "Deleted things" section is switched off.
- The operators' list of policies names the sections to read again when the app has changed since a version was published.
- A page at `/policies` lists every policy, with its date and earlier versions.

### Changed

- The page at `/privacy` shows that policy, and its standard wording says only what the app does. Your old page is gone. If you had changed it or its words in `pages.en.yml`, [carry your words over](/docs/developer/forking#your-own-privacy-page) when you update. Copy those words before you run the tests: `spec/i18n_spec.rb` now calls `pages.privacy.*` unused and says to delete them.
- The footer links to that list in place of the code of conduct. Privacy keeps its own link.
- A form's old draft is removed from the browser when any page of the app is opened after two days, not only when its own form is.
- If your app's default language isn't English, translate `privacy_policy.*`, the new `policy_documents.*` and `operations.policies.*` keys and `footer.policies` before you deploy; until then `/privacy` shows an error.

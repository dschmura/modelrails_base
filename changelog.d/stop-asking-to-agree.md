### Added

- Operators can stop asking people to agree to the content policy. From then on nobody has to, newcomers included.

### Changed

- The standard privacy policy now lists when someone agreed to your policies among what the app keeps. If you published yours, the operators' Policies page names "What the app keeps about you" as a section to read again, unless you wrote that section yourself or switched it off. Publish again to show the new line.
- If your app's default language isn't English, translate `privacy_policy.account.agreed` before you deploy; until then the operators' Policies page shows an error, and so does `/privacy` while no privacy policy is published. Translate `operations.policies.form.agreement.stop` and `stop_hint` too.

### Fixed

- Someone stopped to agree to a policy sees the message that was on its way, such as "You're now signed in." or, for an operator who has just asked everyone to agree, that the version is published.

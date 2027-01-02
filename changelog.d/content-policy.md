### Added

- Operators can publish a content and copyright policy at `/content-policy`: who owns what people post, what others may do with it, and how to report a problem. They pick from ready-made wordings or write their own. Nobody else sees it until they publish it.
- Operators choose whether people have to agree to that policy. Someone who owes more than one policy reads them all on one page, `/policies/agreement`, and agrees once.
- Operators can stop asking people to agree to that policy. From then on nobody has to, newcomers included.

### Changed

- People agree to the code of conduct at `/policies/agreement` too; `/code-of-conduct` is only for reading. If your app has its own copy of that page, a controller that says `skip_before_action :require_code_of_conduct`, or its own rule for who has agreed, [read what to change](/docs/developer/forking#agreeing-to-policies) when you update.
- The standard privacy policy now lists when someone agreed to your policies among what the app keeps. If you published yours, the operators' Policies page names "What the app keeps about you" as a section to read again, unless you wrote that section yourself. Publish again to show the new line.
- If your app's default language isn't English, translate `content_policy.*`, `policy_agreements.*`, `privacy_policy.account.agreed` and the new keys under `policy_documents.*` and `operations.policies.*` before you deploy; until then the operators' Policies page shows an error, and so does `/privacy` while no privacy policy is published.
- A mistake in `config/policies.local.yml` stops the deploy, with an error that names the policy and the section, instead of breaking the policy pages afterwards.

### Fixed

- Someone stopped to agree to a policy sees the message that was on its way, such as "You're now signed in." or, for an operator who has just asked everyone to agree, that the version is published.

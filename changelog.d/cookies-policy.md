### Added

- A page at `/cookies` lists the cookies the app sets: what each is for, how long it stays and whether people can refuse it. Operators edit the words around the table, under Policies in the operations area.
- The suite fails on a cookie the app doesn't list, if it is written in one of the usual ways, and on a page that asks for consent to a category with no cookie listed.

### Changed

- If your app sets analytics or marketing cookies, [list each one](/docs/developer/forking#your-own-cookies) when you update. Until you do, the consent banner is gone, scripts that ask for consent stop loading, and a visitor's saved answer is deleted when they next open a page.
- If your app removed `biscuit_banner` from its layouts or has its own footer, [read what to change](/docs/developer/forking#your-own-cookies) before you list a cookie people can refuse.
- If your app's default language isn't English, translate `cookie_policy.*`, `cookie_list.*`, `policy_documents.version.cookies.*` and `operations.policies.form.table` before you deploy; until then `/cookies`, `/policies` and the operators' Policies page show an error.
- If you already added cookies to the list in `config/initializers/biscuit.rb`, give each one `lasts:` and words in `cookie_list.en.yml`, or `/cookies` and the cookies policy's editor and preview show an error. Once that policy is published, the operators' Policies page does too.
- The cookie banner and the footer's "Cookie settings" button show only while the app lists a cookie people can refuse. The template lists none.
- The banner's "Learn more" leads to `/cookies`. A page of your own at that address stays.

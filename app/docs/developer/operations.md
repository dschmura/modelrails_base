---
title: Instance operations
description: Who an operator is, how the first one comes to exist, what the operations area can and cannot do, and the security posture around it
keywords: operator operations admin instance bootstrap invite-only suspend lock workspace activity owner policies code of conduct content copyright publish version history
---

# Instance operations

An **operator** administers the whole instance from above the workspaces:
creating and locking workspaces, looking users up, granting other operators,
and reading activity across every workspace. Operators are ordinary users
with an `Operatorship` row — nothing else marks them out, and holding one
does not make them a member of anything. The operations area never opens a
workspace the way a member does; see [Extending: Cross-workspace
queries](extending#cross-workspace-queries), Pattern 4.

## Day one on an invite-only instance

Nobody can reach `/operations` until an operator exists, and both
`operators:grant` and `tenancy:owner_setup_link` abort with "User not found"
if the email has no account yet — so a person must exist first.

Under the `:shared` preset (see [App Presets](presets)) the grant already
happened: the seed gives the bootstrap Owner an operatorship at boot, because
on that preset someone has to be able to create workspaces and see users
before anyone else exists. The seed also gives that account a placeholder
password nobody knows, so you still claim it with the
`tenancy:owner_setup_link` line below — skip only `operators:grant`.

On any other preset, `db:seed` creates no user, so pick the path that matches
your `SIGNUP_MODE`:

- **Signup is open.** Register through the normal flow first
  (`/session/new` → registration magic link → name), then continue below.
- **Signup is invite-only.** Nobody can register yet, so mint the
  account from the console — `User.create!` needs only `email_address`,
  `first_name` and `last_name`; a password is optional. This also runs
  `User#onboard_workspace` like any other signup, so depending on your
  `WORKSPACE_ON_SIGNUP` preset it may hand the new account a personal
  workspace or a shared-workspace membership as a side effect — harmless for
  an operator account, but worth knowing before you're surprised by it in
  the member list.

  ```sh
  bin/rails runner 'User.create!(email_address: "me@example.com", first_name: "Me", last_name: "Operator")'
  ```

These commands run wherever the database is. On a Kamal deploy, `bin/rails` on
your laptop reaches your development database, and production would still have no
account. Use `bin/kamal console` for the `User.create!` line, and
`bin/kamal app exec --reuse "bin/rails 'operators:grant[me@example.com]'"` for the tasks.

Either way, then:

```sh
bin/rails 'operators:grant[me@example.com]'
bin/rails 'tenancy:owner_setup_link[me@example.com]'
```

The quotes matter in zsh, the shell a Mac opens by default: unquoted square
brackets are a glob pattern, and the command stops at "no matches found"
before Rails sees it.

`operators:grant` grants an `Operatorship` (idempotent — running it again
just reports they're already an operator) and records the address as
verified — an operator typed it, the same vouching the `:shared` seed does —
which is what sending invitations requires (`User#can_invite?`); a
console-minted account has no verified address otherwise, and its first
create-for-owner would be refused with "Verify your email address before
sending invitations." When both commands finish the account can sign in,
operate, and invite. `tenancy:owner_setup_link` mints
a short-lived `set_password`-intent sign-in link and **prints it to your
terminal** — it is never emailed, so this step needs no working SMTP even on
an invite-only instance where the open-signup path above does. Opening the
link and confirming signs you in (satisfying the reauthentication the area
force-checks on every request, [below](#how-it-stays-safe)) and lands you on
`/settings/password/new` to set one (when `AUTH_PASSWORDS=enabled`; otherwise
on the signed-in home page); open `/operations` from there, or
navigate there directly while that sign-in is still fresh. If you let the 15-minute
reauth window lapse before setting a password, the next `/operations`
request bounces you to the reauthentication interstitial, and a
still-passwordless account's only factor there is an emailed one-time code —
so set a password in that first window if outbound mail isn't wired up yet.

## Read-only queries

To look at production data without risking a write, use the `query` alias.
It runs `bin/rails query` in the running container, which prevents writes
and prints JSON. Quote the expression twice, once for your shell and once
for the container's:

```sh
bin/kamal query "'User.count'"
bin/kamal query schema
bin/kamal query models
bin/kamal query explain "'User.where.not(suspended_at: nil)'"
```

`--sql` treats the input as raw SQL instead of an Active Record expression.
Reach for `bin/kamal console` only when you mean to change something.

## What the area does

- **Workspaces** (`/operations/workspaces`) — every kept workspace, locked
  ones included. Open one to see its member list and recent activity, lock
  or unlock it, or create a new one: an existing user's email makes them the
  owner immediately; an unknown email makes *the operator* the interim
  owner and sends that email an ordinary workspace invitation carrying the
  Owner role. See [The operator becomes the owner](#the-operator-becomes-the-owner)
  below — this is deliberate. Creation honors `TENANCY_WORKSPACE_CREATION`
  the same as the tenant-side flow; the operations area does not bypass it.
- **Users** (`/operations/users`) — a paginated list of everyone with an
  account, **newest first**, with a filter over it. The order is `created_at`
  and cannot be a name: names are encrypted non-deterministically, so an SQL
  sort reads ciphertext and a keyed digest is not order-preserving — the only
  SQL-orderable name key would be a plaintext column, which is a security
  decision, not an oversight (see
  [Security: Personal Data at Rest](security#personal-data-at-rest)). The
  filter has two branches for the same reason: an exact match on the
  deterministically-encrypted address, and a bounded decrypt-and-match pass
  over names (`User::Search`, which the activity ledger's search box shares).
  Both caps are stated on the page rather than applied quietly — if there were
  too many accounts to search names, or the match list stopped at its limit,
  it says so. When nothing matches, the page offers the activity ledger's
  search, which also matches workspaces and projects. A user's page opens with their states as badges
  (operator, suspended, sign-in blocked), says since when, and holds every
  control in one row: let a locked-out account try again, or suspend or
  reinstate them (sign-in is refused and sessions end; memberships and roles
  are untouched). A membership in a locked workspace is badged, since that
  is the other reason someone cannot get in. "View activity" opens the
  ledger narrowed to them, and a ledger row's details link back to this
  page. An operator can't be suspended from here — revoke their operator
  access first; `rails users:suspend` is the unguarded break-glass path. See
  [Suspension keeps memberships](#suspension-keeps-memberships) below.
- **Activity** (`/operations/activity_logs`) — every workspace's activity as a
  ledger: newest first, the last 30 days by default, filterable by one search
  box, workspace or the instance level, kind, and date range; sortable by
  time or by workspace name (instance-level rows sit last either way); 25 to
  500 rows a page. The search box resolves an email address, a
  person's name, a workspace or a project, and shows the rows for any of them
  — an email matches exactly (the column is deterministically encrypted),
  everything else matches anywhere in the text. Names are matched after
  decryption in Ruby, the same technique as the members page
  (`ActivityLog::Search`, `WorkspaceRoster` — see
  [Security: Personal Data at Rest](security#personal-data-at-rest)), so they
  are searched only on instances under `User::Search::NAME_SEARCH_LIMIT`
  users (2,000); above that the summary says names were not searched and the
  box answers exact addresses only. Filters apply as you change them. Each row
  opens to the change it recorded, the record it is about, its tier, the
  person's own page, and links that narrow the ledger to that person or to
  that workspace. Controls that must navigate the whole page (sort, rows,
  the pager, a range preset, a pivot) hand focus back to themselves — or to
  the choice just made — in the new document (`data-focus-key`, read by
  `navigation_focus.js`), so a keyboard user is not walked back to the top
  after every sort. Two things the page says on its face and that an
  operator ruling something out must remember: locks and deactivations are
  stored as workspace and member *updates* (filter by those kinds), and most
  rows are written best-effort, so an empty result is not proof. Personal security
  events (password changes, passkeys, new devices) never appear here — that
  split is the same `admin` vs. `personal` visibility the rest of the app
  already uses.

  One kind of `admin` row is excluded on top of that split: a suppressed
  invitation delivery. Those rows are the only evidence that a recipient
  blocked an inviter, and on a single-operator instance the operator is
  usually the inviter — so admin visibility alone would hand them a way to
  confirm a block. `ActivityLog::INVITER_UNREADABLE_ACTIONS` names them and
  the feed filters them out. If you add an action whose existence would tell
  an inviter something a recipient chose not to tell them, add it there too.
- **Access requests** (`/operations/access_requests`) — only when
  `ACCESS_REQUESTS` is on. Pending requests first; admit lets the address sign
  up, decline closes the request. Operators get a daily count by email; see
  [Access requests](users-and-workspaces#access-requests).
- **Policies** (`/operations/policies`) — the code of conduct, the privacy
  policy, the cookies page and the content policy: which version is current, when
  it was published and by whom, with its editor and its history.
  See [Editing a policy](#editing-a-policy).
- **Operators** (`/operations/operatorships`) — who can do all this, and who
  granted them. Granting takes an email that must already belong to a user;
  revoking removes an `Operatorship`, except the last one — see [How it
  stays safe](#how-it-stays-safe).

## What it deliberately does not do

- Act *inside* a workspace. Editing projects, changing settings, inviting
  members — that's a member's job. Grant yourself a membership the ordinary
  way if you need to do it (or, for a workspace you just created for an
  unknown owner, you're already in it).
- Sort the ledger by who acted. Actor names are encrypted with the
  non-deterministic cipher, so SQL cannot order by them, and a sort that
  loads and decrypts the whole result only works under the 500-row cap — a
  header that works on some filters and not others is worse than none. To
  see one person's rows, search for them (the row details offer that pivot);
  time and workspace are the two sorts. The question a Who sort is usually
  reached for — *who has been busiest here* — is answered instead by the
  **Most active** strip above the table: a count per person over whatever
  filter is applied, which states the answer rather than asking you to eyeball
  which alphabetical block is tallest across pages.
- Scope an operator to some workspaces rather than all of them. An
  operator's reach is the whole instance today — `operated_workspaces` is
  every kept workspace, with no notion of "some." A scoped-operator arc that
  narrows this is planned, not built.
- Impersonate a user.
- Find a departed actor. The filters resolve people through `users`, so once
  an account is gone the rows that still carry its name are reachable only by
  scrolling: `actor_name` is encrypted with the non-deterministic cipher, the
  same reason there is no Who sort.

## The Workspace filter changes shape as you grow

On a small instance the Workspace filter is a dropdown of every workspace.
Past `Operations::ActivityLogsController::WORKSPACE_PICKER_LIMIT` (100) it
becomes a search box instead, and the list is not rendered at all.

That switch is automatic, and it is automatic **because you are a fork**. An
operator's reach is every kept workspace on the instance, so the dropdown grew
with your business and was re-sent on every full-page navigation — and sorting
and paging both are. Nobody is watching your instance for the day that starts to
hurt, so the page watches for itself.

What it does *not* do is quietly shorten the list. A workspace missing from a
capped dropdown would be unselectable with nothing on screen to say so, which
trades a slow page for a wrong one. When the search offers more matches than it
shows, it states the number it left out.

Searching is server-side and matches a name fragment or an exact slug.
Workspace names are plaintext, so this is ordinary SQL — unlike people's
names, which are encrypted and searched the slower way described above. A search
matching exactly one workspace applies the filter; several offer you the
choice rather than guessing; none says so.

Ordinary SQL, but not an indexed one: a name *fragment* is a `LIKE '%term%'`,
which no index can serve, so each search examines every kept workspace — about
0.11 ms per thousand, so 11.4 ms at 100,000 workspaces. That is well under the
cost of the encrypted-name pass it sits beside. Past roughly 500,000 tenants,
the answer is prefix matching or FTS5 — a product decision about what a search
means, not a migration.

`?workspace=<slug>` keeps working on both shapes, so links and bookmarks survive
the switch.

## Editing a policy

Open **Policies** and choose **Edit**. For each section, use a ready-made
wording, write your own, or switch the section off. **Preview** opens the result
in a new tab and publishes nothing. From the second version on, say what changed
before you publish.

- **The code of conduct** also asks whether everyone has to agree again.
- **The privacy policy** also asks how long deleted things are kept, under
  "Deleted things". If you write your own words there, the page says the time on a
  line beside them. After you shorten the time, the page adds a line such as
  "Anything deleted before March 2, 2027 at 9:15 AM UTC is kept for 90 days,
  unless the project or workspace it is in is deleted too." It goes once nothing
  deleted before then can be left. The preview doesn't show it. If you switch that
  section off, the time you choose still counts, but the page says none of this.
  The policy's last two sections are promises, which the editor says beside each.
  People see them only once you publish, and then you have to keep them. The one on closing an account is there only while
  `OPERATOR_CONTACT` is set. Lines on password checks and on backups kept with a
  storage service are there only while your app uses those. Publish again after
  any change of backups, how long they are kept, passwords or `OPERATOR_CONTACT`:
  until you do, a published version says what was true before. The Policies page
  says what to read again. In a section you wrote yourself it notices only the
  names in braces, such as `{backups_kept}`, so read those sections yourself.
- **The cookies page** has a table of the cookies the app sets. It comes from the
  app, so you can't edit it or switch its section off. You can change the words
  around it, or leave none below it. When an update changes the cookies, the table
  on `/cookies` changes at once, and your published words don't. Read them again
  then, and publish if they are no longer true. An earlier version shows the
  cookies as they were when it was published.
- **The content policy,** called "Content and copyright", says who owns what people
  post and what you and others may do with it. See
  [The content policy](#the-content-policy).

Ready-made wordings are a starting point, not legal advice.

An update can change the standard wording or your app's list of sections. The
Policies page then names each section that no longer matches the current version,
and so does the editor, so you can read it before you publish. A section dropped
from the list is left out at the next publish, even if its words were your own;
they stay in the history. If you picked a wording the app no longer offers, the
section opens under "Write our own" with the words you published.

What publishing does:

- **The new version becomes the current one.** People read the privacy policy at
  `/privacy`, the cookies page at `/cookies`, the content policy at
  `/content-policy` and the code of conduct at `/code-of-conduct`. You can publish the
  code of conduct while `CODE_OF_CONDUCT` is off, and only operators can open its
  versions until you turn it on.
- **A version is never edited.** To fix a mistake, publish another version.
  Earlier ones stay in the history. While `CODE_OF_CONDUCT` is on, anyone can
  read them at `/policies/code-of-conduct/versions`. Those of the others are at
  `/policies/privacy/versions`, `/policies/cookies/versions` and
  `/policies/content/versions` at any time, each with its note and any
  contact address it showed. Those pages don't say who published; the
  operators' history does.
- **The sections stay as they read that day,** apart from the table of cookies. A
  later change to the locale files, the app's name or any setting a policy describes reaches them when you publish
  again. Until then the Policies page says what has changed: the name or the
  contact, if the current version mentions it, and the sections to read again
  after any other change, such as backups, their days or passwords.
- **The activity ledger gets a row** saying who published which version.

The words the template adds for policies, such as "Last updated", are in
`config/locales/en/policy_documents.en.yml` under `policy_documents.*`. The
labels on the operators' own pages are under `operations.policies.*`. The
standard wording is in `config/locales/en/code_of_conduct.en.yml`,
`config/locales/en/privacy_policy.en.yml`,
`config/locales/en/cookie_policy.en.yml` and
`config/locales/en/content_policy.en.yml`. What the table says about each cookie is
in `config/locales/en/cookie_list.en.yml`.

### The content policy

Most of this policy is promises, so only operators see it until you publish it.
Until then `/content-policy` is not found, the list at `/policies` leaves it out,
and your own list says "Not published, so nobody sees it".

- **Some sections offer several wordings.** Each is shown in full beside its
  name, so you can compare them. Pick one, or choose "Write our own", which starts
  from the one you picked.
- **You have to pick how old people have to be,** or switch that section off. The
  app doesn't ask or check anyone's age.
- **Two sections depend on `OPERATOR_CONTACT`.** Without it, the one on reporting a
  problem is left out, and the one on leaving names nobody to write to. The editor
  says so. Publish again after you set or change it.
- **Choose whether people have to agree.** "Don't ask anyone" publishes it for
  people to read. "Ask everyone to agree" stops each person the next time they use
  the app, you included, until they agree. You can start asking with a later
  version.
- **Once you have asked, newcomers are asked too.** "Don't ask anyone again" only
  spares people who already agreed. To go back to asking nobody, newcomers
  included, choose "Stop asking people to agree". If you ask again later, everyone
  is asked, including people who agreed before. The code of conduct doesn't have this
  choice, because `CODE_OF_CONDUCT` decides whether people are asked.

Someone who owes more than one policy reads them all on one page and agrees once.
See [Code of conduct](users-and-workspaces#code-of-conduct) for what they can still
open until then.

### After a bad publish

1. Open **Policies**, then **History**.
2. Under the last good version, choose **Start from this version**. The editor
   opens with the sections your app has now, filled in from that version.
3. Read each section that used a ready-made wording. It starts with today's
   version of that wording, which may not be what that version said. To bring back the
   old words, copy them from that version's page into "Write our own".
4. Say what changed, choose whether to ask people again, and publish.

If the bad version asked everyone to agree again, "Don't ask anyone again"
doesn't undo that. People who haven't agreed since are still asked, now to the
new version. For the content policy you can choose "Stop asking people to agree",
but then nobody is asked, newcomers included.

### Removing something private

Publishing a clean version doesn't remove the old one. Its words, its note and
the contact address it showed stay readable, and no page has a button to delete
them. A developer takes them out:

1. Publish a clean version first. Otherwise the version before the bad one
   becomes current again, and who is asked to agree can change with it.
2. Open a console on the server with `bin/kamal console` and look at the
   version's settings, here version 3:

   ```ruby
   PolicyVersion.of("code_of_conduct").find_by!(number: 3).settings
   ```

3. **If the answer is `{}`,** delete the version:

   ```ruby
   PolicyVersion.of("code_of_conduct").where(number: 3).delete_all
   ```

   Use `delete_all`: a version refuses `destroy` and `delete`. The version
   leaves the history, its address returns 404, and the other versions keep
   their numbers.

   **If it is anything else,** the version holds how long deleted things are
   kept. Empty it and leave its row:

   ```ruby
   PolicyVersion.of("code_of_conduct").where(number: 3)
     .update_all(sections: [], facts: {}, note: "The words of this version were removed.")
   ```

   Its page still opens, with its date and no words. The history shows the
   note, so write one that says nothing private.
4. Do the same for any other version that holds the text. A section that was
   switched off still keeps its words in the database.

Backups made before then still hold it, whichever you did.

The purge reads the versions that hold a time to keep [every time people were
promised](architecture#deletion), so removing one can delete someone's work
early. Every version of the privacy policy published in the app is one.

If one was removed anyway, the next version that holds a time still says what
held just before it, so that promise is kept. These are lost: the time of the
last version, the time before the first one, and, when several in a row were
removed, all their times but the last.

### Repairing a time the app can't read

A version's `settings` hold how long deleted things are kept. If someone changed
them by hand and the app can't read them, nothing deleted is removed, the purge
reports it every day, and no time can be published. Repair it in a console on
the server (`bin/kamal console`):

1. Ask which version it is and what it holds:

   ```ruby
   DeletedRetention.problem
   ```

2. Look at what every version holds. `days` is how long that version told people
   deleted things are kept, and `before` is how long they were kept until then.
   Each is a whole number of days or `"forever"`:

   ```ruby
   PolicyVersion.of("privacy").order(:number).pluck(:number, :settings)
   ```

   Keep whichever of the two you can still read in the broken version, and
   replace only the other. When a version in between was removed, the broken
   version's own `before` is the only record of what that one promised.

   - **`days`:** use the `before` of the version just after it, if that can be
     read and no number is missing between them. Otherwise use what the
     version's own page says.
   - **`before`:** use the `days` of the version just before it, if that can be
     read and no number is missing between them.
   - **Neither:** write `"forever"`. A time that is too short deletes things
     people were told would be kept.

   Here version 2 was removed, and version 3 still had its `before` of 90:

   ```ruby
   PolicyVersion.of("privacy").where(number: 3)
     .update_all(settings: { "deleted_after" => { "days" => 30, "before" => 90 } })
   ```

3. Ask for the problem again. When the answer is `nil`, the purge starts again
   at its next run, and an operator can publish.

## The operator becomes the owner

Creating a workspace for an email with no account doesn't leave that
invitation floating with nobody to receive it: the operator who created the
workspace becomes its owner immediately, and the invited email gets an
ordinary Owner invitation through the same path any workspace invitation
uses. This was deliberate, not an oversight — "invited to nothing" isn't a
state this product has a page for, and routing it through the ordinary
invitation flow means every other page in the app can keep assuming a
workspace always has an owner.

The consequence: until the invited owner accepts, the operator is a real,
tenant-visible member of that workspace, showing up in its member list like
anyone else. Nothing removes them automatically — not on acceptance, not
ever. Hand off deliberately, the same way any owner would: transfer
ownership or leave the workspace once the new owner is in place. An operator
who creates workspaces regularly and never hands off accumulates
memberships this way. That is decided, not outstanding: filtering the switcher
would need membership provenance the schema does not carry, and auto-leaving on
acceptance cannot tell an operator's interim ownership from an owner inviting a
co-owner. If operators are ever scoped to particular workspaces, hand-off stops
being only untidy — a stale interim membership would confer real access rather
than redundant access — so it becomes an acceptance criterion of that arc.

## Suspension keeps memberships

Suspending a user discards nothing: memberships, roles and project access
are all left exactly as they were. A suspended sole owner still owns their
workspace, and reinstating them restores that access with no further
repair. While they're suspended, that workspace simply has no active
owner able to sign in — that's the point of a hold, not a gap in it.

## Who learns about a hold

One rule, applied in all three directions, so there is no per-surface exemption to keep straight:

- **The person, at the moment of impact.** The sign-in attempt that is refused says so. That is the only moment the information is actionable for them.
- **Tenants, never.** A hold is between the operator and that person. Their memberships, roles and rows are untouched, and no workspace-facing surface marks them as held — a member list that showed it would disclose an account-level decision to people with no part in it.
- **Operators, always.** The operations user page names the state, says since when, and holds the controls.

**Mail follows the same rule wherever the app chooses the recipient: a suspended address gets no notification, no digest, and no invitation.** `NotificationMailer` drops any message whose recipient is suspended (`abort_when_recipient_suspended`), which covers workspace notifications and the security notices that ride the same path — password changed, sign-in from a new device — neither of which can occur while sign-in is refused anyway. The digest's candidate scope is `User.not_suspended` (`DigestMailerJob`), so a held account costs no work, and `InvitationMailer#abort_unless_deliverable` skips a suspended address without stamping a suppression row. Mail that answers a request typed at the sign-in screen is the exception: a magic link or a password-reset link **is still sent** to a suspended address (`MagicLinksController#create`, `PasswordResetsController#create`), because those endpoints deliberately answer every address the same way rather than reveal which accounts exist; the link it carries is refused at redemption (`Authenticatable`, `User::SuspendedError`). Withholding security mail is the deliberate part and worth arguing with: a suspended user cannot act on a security notice, because the sign-in that would let them act is exactly what is refused. A reset on reinstatement recovers the same ground through the same address. The alternative — exempting security mail — buys a notification nobody can use in exchange for a second rule and a class of mail that must be kept straight forever.

The same principle settles what an operator's action on a user records: `User::Suspension#suspend!` and `#unsuspend!` write their audit rows at **admin** visibility (`ActivityLog.record_security_event!` with `visibility: "admin"`), so the operations ledger shows them and neither a workspace surface nor the person's own security feed, which reads only personal rows, ever does.

## How it stays safe

- A non-operator gets a 404 on every `/operations` route — the area's
  existence isn't confirmed to them.
- Every request re-checks reauthentication, hard-wired on
  (`force: true`): it fires even for a fork that has turned
  `reauth_enabled` off. This is the app's only surface gated on *every*
  action, GET included, not just mutations — see [Security:
  Re-Authentication](security#re-authentication-sensitive-changes).
- `Operations::` controllers never include `WorkspaceScoped` and never set
  `Current.workspace`; a workspace is reached only through the signed-in
  operator's own reach relation, `Current.user.operated_workspaces`. See
  [Extending: Cross-workspace queries](extending#cross-workspace-queries),
  Pattern 4.
- The last operator can't be revoked from the panel — the roster refuses, so
  an instance can't lock everyone out through the UI. See [Locked out
  (break-glass)](#locked-out-break-glass) below for the server-access path.

  The guard (`Operatorship#revoke_by_operator!`) is atomic under
  concurrency: `BEGIN IMMEDIATE` opens the transaction at the block's first
  statement, so the count runs under the writer lock (`lock!` is only a
  reload on SQLite, not the mechanism) — two operators revoking two
  *different* rows can't both pass the count check and leave zero (the
  lock-then-check shape of every guarded mutator — see [Architecture §
  Concurrency](architecture); a Postgres fork must add an explicit lock). It
  also refuses an operator revoking their own row outright, and checks that
  case AFTER the last-operator one:
  when only one operator remains, that operator is necessarily the one
  attempting the revoke, so `:last_operator` is the more useful refusal — it
  names the break-glass path, where a generic self-revoke refusal would
  point at a second operator who doesn't exist.
- Granting and revoking an operatorship writes an audit row in the same
  transaction as the grant or revoke, and those rows sit behind the
  security retention floor described in [Security: Activity
  Tracking](security#activity-tracking).
- An operator locking or unlocking a workspace shows up in that workspace's
  *own* activity feed too, named as the actor — a tenant owner can see that
  an operator touched their workspace, not just that it happened.

## Locked out (break-glass)

Three rake tasks are the server-access door the panel deliberately can't
open:

```sh
bin/rails operators:list             # who currently operates the instance
bin/rails 'operators:revoke[email]'  # take operator access away
bin/rails 'operators:grant[email]'   # give operator access
```

- **The last operator left, or an instance somehow has none:** `grant` a
  known user directly — it doesn't require an existing operator to run it.
- **An operator lost access** (locked account, gone email, anything short of
  a compromise): `list` to confirm who currently holds it, then `grant` a
  replacement.
- **An operatorship needs to be pulled** (compromise, off-boarding, or just
  cleaning up a stale grant): `revoke`.

`revoke` deliberately has **no** last-operator guard the way the panel does
— it's the break-glass path precisely for the case the panel refuses to
handle, so it always does what you ask.

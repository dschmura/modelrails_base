---
title: Stored Files
description: Every uploaded file gets one record, with its original kept encrypted and bound to that record, and the holding record says who may see it
keywords: stored files upload original encrypted sealed aes gcm nonce key rotation active record encryption processing revision sized copies crop queue serving byte range signed id stock routes refused rich text gps
---

# Stored Files

Stored files are being built: every uploaded file gets one record, with its original kept encrypted. This page grows as each part lands, and describes only what exists today.

## Sealed originals

`StoredFile::Original` (`app/models/stored_file/original.rb`) encrypts an original's bytes and decrypts them again. [Processing](#processing) seals each upload's raw bytes with it, and [Serving](#serving) opens it again for the original's download.

- **Cipher.** AES-256-GCM. Each encryption uses a fresh random 12-byte nonce, and the sealed bytes are the nonce, then the 16-byte authentication tag, then the ciphertext.
- **Key.** Derived from the app's Active Record encryption primary key, using the label `stored file originals`. The derived key is separate from anything Active Record encrypts itself.
- **Bound to its record.** The stored file's id is authenticated along with the bytes, so an original opens only under the record it was sealed for. Opening it under another id, or after any byte changed, raises `StoredFile::Original::Unreadable`.
- **Rotation.** The newest primary key encrypts. Every key the app still holds is tried, newest first, to decrypt, so adding a new primary key keeps older originals readable. An original sealed under a key the app no longer holds cannot be read.
- **Configuration.** With no Active Record encryption primary key configured, sealing raises Active Record's own configuration error rather than falling back to anything.

## The record and who may see a file

Each uploaded file is one `StoredFile` row (the `stored_files` table). It is not workspace-scoped and not audited, because an avatar belongs to no workspace and its details must never reach the activity log.

- **Where it lives.** `workspace_id` is optional. `holder_type` and `holder_id` name the record holding the file, and are both set or both empty (a database check). `uploader_id` is set for every upload, and a user who uploaded a file cannot be deleted while it exists. It is empty only for a file [re-homed from before Release 1](#files-from-before-release-1), whose uploader nobody recorded. A file with no uploader gives its original to nobody (`original_for?` is false for everyone, no one signed in included), its preview to nobody (`StoredFilePolicy#preview?`), and lets nobody show or hide a detail; who sees the cleaned file is still its holder's call.
- **What it is.** `kind` is `image` or `pdf`. `state` is `waiting`, `processing`, `ready` or `failed`, and `failure` is a column for the refusal key. `revision` is an integer, zero to start.
- **What it keeps.** `details` (extracted metadata) and `description` are encrypted at rest. `shown_details` and `edits` are JSON. `width` and `height` are integer columns.
- **Its bytes.** Three attachments: `upload` (the raw upload), `file` (the cleaned copy) and `original` (the sealed original). No blob backs two stored files; a partial unique index on `active_storage_attachments` enforces it.

A model holding stored files includes `HoldsFiles`, which gives it `has_many :stored_files` (destroyed with it) and the seams a fork overrides. Each default asks the holder's own records, never `Current.workspace`.

- `stored_file_owner(stored_file)` is the uploader.
- `stored_file_visible_to?(user, stored_file)` is the owner alone, unless the holder answers otherwise.
- `stored_file_original_for?(user, stored_file)` is the owner alone.
- `stored_file_limits` is `{}`: a holder's own lower limits.
- `stored_file_cropped?(stored_file)` is false: whether everyone sees the file cut to its owner's crop. `User` and `Workspace` answer true, for avatars and logos.

The four holders in the base:

- **`User`:** an avatar's original is visible to that user alone.
- **`Workspace`:** a logo file is visible to that workspace's current members, while the workspace is neither deleted nor suspended (`Workspace#opens_for?`), so any admin can re-crop from its cleaned copy. That closes for everyone, its uploader included, while the workspace is suspended or once it is deleted. The original stays with its uploader, the admin who saved it, even after they leave the workspace, since it holds their own bytes. See [Workspace logo originals](#workspace-logo-originals).
- **`Project`:** a logo is visible to the current members of the project's workspace, not only the project's own members, because the workspace's project list draws every project's logo. It closes once the project or its workspace is deleted, or while the workspace is suspended (`Workspace#opens_for?`); an archived project still shows it. A client sees it while their access reaches the project and its client area is on. `Project#upload_logo!(io, by:)` makes a new logo. It first reads what the bytes are (never the name) and raises `Project::NotAnImage` for anything outside `ApplicationRecord::IMAGE_CONTENT_TYPES`, a PDF or SVG included, before anything changes. Then, in one transaction, it destroys the logo file the project held and creates a `processing` stored file the project holds, uploaded by `by`, under the neutral name `upload`, with `StoredFile::ProcessJob` enqueued at its revision once the transaction commits. An upload that `StoredFile` will not save (one over its 50 MB) rolls the transaction back and leaves the old logo; one the job refuses later, such as a logo over 5 MB, has already replaced it: the earlier stored logo is gone, so only a logo attached before stored files (if the project has one) or the project's initials remain. `Project#logo_file` is the one it holds, whatever its state. `Project#stored_file_limits` is `{ image: { size: 5.megabytes } }`, so `limit_for(:size)` holds a logo to 5 MB and the job fails a larger one as `too_large`. A reader is served the cleaned `file` (or a sized copy of it) through `/files` (see [Serving](#serving)), never the upload or the original. A project's logo is drawn uncropped: `Project` does not answer `stored_file_cropped?`, so it keeps the default `false` and readers get the whole cleaned image, which the round avatar fills with `object-cover`. The projects list and a project's page draw the logo through `project_logo_src` in `Workspaces::ProjectsController`: a `ready` `logo_file` is drawn from `/files/<signed id>?size=320`, the smallest sized copy, since the largest avatar there is 64px. Until it is ready (`waiting`, `processing` or `failed`), a logo attached before stored files (`Project#logo`, Active Storage) keeps showing; with neither, the page shows the project's initials, never a broken image or the upload. A ready `logo_file` wins over an older logo, which stays attached until a later change moves it. The list preloads `stored_files` and `logo_attachment: :blob`, one query each for every row. `project_logo_src` moves to a helper once a project's logo is drawn outside this controller.
  - **Not done yet.** Nothing in the app uploads a project logo: `upload_logo!` has no caller, and no form has a logo field. Logos attached before stored files move onto stored files in a later change. An uploader gets no message when the job later refuses their logo; the project just shows its fallback.
- **`Document`:** a figure is visible to a member of the document's project, or to a client of a project whose client area is on, when the document's resource is shown to clients.

A document member's answer follows the same gates as the document page: no once the document, its project or its workspace is deleted, while the workspace is suspended, or while the project's docs tool is off (`Project#tool_enabled?(:docs)`, the check the document page redirects on). A client's answer follows the client area's document page, which does not check the docs tool, so a client still sees a shared document's figures while it is off. An archived project or workspace still opens that page, so its figures still show.

An unclaimed file, with no holder yet, is visible to its uploader alone.

## Cleaning images

`StoredFile::Cleaning` (`app/models/stored_file/cleaning.rb`) turns an uploaded image into a clean copy. [Processing](#processing) calls it.

- **Entry point.** `StoredFile::Cleaning.clean_image(io, filename:)` returns a `Cleaned` value (`bytes`, `content_type`, `extension`, `width`, `height`) or raises `StoredFile::Cleaning::Refused`, whose `reason` is `:not_allowed`, `:too_many_pixels` or `:not_cleaned`.
- **What the bytes are.** The type is sniffed from the bytes alone, and the name is never consulted. Anything outside `ApplicationRecord::IMAGE_CONTENT_TYPES` (PNG, JPEG, GIF, WebP, HEIC, HEIF, AVIF) is refused as `:not_allowed`, so a PDF named `.jpg` is refused.
- **Pixel cap first.** The width and height come from the header, and an image over 100 megapixels is refused as `:too_many_pixels` before anything decodes it. libvips has no decode-time pixel limit to set, so the header read is the ceiling. A PNG whose header understates its data is not a way round it: libvips decodes only the declared size and ignores the rest.
- **The clean.** Active Storage's configured transformer (`ActiveStorage.variant_transformer`) turns the image upright, converts it to sRGB, keeps the first frame only, fits it within 4096 pixels on the longest side and strips all metadata. The result is a PNG when the image has an alpha channel and a JPEG when it has none.
- **Nothing left behind.** The output is checked by reading segments, never pixels. A JPEG with an APP1 or APP13 segment fails, and so does a PNG with an `eXIf`, `tEXt`, `zTXt` or `iTXt` chunk, or an `iCCP` chunk that is not an sRGB profile. A failing output is refused as `:not_cleaned`, never stored.
- **Where the header is read.** With the [Hot Cell](/docs/developer/hot-cell) on, the width, height and whether there is alpha come from the cell's `stored_files.images.header` operation, which loads the header with libvips and decodes no pixels. An answer without a size, or without saying whether there is alpha, is refused as `:not_cleaned`. With the cell off, libvips reads the header in the app process. Either way, a photo without alpha becomes a JPEG.
- **Only a stripping transformer.** Under any processor other than libvips, `strip: true` does nothing, so the upload is refused as `:not_cleaned` rather than kept raw.
- **Limits.** The pixel cap and the longest side come from `config/stored_files.yml` through `StoredFiles.config`. The size limits live in the same file, but `clean_image` does not apply them: processing checks the stored bytes against them. Read one as `StoredFiles.config.image[:size]`, because `size` is also a Hash method.

## Cleaning PDFs

`StoredFile::PdfCleaning` (`app/models/stored_file/pdf_cleaning.rb`) rewrites an uploaded PDF without the parts that can act on their own. [Processing](#processing) calls it for a stored file whose `kind` is `pdf`.

- **Entry point.** `StoredFile::PdfCleaning.clean(io)` returns the same `StoredFile::Cleaning::Cleaned` value as images, with `content_type` `application/pdf`, `extension` `pdf` and no width or height, or raises `StoredFile::Cleaning::Refused`, whose `reason` is `:not_allowed`, `:locked` or `:not_cleaned`.
- **What the bytes are.** The type is sniffed from the bytes alone. Anything but a PDF is refused as `:not_allowed`.
- **Locked PDFs.** A PDF that needs a password to open is refused as `:locked`. One that opens without a password but carries owner restrictions (no printing, no copying) is cleaned, and the copy has no encryption and no restrictions.
- **What is dropped.** Document JavaScript and JavaScript actions, `/OpenAction`, every `/AA` additional-actions entry, Launch, SubmitForm and ImportData actions, embedded files and file-attachment annotations, a form's XFA, the trailer's document info (`/Info`) and XMP metadata (`/Metadata`).
- **What is kept.** Pages, their content and annotations other than file attachments. A link to a web address (a `/URI` action) is kept.
- **How.** `qpdf` decrypts the file and writes its structure as JSON, the app cuts the parts above from that JSON, and `qpdf` rewrites the file from it, linearized with object streams. Every file it hands qpdf is named `.pdf` or `.json`: Ubuntu's AppArmor profile for qpdf (26.04 and later) refuses to open anything else.
- **Checked before it is handed back.** The rewritten file is read back with `qpdf --json`. If anything it should have dropped is still there, it is refused as `:not_cleaned` and never returned.
- **Where qpdf runs.** In the [Hot Cell](/docs/developer/hot-cell) when it is on, as the `stored_files.pdf.qpdf` operation, in two steps: `open` (decrypt, and write the structure) and `rewrite` (rewrite from the cut structure, and write the result's structure). The app cuts the structure between them, so that logic lives only in `StoredFile::PdfCleaning`. The cell takes no option but the step's name and owns qpdf's arguments; a spec keeps them equal to the app's. Each step must finish within 20 seconds, 1 GB of memory and 64 MB per file (the cell's own ceiling; the largest PDF accepted is 50 MB).
- **Cell failures.** A PDF the cell answers as protected is refused as `:locked`, and any other permanent failure as `:not_cleaned`. A transient failure (the cell restarting or unreachable) is raised, so the job retries the file.
- **qpdf is required.** With the cell off it runs in the app process, killed after 30 seconds per call. If `qpdf` is missing, fails or times out, the file is refused as `:not_cleaned`. CI and the dev container install it beside exiftool, and the Hot Cell image carries it.

## Details

`StoredFile::Details` (`app/models/stored_file/details.rb`) reads what a file says about itself. [Processing](#processing) calls it.

- **Entry point.** `StoredFile::Details.extract(io, filename:)` returns a Hash keyed by `StoredFile::Details::FIELDS`: `taken_at`, `gps_latitude`, `gps_longitude`, `orientation`, `title`, `description`, `keywords`, `alt`, `author`, `copyright`, `location`, `event`, `width`, `height` and `filename`. A field the file lacks is left out.
- **Never kept.** Camera make and model, serial numbers (body or lens), owner names and every other tag outside those fields are never read into the result. The original file name is the one passed in, not read from the bytes.
- **Placeholders.** A description that is only a camera's placeholder (such as `OLYMPUS DIGITAL CAMERA` or `SONY DSC`) is dropped.
- **The date.** `taken_at` is the capture time as ISO 8601, with the file's UTC offset when it records one.
- **Only allowed types.** Bytes that exiftool does not identify as one of `StoredFile::UPLOAD_CONTENT_TYPES` record nothing.
- **Where it runs.** In the [Hot Cell](/docs/developer/hot-cell) when it is on, as the `stored_files.details.exiftool` operation, which takes no options and reads a fixed list of tags the cell owns (a spec keeps it equal to the app's). With the cell off it runs `exiftool` in the app process, killed after 10 seconds, with its warnings discarded.
- **When it can't.** If `exiftool` is not installed, fails, or the cell is unreachable, `extract` returns `{}` and never raises; a cell failure or an unexpected error is logged as a warning. A missing exiftool records nothing rather than failing an upload.
- **Encrypted, and hidden until shown.** A stored file's `details` are encrypted at rest. `shown_details_hash` holds only the fields its owner has chosen to show, and is `{}` until then. `show_detail!(field, by:)` and `hide_detail!(field, by:)` raise `StoredFile::NotOwner` unless `by` is the file's owner, and raise `ArgumentError` for a name that is not in `FIELDS`.

## Uploading into a document

`POST /workspaces/:workspace_slug/projects/:project_slug/files` (`workspace_project_stored_file_uploads_path(workspace, project)`) is the editor's direct-upload URL. `Workspaces::Projects::StoredFileUploadsController` subclasses `DirectUploadsController`, so it takes the same params and answers the same JSON, and the stock Lexxy client needs no change.

- **Who.** A signed-in user who may create a resource in the project: its creator or an editor (`ResourcePolicy#create?`). A project viewer, a workspace member outside the project, a non-member and a signed-out visitor are refused, and a refusal creates no blob.
- **What.** Images (`ApplicationRecord::IMAGE_CONTENT_TYPES`, so no SVG), up to `image.size` in `config/stored_files.yml`, and PDFs, up to `pdf.size` (50 MB, inclusive). The kind is the declared type: `application/pdf` is a PDF, anything else allowed is an image; processing sniffs the bytes and refuses a mismatch. The parent's rate limit applies: 20 requests per 3 minutes per user.
- **What it makes.** A `waiting` `StoredFile` of that kind, held by the uploader and the workspace, whose `upload` is a blob named `upload`. The blob is marked identified and analyzed, since Active Storage would otherwise read bytes the browser has not sent yet; processing sniffs the type itself.
- **The answer.** The parent's blob JSON with `attachable_sgid` set to the stored file's, `signed_id` to its `:stored_file` signed id, and `url` to its [uploader-only preview](#serving). The blob's own signed id is not in the answer.
- **Drawing it.** The document form sets `data-blob-url-template` to the preview route (`stored_file_preview_path(":signed_id")`), so the editor draws a new image from it; Lexxy's default template would point at an Active Storage blob route that does not know the stored file's signed id. A PDF is drawn as Lexxy's file figure and never reads the template; its preview route is not found, since only an image previews.
- **Unclaimed.** The file stays `waiting` until its document is saved, which claims it; a later change sweeps uploads never saved. The global `/rails/active_storage/direct_uploads` route refuses images and PDFs, so a document can only upload through its project.

The editor says why a file was not added. `editor-messages` (`app/javascript/controllers/editor_messages_controller.js`) refuses a file before it uploads when its type is not one the route takes or it is over the route's limit for that type, and says so in a live region under the editor: the file's name, and for a size refusal its size and the limit. When the upload itself fails (the server refused it, or the connection dropped), it says the file could not be added; Lexxy does not pass the server's own reason through. A message stays until another replaces it or an upload succeeds. The types and limits come from `StoredFileUploadsController.editor_limits`, the same values the route enforces, and the words from `stored_files.editor` in `config/locales/en/stored_files.en.yml`, so a fork that changes `config/stored_files.yml` changes the editor too.

## Rich text without files

A rich-text field gets attachments only when it passes its own upload route (`data: { direct_upload_url: }`, as the document form does). Any other `rich_text_area` renders its editor with Lexxy's `attachments="false"`: no attach buttons, and a dropped or pasted file is ignored. `config/initializers/rich_text_attachments.rb` does this once for every field; a field may still pass `attachments:` itself, but `attachments: true` needs its own `direct_upload_url`: without one, files go to the global route, which refuses images, SVG and PDF. The hook relies on Action Text's editor adapter (the pinned edge Rails); on a Rails without it, Lexxy's own tag helper bypasses it. Adding images to another rich-text field is a later recipe.

## Processing

`StoredFile::Processing` (`app/models/stored_file/processing.rb`) and `StoredFile::ProcessJob` take an uploaded image or PDF from `processing` to `ready` or `failed`. A holder claiming a waiting file (`claim!`) and a copy for another holder (`copy_for`) each enqueue the job, in `StoredFile::Holding`.

- **Starting.** `begin_processing!` moves a `waiting` file to `processing` and answers its revision, and raises `StoredFile::NotWaiting` for a file in any other state. The caller then enqueues `StoredFile::ProcessJob.perform_later(stored_file, revision)`. `bump_revision!` moves the revision on, for an edit to call.
- **The order.** The job:
  1. Takes the row first. Unless the row is still `processing` at the job's revision, the job exits before reading any bytes, so a retry that finds it `ready` does nothing. A row still `processing` with no upload fails as `no_upload`.
  2. Copies the upload's bytes from storage, counting them, and refuses past `limit_for(:size)` as `too_large`. That is the size storage holds, not the size the browser declared.
  3. Cleans it by its kind (see [Cleaning images](#cleaning-images) and [Cleaning PDFs](#cleaning-pdfs)), and refuses a cleaned copy past `limit_for(:size)` as `too_large` before storing anything, since a rewrite can grow a file. An image's [details](#details) are read and added to the details the record already holds, so a name set at upload stays. A PDF's are not: the fields are image tags, and in a PDF `Creator` is the program that wrote it and `CreateDate` is not when anything was taken, so a PDF keeps only what the record held.
  4. Seals the raw bytes as the blob that becomes `original`.
  5. Stores the cleaned copy as the blob that becomes `file`, named `file.jpg`, `file.png` or `file.pdf`. An image also gets its sized copies and, when the holder crops, its public copy; a PDF gets neither. None of these blobs is attached yet.
  6. In one transaction, commits `ready`, with the details, `width` and `height` of the cleaned copy (none for a PDF), `original_content_type` (sniffed from the bytes) and `original_key_fingerprint`, then attaches the blobs as `file` and `original`.
  7. Purges `upload`, only after the commit.
- **A later edit always wins.** The commit, and every refusal, writes only `WHERE state = 'processing' AND revision = ?`. When the row has moved on, by an edit or by another run that committed first, the job attaches nothing and writes nothing. It purges only its own unattached blobs and their variants, so the winner's `file` and `original` stay, and it leaves `upload` alone.
- **Refusals.** A refusal sets `state` to `failed` and `failure` to its key: `too_large`, `not_allowed`, `too_many_pixels`, `locked` (a PDF that needs a password), `not_cleaned`, `no_upload` or `cleaner_unavailable`. Its upload is purged once that commits.
- **Limits.** `limit_for(key)` is the lower of the kind's value in `config/stored_files.yml` and the holder's `stored_file_limits` for that kind.
- **Sized copies.** `StoredFile::SIZES` is `[320, 640, 1280, 2048]`. `sized(width)` is the variant of `file` fitted within that width on both sides, with metadata stripped, and raises `ArgumentError` for any other width. All four are made once, through Active Storage's configured transformer, so in the cell when it is on.
- **The public copy.** For a file whose holder answers `stored_file_cropped?`, `public_variant` is `file` cut to `edits["crop"]` (`x`, `y`, `w`, `h`, in `file`'s own pixels), or to a centred square when the crop is missing or does not fit. A file any other record holds has none.
- **The queue.** The job runs on `stored_files`, polled by a worker of its own with one thread (see [Background Jobs](/docs/developer/background-jobs)). Solid Queue's `limits_concurrency` holds a second job for the same stored file while one runs, for up to 30 minutes, when a row still processing counts as stuck. A job whose stored file is gone is discarded.
- **Retries.** A `HotCell::TransientFailure` (the cell restarting, full or unreachable), raised while cleaning or making the sized and public copies, is not the file's fault, so it is never a refusal. The row stays `processing` with its upload, and the job runs again at the same revision. It makes five attempts in all, waiting about 3 s, 18 s, 83 s and 258 s between them (Active Job's `:polynomially_longer`, with up to 15% jitter): six to seven minutes of waiting, inside the 30 minutes after which a processing row counts as stuck. When the fifth attempt fails too, the file fails as `cleaner_unavailable` through the same guarded write as any refusal, so its upload is purged and its holder refreshes. A permanent failure (`HotCell::PermanentFailure`, `Vips::Error`, `ImageProcessing::Error`, or a refusal) fails at once, with no retry.
- **Unexpected errors.** Any other error, such as a missing Active Record encryption key, raises. Solid Queue records the failed job, and the row stays `processing`.
- **Stuck rows.** `StoredFile.stuck` is the rows still `processing` whose `updated_at` is more than 30 minutes old. [Sweeping](#sweeping) marks them failed.

## Holding

`StoredFile::Holding` gives a stored file three verbs. Each is safe on its own, and in each the caller, the holder's write, decides who may use it: these methods check the file's state, never the user.

- **`claim!(holder:)`.** A `waiting` file nobody holds becomes the holder's and `processing` in one guarded `UPDATE ... WHERE holder_id IS NULL AND state = 'waiting'`, so two saves cannot both claim it. `StoredFile::ProcessJob` is enqueued with the resulting revision once the surrounding transaction commits: Rails defers `perform_later` to the commit, so a rolled-back save enqueues nothing. A file already held, or not waiting, raises `StoredFile::Holding::NotClaimable` and is left as it was.
- **`release!`.** The file is held by nothing now, so its row is destroyed. Active Storage purges its blobs afterwards, in its own `purge_later` jobs.
- **`copy_for(holder:, workspace:)`.** A new `processing` stored file for another holder, with the same uploader, kind, details, shown details, edits and description. Its `upload` is this file's original, decrypted. The job then cleans it, makes its sized copies and seals the original again under the copy's id, so it does not open under the source's. It raises `StoredFile::Holding::NotCopyable`, creating nothing, when the file is not `ready`, has no original, or `workspace` is not the file's own: a figure is never copied across workspaces.

## Avatar originals

A user's avatar has two parts. The browser-drawn cropped `avatar` is the picture everyone sees, and it stays an ordinary attachment. The full upload, kept so the user can re-crop, is a stored file. `UserIdentity` (`app/lib/user_identity.rb`) handles both, inside `Identity#apply`'s one save. The stored-file half is `Identity::StoredOriginal` (`app/lib/identity/stored_original.rb`), which workspace logos share (see [Workspace logo originals](#workspace-logo-originals)).

- **A new upload.** `apply(image_original:)` keeps nothing as `avatar_original`. In the same transaction as the user's save, it makes a `processing` stored file:
  - The user is both its holder and its uploader, and `kind` is `image`.
  - Its `upload` is named `upload` and is marked analyzed, so the app never opens its bytes.
  - Any crop goes in `edits["crop"]`.
  - `StoredFile::ProcessJob` is enqueued once that commits, and cleans and seals it like any image.
- **Refused before anything is written.** An `avatar_original` param that is not an uploaded file (a string or a hash) is refused as `:invalid`, and so is one whose bytes are not an image (`StoredFile::Cleaning.image_bytes?`, which refuses a PDF or SVG whatever it is named), and one larger than the avatar stored file's `limit_for(:size)`: the lower of the image limit in `config/stored_files.yml` (20 MB) and `User#stored_file_limits` (none in the base, so 20 MB). None of these writes a blob or releases the earlier original, and the request answers 422.
- **Atomic.** If the user's save fails, or the stored file is invalid (image bytes declared as a type it does not take, such as `text/plain`), nothing is kept: the transaction rolls back and the uploaded blob is purged. `apply` answers `:invalid` with the errors.
- **One original.** A new upload releases the user's earlier stored files. This assumes every stored file a user holds is their avatar, which is true in the base; a fork that has users hold other files must narrow it. It also purges an `avatar_original` attachment from before stored files, once the save commits. Leaving the upload source (to initials or Gravatar) releases them too.
- **Re-cropping.** A crop sent without a new original updates the stored file's `edits["crop"]`. The coordinates are only kept, and the picture everyone sees is still the browser-drawn `avatar`.
- **An unserved public copy.** `User#stored_file_cropped?` is true, so [processing](#processing) also makes a `public_variant` of the cleaned file cut to `edits["crop"]`. Nothing serves it yet: it waits for app-side cropping, a later release.
- **The cropper's image.** `Identity#cropper_url` answers `/files/:id` for a `ready` stored original, with the signed id for `:stored_file`. That serves the cleaned copy to its user alone (`User#stored_file_visible_to?`), never the sealed original. While the file is `waiting` or `processing`, or if it `failed`, the cropper gets the current `avatar` instead, so it never draws a broken image.
- **Before stored files.** A user who still has an `avatar_original` attachment keeps it. Its re-crop loads it from its Active Storage URL, and a re-crop's coordinates go in its blob's metadata, as before, until it is re-homed: a later slice moves each such attachment onto a stored file the user holds and purges the attachment.

## Workspace logo originals

A workspace's logo works as a user's avatar does (see [Avatar originals](#avatar-originals)): `WorkspaceIdentity` includes the same `Identity::StoredOriginal`. The browser-drawn cropped `logo` stays an ordinary attachment and is the picture everyone sees. A new `logo_original` is kept only as a stored file. What differs:

- **Who uploaded it.** The holder is the workspace, and the uploader is the admin saving it. The caller passes that admin: `WorkspacesController#update` builds `WorkspaceIdentity.new(workspace, by: Current.user)`. `Workspace#identity` names no one, so it raises `ArgumentError` if a new original reaches it, before anything is written. Its `workspace_id` is the workspace.
- **Who sees it.** The cropper's `/files/:id` address serves the cleaned copy to every current member (`Workspace#stored_file_visible_to?`), so a second admin re-crops from it. While the workspace is suspended, or once it is deleted, that is not found for everyone, its uploader included. Only its uploader gets the sealed original from `/files/:id/original`, and still does after leaving the workspace, since it holds their own bytes; another admin, like a non-member, gets not found. No original exists until the file is `ready`: the job seals it.
- **Refused before anything is written.** As for avatars, under `logo_original`: a param that is not an uploaded file, bytes that are not an image (a PDF or SVG, whatever its name), or one past `limit_for(:size)` (20 MB, since `Workspace#stored_file_limits` sets none). The earlier original stays, and the request answers 422.
- **One original.** A new upload releases (destroys) every stored file the workspace holds, so a second admin's upload replaces the first admin's original, which then exists for no one. This assumes every stored file a workspace holds is its logo, which is true in the base; a fork that has workspaces hold other files must narrow it. It also purges a `logo_original` attachment from before stored files, once the save commits. Going back to initials, or removing the logo, releases them too.
- **An unserved public copy.** `Workspace#stored_file_cropped?` is true, so processing also makes a `public_variant` cut to `edits["crop"]`, which nothing serves yet. App-side cropping is a later release.
- **A failed original.** If the job refuses it (an image over 100 megapixels, say), the admin gets no message. The browser-drawn `logo` they saved keeps showing, and the cropper re-crops from it.
- **Before stored files.** A workspace that still has a `logo_original` attachment keeps it until slice 10d re-homes it onto a stored file the workspace holds. Until then the cropper loads it from its Active Storage URL, as before, and a re-crop's coordinates go in its blob's metadata.

## Sweeping

`StoredFilesSweepJob` runs every hour on the `low` queue and does three things, each in batches. One row's failure is reported with `Rails.error.report` and the sweep carries on.

- **Unclaimed uploads.** A `waiting` file with no holder, created more than `sweep_after` ago, is destroyed, and its attachments are purged. `sweep_after` is 2 days, in `config/stored_files.yml`. A younger file is kept, and so is a `waiting` file that has a holder. The check and the destroy happen in one transaction, so a save that claims the file first wins. A draft left open past the grace period therefore loses its unsaved uploads, and they are dropped on save.
- **Stuck files.** A file left `processing` for longer than `StoredFile::Processing::STUCK_AFTER` (30 minutes) is marked `failed` with the failure `stuck`, and its raw upload is purged. The write is guarded on the state and the revision, so a job that finishes at the same moment wins.
- **Leftover raw uploads.** A `ready` file that still holds its `upload` (a job crashed after it committed) has the upload purged, once it has been `ready` for longer than the stuck threshold, so the sweep never races a live job's own purge. Its `file`, `original` and sized copies are untouched.

Blobs a crashed run created but never attached are not this job's: `UnattachedBlobsSweepJob` purges them after its own 2-day grace.

## Writing a document

`Document#write(html, by:, workspace:)` (`Document::Writing`, `app/models/document/writing.rb`) sets a document's body and takes up the stored files it names. The caller passes the writer and the workspace (a document's workspace is its resource's project's); the model never reads `Current`.

`Workspaces::Projects::ResourcesController` writes a document's body through `write` on create and update, inside its transaction, so a refused save creates no resource and changes nothing. It re-renders the form with the body the writer submitted and the refusal's message, once in the summary and once under the editor. The editor's `data-direct-upload-url` is the project route (`workspace_project_stored_file_uploads_path`); Lexxy reads it from the element's `data-direct-upload-url` and a field with no URL gets no attachments at all (see [Rich text without files](#rich-text-without-files)).

Each `action-text-attachment` node whose sgid names a `StoredFile` is decided before anything is written:

- **The writer's own unclaimed upload** (nobody holds it, `waiting`, uploaded by the writer, in this workspace) is claimed by the document.
- **A file the document already holds** is kept.
- **A file another document holds**, in this workspace, that the writer may see (`visible_to?`) is copied for the document with `copy_for`, and the node is changed to name the copy. A pasted figure is always a copy.
- **Another writer's unclaimed upload** is dropped from the body without a word: only a stale draft or a forged sgid names one.
- **A stored file that no longer exists** (released since the draft was opened) is dropped from the body too, so nothing the editor sent is stored for it.
- **A blob a `ready` file the document holds was re-homed from** counts as naming that file, and the node is changed to name it: an edit form loaded before the re-homing job rewrote the node still posts the blob, which may already be purged, so the blob id is read from the sgid alone, never by finding the blob. Without this, saving that form would release the re-homed file, cleaned copy and sealed original with it. A file that is not `ready` does not take the node, as in the job, and the node stays on its blob:
  - **still `waiting` or `processing`:** the body does not name the file, so the save releases it and its cleaning is lost, but the blob stays, since the saved node still names it, and the job's next pass re-homes it again. Nothing is lost.
  - **`failed`:** nothing retries it on its own. The job's passes end, the node stays on its blob, and the document stays counted. Like any file the body does not name, the failed file is released by the document's next save; only running the job again by hand would then make a new file and try once more.

Every node kept, claimed or copied loses `url`, `filename` and `filesize` (`Document::Writing::NODE_ATTRIBUTES_STRIPPED`); its alt text, caption, size and content type stay. Afterwards, any file the document held that no node names any more is released. The same file named by two nodes stays while either node remains.

The save, the claims, the releases and the copies run in one transaction, so a raise part way undoes them all and enqueues no job. Deciding reads no file's bytes; only a copy decrypts its source's original.

**Refusals.** The document is not saved, nothing is claimed, copied or released, and `errors.details[:body]` names why. The messages, in `config/locales/en/stored_files.en.yml`, tell the writer what to do:

- `:file_from_another_workspace`: a file from another workspace, even the writer's own.
- `:file_not_visible`: a file another document holds that the writer may not see, or a file held by anything but a document (an avatar, a workspace or project logo).
- `:file_not_ready`: a file another document holds that cannot be copied (`NotCopyable`): still processing, with no original, or one that does not open.
- `:file_changed`: the writer's own upload was claimed by another save between deciding and claiming (`NotClaimable`), as on a double submit.

A PDF's node is decided the same way as an image's: the decision reads the holder, never the kind.

**Not yet.** Nodes whose sgid names anything else (any other legacy Active Storage blob, mentions) are left exactly as they are until their own tasks.

## Drawing a file in a document

A stored file is an `ActionText::Attachable`, so Action Text draws it with `app/views/stored_files/_stored_file.html.erb`. The partial's `stored_file` local is the document's attachment: its `alt` and `caption` come from the node the writer saved, and everything else delegates to the stored file. The markup carries no file name, `url` or file size, and the readers' sanitizer strips `url` and `filename` as well.

- **`ready`.** A figure with an image from the serving route: `src` is the 1280 copy, `srcset` names all four sized copies, and `sizes` says the image is drawn at 40rem at most, or the viewport less 3rem below that (the prose measure caps the body on both reader pages). It carries the row's width and height and `loading="lazy"`. The alt text is the writer's, empty when they gave none, never the file name.
- **A `ready` PDF.** A file card: a link to the served file (`stored_file_path` without a size) that says "Download the PDF", never the file's name, drawn as a bordered block at least 44 px tall. When the writer gave a caption, the link's accessible name adds it in visually hidden text ("Download the PDF: <caption>"), so two PDFs' links are told apart (WCAG 2.4.9); an `aria-label` would not survive the readers' sanitizer. The route sends it as an attachment named `file.pdf`.
- **`waiting` or `processing`.** A figure saying the image (or the PDF) is being prepared, and no image request. When processing concludes, the figure becomes the image or the failure line without a reload: the document page and the client area's reader page both subscribe to the document's signed stream (`turbo_stream_from`), and the write that concludes the file broadcasts a refresh to its holder. The refresh carries no content, so each page fetches itself again as its reader, a client under their own access, and a file no document holds yet refreshes nothing. The reader keeps their place: the application layout (on workspace pages) and the client area's layout both declare `turbo_refreshes_with method: :morph, scroll: :preserve`, so the page morphs in place rather than scrolling back to the top.
- **`failed`.** A figure saying the image could not be kept, never the `failure` code, and no image request.
- **Every state.** The caption, if any, as a `figcaption`.

The editor draws from something else. `to_editor_content_attachment_partial_path` is nil, so Lexxy keeps its own image node (with the alt text and caption) rather than an opaque figure. `to_rich_text_attributes` gives it a `url`: the 1280 copy of a `ready` image, the served file of a `ready` PDF, the uploader's preview while `waiting` or `processing`, and never a file name or size. `attachable_content_type` is the cleaned file's type, else the upload's, else `application/pdf` for a PDF and `image/*` for an image. A PDF is Lexxy's own file node, editable like an image's.

## Serving

`StoredFilesController` serves a stored file at `GET /files/:id`, and `StoredFiles::OriginalsController` serves its original at `GET /files/:id/original`. The `:id` is the file's signed id for the purpose `:stored_file`: `stored_file_path(file.signed_id(purpose: :stored_file), size: 640)`.

- **Signed in, and ready.** The routes need a signed-in user. Only a `ready` file is served; a file in any other state is not found, even when bytes are already attached to it.
- **Who may see it.** `StoredFilePolicy#show?` asks `visible_to?`, and so the holder (see [The record and who may see a file](#the-record-and-who-may-see-a-file)). A signed-in user the holder does not let see it gets not found, never a redirect. A request spec covers a member of another workspace for each of the four holders, and a client with and without access to a document.
- **Every answer.** `Cache-Control: private, no-store` and `X-Content-Type-Options: nosniff`, on refusals too. The file goes out under a neutral name, `file.jpg`, `file.png` or `file.pdf`, never its uploaded one. An image is sent inline; a PDF is sent as an attachment, so the browser downloads it rather than opening it in the app's origin.
- **Byte ranges.** `Accept-Ranges: bytes`. One range is answered with 206 and that range's bytes; several get the whole file with 200; a range past the end gets 416. The body is written by hand, not through `ActiveStorage::Streaming`, which would send the stored name and turn on `ActionController::Live`.
- **Sizes only.** `?size=` takes one of `StoredFile::SIZES` and serves the sized copy [processing](#processing) made. Any other width, a size of a PDF (which has no sized copies), or a copy that no longer exists, is not found. Nothing is transformed on request.
- **The original.** `StoredFilePolicy#original?` asks `original_for?`. The original is decrypted and always sent as an attachment named `original` with the extension of `original_content_type` (`original.bin` when unknown), in that type. An SVG original also gets `Content-Security-Policy: sandbox`. An original that does not open is not found, with a warning in the log.
- **Preview while waiting.** `StoredFiles::PreviewsController` serves the raw upload at `GET /files/:id/preview` (same signed id) so the editor can draw an image before its document is saved. `StoredFilePolicy#preview?` is true for the uploader alone (anyone else, a workspace-mate included, gets not found), and the upload is served only while the file is `waiting` or `processing`: a `ready` file redirects its uploader to `/files/:id`, and a `failed` file or a missing upload is not found. The type is sniffed from the bytes, never the declared type, and must be an image in `ApplicationRecord::IMAGE_CONTENT_TYPES` other than SVG, else not found. The answer carries `Cache-Control: private, no-store`, `X-Content-Type-Options: nosniff`, `Content-Security-Policy: sandbox` and an inline `file.<ext>` name. These are the uploader's own unprocessed bytes, GPS included, and no reader ever gets them.

### Active Storage's stock routes

`RefusesStoredFileBlobs`, included by `config/initializers/stored_file_blobs.rb` into the stock blob and representation controllers (redirect and proxy), answers not found:

- for a blob attached to a `StoredFile` (`file`, `original` or `upload`), for any representation of it, and for a variant's own blob made from one. It refuses before the stock controller processes a variant, so a refused request never makes one.
- for an image a rich text embeds as a bare blob, from before stored files, and for a variant's own blob made from one: on both blob routes, and on the representation proxy route for any variation, stripping or not. These can still carry GPS until they are re-homed. The stock proxy controller marks every answer cacheable publicly forever, and the base app never links a proxy route.

A representation of such an image is served only through the representation redirect route, and only when its variation strips metadata (`saver: { strip: true }`), and under the neutral name `file` with the variant's extension. `RichTextImage.path` (`app/models/rich_text_image.rb`) builds that address, named `file` with the image's extension. `app/views/active_storage/blobs/_blob.html.erb` draws images from it and shows no file name (a writer's own caption stays). A file it does not draw as an image is labelled by kind and size, such as `PDF, 1.2 MB`. `config/initializers/action_text_rendering.rb` keeps the `url` and `filename` attributes out of the rich text readers see. The editor still receives both, with the `url` replaced by `RichTextImage.path` in the editor's HTML. Showing the edit page writes nothing. Lexxy saves the `url` its image was drawn from, though, so once a writer saves the document, the stored body holds the stripping address instead of the raw one.

A pre-stored-files image's stored `url` therefore has one of two shapes, and re-homing must recognise both:

- the raw blob address it was uploaded with, `/rails/active_storage/blobs/redirect/<signed blob id>/<name>`, until the document is saved again from the editor;
- `RichTextImage.path`'s address after that, `/rails/active_storage/representations/redirect/<signed blob id>/<variation key>/file.<ext>`, whose variation is `resize_to_limit: [1024, 768]` with `saver: { strip: true }`.

Either way, the attachment's `sgid` names the blob.

A rich-text attachment that is not an image is left to the stock routes.

## Files from before Release 1

Before stored files, an image or PDF in a document was a bare Active Storage blob: the body's `action-text-attachment` node names the blob by its sgid, and Action Text lists it among the rich text's `embeds`. `StoredFile::Rehoming` (`app/models/stored_file/rehoming.rb`) turns such a blob into a stored file, so it takes the normal path: cleaned, sealed, and served through `/files/...`.

- **`StoredFile.rehome_blob!(blob, holder:)`** makes a `processing` stored file held by `holder`, in the holder's workspace (a document's is its resource's project's), with no uploader. Active Storage never recorded who uploaded a blob, and handing the file to a guess, such as the document's creator, would give that person its original with any GPS it carries; so the sealed original is served to nobody, and readers get only the cleaned file their document already shows. Nothing in Release 1 can recover that original; an admin download under the governance rules is a later release. The new file's `upload` is a copy of the blob's bytes, named `upload`, and `StoredFile::ProcessJob` is enqueued with its revision, as `copy_for` does. The bytes are copied rather than the blob attached, because processing purges the upload, and the document's own blob must outlive that.
- **It only makes the file.** `rehome_blob!` leaves the body and the old blob alone. The caller rewrites the node to name the stored file and saves the body; Action Text then drops the blob from the body's `embeds`, and Active Storage purges it in a `PurgeJob`. While any other record still attaches the blob (another document's body naming it), the purge does nothing: the foreign key refuses it and `purge` lets that pass.
- **Kinds.** A blob whose type is in `ApplicationRecord::IMAGE_CONTENT_TYPES` becomes an `image`, and `application/pdf` a `pdf`: the types the document upload route takes. Any other blob, an SVG included, raises `StoredFile::Rehoming::NotRehomable` and nothing is made; its node stays a bare blob, as before.
- **Which blobs.** A body's sgid can name any blob the writer has ever seen, so a new file is made only for a blob that:
  - the holder's saved body already embeds (its `embeds`, not the HTML being posted);
  - nothing attaches except the rich text of documents in the holder's workspace: never a stored file's `upload`, `file` or `original`, an avatar, a logo, or any other workspace's document.

  This fails closed on purpose: no row says which workspace uploaded a blob, so a blob that rich text in two workspaces embeds is refused in both, the uploading workspace included. What it cannot see is a copy that is no longer there: once the workspace that uploaded a blob removes it from its body, or its rich text is destroyed, a copy pasted elsewhere earlier is the only one left and re-homes like an upload. That copy is re-homed with no uploader too, so its holder gets only the cleaned file, never the original.

  Anything else raises `NotRehomable`, as does a holder that is not a `Document`, or a document with no resource and so no workspace. A blob the upload validations refuse (over 50 MB) raises `ActiveRecord::RecordInvalid` from `create!` instead, with nothing made; an image over the image limit but within 50 MB is made, and processing fails it as `too_large`.
- **Once per blob and holder.** The new file's `details` keep the blob's name as `filename` and its id as `rehomed_from_blob_id`. Re-homing the same blob for the same holder again returns that file, in whatever state it has reached, and enqueues nothing. This lookup comes before the checks above, so a caller holding a blob that the body no longer embeds still finds its file. An edit form posted after the blob is purged has no blob to pass; `Document#write` matches its node by the blob id instead (see [Writing a document](#writing-a-document)). Keeping the id in `details` needs no migration; `details` is encrypted, so the lookup reads the holder's own few files rather than querying. `show_detail!` takes only `StoredFile::Details::FIELDS`, so the id is never a detail anyone is shown. Processing merges what it reads into `details` and keeps the id. Another document in the workspace naming the same blob gets its own file, and a copy made with `copy_for` carries the id with it.
- **Races.** The lookup and the create are not locked by themselves. The caller re-homes inside the transaction that rewrites the node, and SQLite's immediate transactions let one such writer in at a time.
- **`StoredFile.legacy_blob(node)`** is the blob a body's node names. Its sgid decides first: a blob is returned, and anything else (a stored file, say) gives nil. Only when the node has no sgid, or one whose record no longer exists, is its `url` read, in either of the two shapes described under [Active Storage's stock routes](#active-storages-stock-routes): the raw blob redirect, or the stripping representation redirect, with or without a host. It finds any blob the node names, whoever's; `rehome_blob!` is what refuses the wrong ones.
- **`StoredFile.legacy_rows_remaining`** counts the documents still to do, for the release checklist: the `ActionText::RichText` rows that are a `Document`'s `body` and still hold, among their `embeds`, a blob of a kind re-homing takes. Action Text resets `embeds` from the body each time it is saved with content, so once every such node names a stored file, the row stops counting. A body that names only another kind of blob is not counted, since nothing will re-home it. Where the count is not exact:
  - a body saved blank keeps its old `embeds` (Action Text resets them only from a body with content), so it still counts, though nothing in it is left to re-home;
  - a discarded document is counted, on purpose: its blob is still bare, and `Resource#undiscard!` would bring the document back, so re-homing reaches it too;
  - a blob that rich text in more than one workspace embeds is refused in every one of them, so an image pasted across workspaces before Release 1 is never re-homed, and each document naming it stays counted until someone removes the node by hand. That is the accepted cost of failing closed. Once every other workspace's copy is gone, the one left re-homes like any other, still with no uploader.

### The re-homing job

`StoredFile::RehomeJob` (`app/jobs/stored_file/rehome_job.rb`) re-homes every document body `legacy_rows_remaining` counts. Both read one query, `StoredFile.legacy_bodies`, so the job works through exactly the rows the count reports.

- **Queue.** It runs on `low`, with the other housekeeping in [Background Jobs](/docs/developer/background-jobs#named-queues-for-observability): nobody is waiting on it. The cleaning it sets off runs later, one `StoredFile::ProcessJob` per new file on the `stored_files` queue.
- **Batches and the cursor.** `StoredFile::RehomeJob.perform_later` starts at the first body. Each run takes up to `BATCH_SIZE` (100) bodies in id order, after the cursor it was given. When it gets a full batch, it enqueues itself again with the last body's id as the new cursor, and whether any body so far is waiting on a file (below); a shorter batch ends the pass. A body whose blob was refused is still counted, so without the cursor the next run would read it again; with it, each pass reads each body once.
- **Two passes: a node moves only to a ready file.** For every node `legacy_blob` resolves, the job calls `rehome_blob!(blob, holder: document)`, which makes the file on the first pass and returns that same file on every later one. What it does with the node depends on the file's state:
  - `ready`: it points the node's `sgid` at the file and removes its `url`, `filename` and `filesize` (`Document::NODE_ATTRIBUTES_STRIPPED`), the shape `Document#write` saves for an upload;
  - `waiting` or `processing`: it leaves the node on its blob, and the body is waiting;
  - `failed`: it leaves the node on its blob for good. Processing refuses some files (too large, a locked PDF, the cleaner unavailable, stuck), and refusing purges the file's copy of the bytes; the blob is then the only copy, so it is never let go. The document stays counted.

  The body is saved only when a node was rewritten. Saving drops the blob from the body's `embeds`, and Active Storage purges it, which is why that waits until the stored file is `ready` and holds the cleaned bytes. When a pass ends and any body was left waiting, the job enqueues itself from the first body after `PASS_WAIT` (5 minutes): long enough for the `stored_files` worker to clean that pass's files, and well inside `StoredFile::STUCK_AFTER` (30 minutes), after which the hourly sweep fails a file still processing as stuck. A failed file never leaves a body waiting, and neither does a document whose save raised, so the passes stop once every file is ready or failed.
- **One document, one transaction.** Each document's re-homes, rewrites and save commit together, or none of them does. That transaction is the lock `rehome_blob!` relies on (see Races, above): two runs over one document cannot make two files. It also means the blob's download and the copy into the new file's `upload` happen inside it, holding SQLite's write lock for that document; other writers wait, up to the 5-second busy timeout, behind a document with large PDFs.
- **Refusals and failures.** A blob `rehome_blob!` refuses (`NotRehomable`) keeps its node as it was, while the document's other nodes are still re-homed; that document stays counted. Any other error rolls back that document's transaction, is sent to `Rails.error.report` with the `document_id`, and the job goes on to the next document.
- **Safe to run again.** A rewritten body no longer embeds the blob, so it leaves the count, and a later run does not read it; a body still waiting finds the file it already has. A run that dies part way loses only the document it was on, whose transaction rolls back; enqueue the job again and it starts over from the first body. Solid Queue keeps enqueued and scheduled jobs in the database, so a chain waiting between runs survives a deploy.
- **Not an edit.** The job saves the document's body and nothing else. A document's edits are logged and broadcast through its `Resource` (the `Trackable` and `Broadcastable` record the page shows), and the job never saves that, so no activity is logged, nobody is named, and the resource's `updated_at` stays as it was. Saving the body does move the `Document`'s own `updated_at` (Action Text touches its record); no page shows that time, and letting it move would keep a cache keyed on the document honest, since the HTML did change.
- **Watching it.** In a Rails console, `StoredFile.legacy_rows_remaining` counts the bodies still to do, `StoredFile.where(state: %w[waiting processing]).count` the files still being cleaned, and `StoredFile.where(state: "failed")` the files processing refused, whose nodes stay on their blobs. With only re-homable blobs that processing accepts, the count reaches 0 once the job, its re-enqueues and the cleaning finish. What stays counted afterwards is listed above, under `legacy_rows_remaining`.

**Not yet.** Nothing enqueues the job on its own yet: the migration that does, as a fork step, comes next, as does `Document#write` re-homing a legacy node on every save. Until then, run `StoredFile::RehomeJob.perform_later` by hand.

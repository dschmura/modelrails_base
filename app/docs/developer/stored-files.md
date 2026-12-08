---
title: Stored Files
description: Every uploaded file gets one record, with its original kept encrypted and bound to that record, and the holding record says who may see it
keywords: stored files upload original encrypted sealed aes gcm nonce key rotation active record encryption
---

# Stored Files

Stored files are being built: every uploaded file gets one record, with its original kept encrypted. This page grows as each part lands, and describes only what exists today.

## Sealed originals

`StoredFile::Original` (`app/models/stored_file/original.rb`) encrypts an original's bytes and decrypts them again. Nothing calls it yet; the parts that store and serve originals arrive in later changes.

- **Cipher.** AES-256-GCM. Each encryption uses a fresh random 12-byte nonce, and the sealed bytes are the nonce, then the 16-byte authentication tag, then the ciphertext.
- **Key.** Derived from the app's Active Record encryption primary key, using the label `stored file originals`. The derived key is separate from anything Active Record encrypts itself.
- **Bound to its record.** The stored file's id is authenticated along with the bytes, so an original opens only under the record it was sealed for. Opening it under another id, or after any byte changed, raises `StoredFile::Original::Unreadable`.
- **Rotation.** The newest primary key encrypts. Every key the app still holds is tried, newest first, to decrypt, so adding a new primary key keeps older originals readable. An original sealed under a key the app no longer holds cannot be read.
- **Configuration.** With no Active Record encryption primary key configured, sealing raises Active Record's own configuration error rather than falling back to anything.

## The record and who may see a file

Each uploaded file is one `StoredFile` row (the `stored_files` table). It is not workspace-scoped and not audited, because an avatar belongs to no workspace and its details must never reach the activity log.

- **Where it lives.** `workspace_id` is optional. `holder_type` and `holder_id` name the record holding the file, and are both set or both empty (a database check). `uploader_id` is required, and a user who uploaded a file cannot be deleted while it exists.
- **What it is.** `kind` is `image` or `pdf`. `state` is `waiting`, `processing`, `ready` or `failed`, and `failure` is a column for the refusal key. `revision` is an integer, zero to start.
- **What it keeps.** `details` (extracted metadata) and `description` are encrypted at rest. `shown_details` and `edits` are JSON. `width` and `height` are integer columns.
- **Its bytes.** Three attachments: `upload` (the raw upload), `file` (the cleaned copy) and `original` (the sealed original). No blob backs two stored files; a partial unique index on `active_storage_attachments` enforces it.

A model holding stored files includes `HoldsFiles`, which gives it `has_many :stored_files` (destroyed with it) and the seams a fork overrides. Each default asks the holder's own records, never `Current.workspace`.

- `stored_file_owner(stored_file)` is the uploader.
- `stored_file_visible_to?(user, stored_file)` is the owner alone, unless the holder answers otherwise.
- `stored_file_original_for?(user, stored_file)` is the owner alone.
- `stored_file_limits` is `{}`: a holder's own lower limits.

The four holders in the base:

- **`User`:** an avatar's original is visible to that user alone.
- **`Workspace`:** a logo file is visible to that workspace's current members. The original stays with its uploader.
- **`Project`:** a logo is visible to the members of the project's workspace, and to a client whose access reaches the project while its client area is on.
- **`Document`:** a figure is visible to a member of the document's project, or to a client of a project whose client area is on, when the document's resource is shown to clients.

An unclaimed file, with no holder yet, is visible to its uploader alone.

## Cleaning images

`StoredFile::Cleaning` (`app/models/stored_file/cleaning.rb`) turns an uploaded image into a clean copy. Nothing calls it yet; the part that stores uploads arrives in a later change.

- **Entry point.** `StoredFile::Cleaning.clean_image(io, filename:)` returns a `Cleaned` value (`bytes`, `content_type`, `extension`, `width`, `height`) or raises `StoredFile::Cleaning::Refused`, whose `reason` is `:not_allowed`, `:too_many_pixels` or `:not_cleaned`.
- **What the bytes are.** The type is sniffed from the bytes alone, and the name is never consulted. Anything outside `ApplicationRecord::IMAGE_CONTENT_TYPES` (PNG, JPEG, GIF, WebP, HEIC, HEIF, AVIF) is refused as `:not_allowed`, so a PDF named `.jpg` is refused.
- **Pixel cap first.** The width and height come from the header, and an image over 100 megapixels is refused as `:too_many_pixels` before anything decodes it. libvips has no decode-time pixel limit to set, so the header read is the ceiling. A PNG whose header understates its data is not a way round it: libvips decodes only the declared size and ignores the rest.
- **The clean.** Active Storage's configured transformer (`ActiveStorage.variant_transformer`) turns the image upright, converts it to sRGB, keeps the first frame only, fits it within 4096 pixels on the longest side and strips all metadata. The result is a PNG when the image has an alpha channel and a JPEG when it has none.
- **Nothing left behind.** The output is checked by reading segments, never pixels. A JPEG with an APP1 or APP13 segment fails, and so does a PNG with an `eXIf`, `tEXt`, `zTXt` or `iTXt` chunk, or an `iCCP` chunk that is not an sRGB profile. A failing output is refused as `:not_cleaned`, never stored.
- **Only a stripping transformer.** Under any processor other than libvips, `strip: true` does nothing, so the upload is refused as `:not_cleaned` rather than kept raw.
- **Limits.** The pixel cap and the longest side come from `config/stored_files.yml` through `StoredFiles.config`. The size limits live in the same file, but `clean_image` does not apply them: the caller checks size on the stored blob. Read one as `StoredFiles.config.image[:size]`, because `size` is also a Hash method.

## Details

`StoredFile::Details` (`app/models/stored_file/details.rb`) reads what a file says about itself. Nothing calls it yet; the part that stores uploads arrives in a later change.

- **Entry point.** `StoredFile::Details.extract(io, filename:)` returns a Hash keyed by `StoredFile::Details::FIELDS`: `taken_at`, `gps_latitude`, `gps_longitude`, `orientation`, `title`, `description`, `keywords`, `alt`, `author`, `copyright`, `location`, `event`, `width`, `height` and `filename`. A field the file lacks is left out.
- **Never kept.** Camera make and model, serial numbers (body or lens), owner names and every other tag outside those fields are never read into the result. The original file name is the one passed in, not read from the bytes.
- **Placeholders.** A description that is only a camera's placeholder (such as `OLYMPUS DIGITAL CAMERA` or `SONY DSC`) is dropped.
- **The date.** `taken_at` is the capture time as ISO 8601, with the file's UTC offset when it records one.
- **Only allowed types.** Bytes that exiftool does not identify as one of `StoredFile::UPLOAD_CONTENT_TYPES` record nothing.
- **Where it runs.** In the [Hot Cell](/docs/developer/hot-cell) when it is on, as the `stored_files.details.exiftool` operation, which takes no options and reads a fixed list of tags the cell owns (a spec keeps it equal to the app's). With the cell off it runs `exiftool` in the app process, killed after 10 seconds, with its warnings discarded.
- **When it can't.** If `exiftool` is not installed, fails, or the cell is unreachable, `extract` returns `{}` and never raises; a cell failure or an unexpected error is logged as a warning. A missing exiftool records nothing rather than failing an upload.
- **Encrypted, and hidden until shown.** A stored file's `details` are encrypted at rest. `shown_details_hash` holds only the fields its owner has chosen to show, and is `{}` until then. `show_detail!(field, by:)` and `hide_detail!(field, by:)` raise `StoredFile::NotOwner` unless `by` is the file's owner, and raise `ArgumentError` for a name that is not in `FIELDS`.

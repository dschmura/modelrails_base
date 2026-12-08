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

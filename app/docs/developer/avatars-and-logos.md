---
title: Avatars and Logos
description: A user's avatar and a workspace's logo — upload, crop, Gravatar, initials and color — through one picker, the Identity class in the code
keywords: avatar logo identity picker crop upload gravatar initials color hue oklch image cropper active storage
---

# Avatars and Logos

ModelRails uses one picker for both user avatars and workspace logos; in the code it is the `Identity` class (`app/lib/identity.rb`). The same UI pattern — source selection, image cropping, and color customization — applies to both.

## Architecture

The identity picker is a two-view component:

1. **Hub** — server-rendered via Turbo Frame (`<turbo-frame id="identity-picker-hub">`), shows source cards and color picker
2. **Crop view** — client-side Cropper.js interface for adjusting uploaded images

### Stimulus Controllers

| Controller | Responsibility |
|-----------|---------------|
| `identity-picker` | Orchestrates hub/crop switching, file upload, save |
| `image-cropper` | Zoom, pan, keyboard navigation, crop coordinates |

### Saving a change

`Identity#apply` saves once, so the attachments, source, colour and (for a workspace) name all land or none do. It assigns attachments rather than calling `attach` on the persisted model, which would save midway. Switching away from the upload source purges both attachments permanently, and only after that save succeeds. Blank values count as absent, except a workspace `name`: a submitted blank rename fails validation instead of being ignored.

The crop view saves with `fetch`, asking for JSON before a turbo stream. The save endpoints (`Settings::AvatarsController#update`, `WorkspacesController#update`) answer a refused save as JSON, `{ "error": "<reason>" }`, and everything else as a turbo stream. On a 422 the picker shows that reason in the dialog's own alert and announces it, and no toast is sent: the toast stack sits outside the modal dialog, and a second live region would announce the reason twice. Other failures keep the picker's general messages. Form submissions from the hub, which ask for a turbo stream, still get an error toast.

## User Avatars

**Sources:** upload, gravatar, initials

| Source | How it works |
|--------|-------------|
| **Upload** | User selects an image and crops it. The cropped `avatar` is kept as an attachment, and the original as the user's sealed stored file |
| **Gravatar** | The picture at gravatar.com for the hash of the email address. The picker offers it to everyone without asking gravatar.com, and draws no preview of it before it is saved, because the request itself hands over the hash. Saving it as the picture queues `CheckGravatarJob`, which records whether one exists in `has_gravatar`; initials show until one is found, and the picture shows on the next page load after that. An email change clears the answer at once, and the new address is checked only when Gravatar is the chosen picture. A check that gets no answer from Gravatar is tried five times in all and otherwise leaves the saved answer as it is. Someone who adds a picture at gravatar.com later, or whose check never got through, can save Gravatar again: while none was found, each save queues a new check, and the save action's rate limit (20 in 3 minutes) caps them. Once one was found, saving it again asks nothing. An operator can run `rails users:recheck_gravatars`, which checks again everyone who chose Gravatar and is marked as having none. |
| **Initials** | Two-letter initials from first and last name, rendered on a colored circle |

### Storage

- `avatar` is the cropped image everyone sees, drawn by the browser (under 5 MB).
- **It carries no details, however it arrives.** `CleansPictures` (`app/models/concerns/cleans_pictures.rb`) works as the picture is assigned, so a form, `avatar.attach` and `User.create` all go through it. A PNG, such as the cropper sends, keeps its pixels: only the chunks that draw it are copied into a new file (`StoredFile::Cleaning.drawn_png`), which drops text, EXIF and anything after the picture, and needs no image tool. Safari writes a little EXIF of its own into every crop. A PNG whose EXIF turns it or can't be read, one with a colour profile, a named colour space or an animation, one that is damaged or cut into more than 10,000 chunks, and any other type become a cleaned PNG or JPEG through `StoredFile::Cleaning.clean_image`, in the request: upright, a still, with no location, camera, author or original file name. What can't be cleaned, or has more pixels than `config/stored_files.yml` allows, is a validation error, and the earlier picture stays. `update_columns` and code that writes attachment rows itself skip this. A picture saved before this check is not cleaned by it ([Check older pictures](files-upgrading.md#check-older-pictures-before-you-rely-on-the-privacy-page)). In your own code, attach the file itself: `update(avatar: signed_id)` downloads and cleans the stored file inside the save's open transaction, where other writes wait for it.
- The full upload, kept for re-cropping, is a [stored file](files-images.md#avatar-originals) the user holds, encrypted before it's stored and cleaned like any image. Its crop coordinates are in the stored file's `edits["crop"]`.
- Users who uploaded before stored files still have an `avatar_original` attachment, with the crop in its blob's metadata, until `StoredFile::RehomeOriginalsJob` moves it onto a stored file the user holds and uploaded, keeping the crop. The attachment is purged only once that file is ready, and stays, served to nobody, if processing refuses it ([Avatar and logo originals from before stored files](files-upgrading.md#avatar-and-logo-originals-from-before-stored-files)). A new upload purges it too.

When switching away from the upload source, both attachments are purged to save storage, after the save succeeds: a failed save keeps both.

### Accepted Formats

PNG, JPEG, GIF, WebP in the picker's file chooser; the model validations (`ApplicationRecord::IMAGE_CONTENT_TYPES`) also accept HEIC, HEIF and AVIF. GIF uploads show a warning that the crop result will be a static frame. An original is checked by its bytes, not its name or declared type: a PDF or SVG is refused before anything is saved, and the earlier original stays.

This allowlist is also what keeps avatars and logos clear of the libvips loaders Active Storage blocks as of Rails 8.1.3.1 — all six still transform normally. See [Security](security.md) for what changed and which formats no longer generate variants.

## Workspace Logos

**Sources:** upload, initials

Same pattern as user avatars but without Gravatar. The cropped `logo` is an attachment everyone in the workspace sees, drawn by the browser (under 5 MB), and cleaned like an avatar if it arrives any other way. The full upload, kept for re-cropping, is a [stored file](files-images.md#workspace-logo-originals) the workspace holds, uploaded by the admin who saved it, with its crop in `edits["crop"]`. Workspaces that uploaded before stored files keep a `logo_original` attachment until `StoredFile::RehomeOriginalsJob` moves it onto a stored file the workspace holds, once that file is ready. Nobody recorded which admin uploaded it, so that file has no uploader and its original goes to nobody; members re-crop from its cleaned copy. A new upload purges it too.

- **One original.** A new upload by any admin replaces (destroys) the earlier original, whoever uploaded it.
- **No original until it is ready.** It's encrypted before it's stored, and no one can download it until the job has cleaned the file.
- **Who sees it.** Members see the cleaned copy, and no one does while the workspace is suspended or once it is deleted, the uploader included. The uploader alone gets the original, even after leaving the workspace, since those are their own bytes.
- **A failed original.** The admin gets no message. The logo they saved keeps showing, and re-cropping works from it.

## Color System

Both users and workspaces have a `primary_color` field — an integer hue value from 0 to 360.

### How Colors Are Applied

Colors use the OKLCH color space with CSS custom properties for CSP safety:

```html
<div style="--hue: 210" class="bg-hue-initials text-text-on-hue-initials">
  <!-- background-color: oklch(var(--hue-initials-l) var(--hue-initials-c) var(--hue)) -->
</div>
```

One utility class handles it, re-lit per theme by tokens in `app/assets/tailwind/tokens/_semantic.css`:

| Class | OKLCH Values | Purpose |
|-------|-------------|---------|
| `.bg-hue-initials` | Light: L=0.35, C=0.20; dark: L=0.80, C=0.10 | Initials circle background, paired with `text-text-on-hue-initials` (white in light, dark text in dark) |

### Why OKLCH?

OKLCH provides perceptually uniform color — a hue slider from 0 to 360 produces colors that look equally vibrant and have consistent contrast with the paired text. This means any hue value meets AAA contrast for `text-text-on-hue-initials` on the initials background, in either theme.

## Image Cropping

The crop interface uses Cropper.js v2 with:

- **1:1 aspect ratio** enforced (square crop for circular avatars)
- **Zoom slider** with percentage display
- **Keyboard navigation** — arrow keys move the crop area, +/- keys zoom
- **Dimension badge** showing the crop output size in pixels
- **Live preview** — a circular preview updates as you adjust

### Accessibility

- Crop area has `role="application"` with keyboard handlers
- Zoom slider is a native range input with an accessible name; it reports its own minimum and maximum, and speaks its value as the percentage shown beside it
- ARIA live regions announce crop readiness, reset, and zoom changes made with the +/- keys
- All interactive elements meet the 44px minimum touch target

## Re-Cropping

When a user re-opens the crop view for an existing upload, the uncropped image is loaded, not the previously cropped version. This prevents progressive quality degradation from re-cropping a JPEG multiple times. The picker asks `Identity#cropper_url` where to load it from:

- **A stored original, once ready:** its cleaned copy through the files route (`/files/:id`), never the original and never an Active Storage URL. A user's is served to that user alone. A workspace's is served to its members, so any admin can re-crop it; only the admin who uploaded it gets the original.
- **Otherwise**, while the newest stored original is `waiting` or `processing`, after it `failed`, or when there is none: the current avatar or logo, the one everyone sees. A note in the crop view says the crop starts from it, and that uploading the photo again offers more of it (`Identity#offers_original?` decides).

An `avatar_original` or `logo_original` attachment from before stored files is never loaded, by anyone. It is the raw upload, nobody recorded which admin uploaded a logo, and an Active Storage address opens for anyone who has it. Once the [re-homing job](files-upgrading.md#avatar-and-logo-originals-from-before-stored-files) has moved it and its file is `ready`, the cropper gets the cleaned copy from `/files/:id`.

## Removing an Image

The delete action (`DELETE /settings/avatar` or `DELETE /workspaces/:slug/logo`) purges both attachments, releases the stored original, and resets the source to "initials". This uses a standard `button_to` with `method: :delete` — no custom JavaScript fetch needed.

The picker takes the remove target as its own required local, `remove_url:`, separate from `form_url:`, which is where saves go. They are different resources: a workspace's logo saves through `workspaces#update`, so passing its `form_url` as the remove target would send **Remove photo** to `workspaces#destroy` and discard the whole workspace (#1402). A new caller names both.

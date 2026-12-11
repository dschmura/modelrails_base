### Added

- An image or PDF uploaded to a document becomes a stored file: cleaned of its metadata (a PDF of its scripts, actions and embedded files), its original sealed with encryption bound to its record, and readers served only the cleaned copy from `/files`.
- Documents take SVG images, checked strictly and drawn to a PNG; the SVG itself is never shown.
- Workspace admins can lower the largest image, SVG and PDF their documents take, or turn a kind off, under File limits in workspace settings.
- A file's uploader gets a details page, reached from a Details link only they see under their own ready image or PDF card, where they choose which of the file's details, each hidden until shown, anyone else sees, and write its description, with an SVG's own title and description offered as a suggestion; the description is the image's alt text when the writer gave none, and names a described PDF's download link.
- The editor says why a file was not added: a type it does not take, a kind the workspace turned off, or a size over the limit.
- Images and PDFs in documents from before stored files, and avatar and workspace logo originals, move onto stored files through up to two jobs that migrations enqueue on a fork's next deploy, each only when there is something to move; `StoredFile.legacy_rows_remaining` counts the documents left.

### Changed

- Every stored file is served with a sandbox Content-Security-Policy, `nosniff` and a neutral file name, and a PDF downloads as an attachment.
- The upload ceilings rise from 10 MB to 20 MB for images and 50 MB for PDFs, with 1 MB for SVGs, set in `config/stored_files.yml`, which a fork owns (`merge=ours`).
- The full upload behind an avatar or workspace logo is kept as a sealed stored file; the cropper loads its cleaned copy, and only its uploader can download the original.
- The global direct-upload route refuses every file, and a rich-text field without its own upload route shows no attach button; `DirectUploadsController`'s `ALLOWED_CONTENT_TYPES` and `MAX_BYTE_SIZE` constants are replaced by `RichTextUploadsController::CONTENT_TYPES` and `config/stored_files.yml`.
- A file pasted from another document in the workspace is copied into the new one with nothing shown, and an upload's file name is kept out of the request log; one from another workspace, or one the writer cannot see, is refused with a message.
- A document says a file is being prepared, then shows it without a reload once it is ready.
- An image a rich-text field embedded as a bare blob before stored files is served only as a metadata-stripped copy named `file.<ext>` through the representation redirect route; its raw blob routes and the stock proxy routes answer not found.
- With the Hot Cell on, stored files are cleaned, read and drawn in the cell (the app still reads the output's width and height with libvips); with it off, production logs a warning at boot, and the production image installs `exiftool` and `qpdf`.
- A document save copies at most 20 files from other documents, document saves are rate-limited to 30 per writer in 3 minutes, and uploads and copies share one budget of 20 new stored files per writer in 3 minutes, kept in the production cache store.
- A stored file counts as stuck 30 minutes after its processing starts, not after it is claimed, so a backlog on the processing queue delays files instead of failing them.

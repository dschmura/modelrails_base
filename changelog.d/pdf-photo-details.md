### Security

- Photos inside an uploaded PDF no longer tell other people where they were taken, when or with which camera, unless the photo is drawn straight into a page (an inline image). A PDF cleaned before this still does; with its original kept, `stored_file.reprocess!(by: stored_file.owner)` in a console cleans it again.
- A PDF is now refused when a photo in it is wrapped in LZW or RunLength, or unpacks to far more than it takes up in the PDF. Ordinary scans and photo books are well under the limits.

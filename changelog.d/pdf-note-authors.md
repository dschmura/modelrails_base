### Security

- Notes in an uploaded PDF no longer tell other people who wrote them or when. Some digital signatures kept their signer's name and date too, and no longer do. A PDF cleaned before this keeps both; with its original kept, `stored_file.reprocess!(by: stored_file.owner)` in a console cleans it again.

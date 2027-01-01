### Fixed

- Updating removes the names and notes of old invitations from the activity log. The rest of each entry stays. If you update straight from a version before v2027.01.01-7, the old server can still write one while the new one starts. To remove it, run this once after the deploy: `bin/kamal app exec "bin/rails db:migrate:redo:primary VERSION=20270101220000"`.

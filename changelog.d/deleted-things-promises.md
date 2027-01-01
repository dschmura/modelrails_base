### Changed

- If your own code calls `purgeable(time)`, `purge!(before: time)` or `while_purgeable(time)`, drop the argument: `purgeable`, `purge!` and `while_purgeable` now ask `DeletedRetention` themselves. If your model overrides `purge!(before:)`, take the argument out there too. `DeletedRetention.cutoff` is gone; use `Model.purgeable` to find what is due. A model that only includes `Purgeable` needs no change, and how long deleted things are kept stays the same.

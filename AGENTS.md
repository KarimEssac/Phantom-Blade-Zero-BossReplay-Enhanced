# BossReplay project rules

## Versioning

Keep the mod at **v4.3.6** until the user explicitly requests a version change. Bug fixes, feature changes, packaging, and release preparation do not authorize a version bump.

Keep the version in `Scripts/main.lua`, current release notes, and both public and local ZIP filenames and contents consistent. When the user explicitly requests a new version, update the pinned version in this rule too.

## Cutscene positioning rollback

The verified pre-change files are in `backups/before-cutscene-position/working-tree.zip`, alongside the original public and private v4.3.5 ZIPs. If asked to revert this experiment, restore only its changes from this snapshot. Preserve later unrelated edits, player options, records and saves. The prior working tree contained uncommitted changes.

# BossReplay project rules

## Versioning

Keep the mod at **v4.3.7** until the user explicitly requests a version change. Bug fixes, feature changes, packaging, and release preparation do not authorize a version bump.

Keep the version in `Scripts/main.lua`, current release notes, and both public and local ZIP filenames and contents consistent. When the user explicitly requests a new version, update the pinned version in this rule too.

## Patch notes for every conversation

Starting with v4.3.7, use [CHANGELOG.md](CHANGELOG.md) as the ongoing patch history. In every conversation, read the current section before editing the mod. Whenever you implement a bug fix, feature, balance adjustment, removal or other behavior change, update the current version's section in the same task before reporting completion. No reminder from the user is needed.

- Write one concise bullet per distinct change. Name the affected feature or encounter, explain what players will notice and mention any action they need to take. Label local-only changes clearly and keep them out of public release notes and ZIPs.
- Preserve entries from earlier conversations. Refine an existing bullet for follow-up work on the same change. Remove the empty-section placeholder with the first entry. Leave out unimplemented plans and investigations.
- Keep the newest version first and mark it unreleased until published. On release, record the release date and use the accumulated public entries for the release notes. When the user requests a new development version, add its section above the completed history and update the README link. Preserve earlier release archives.

## Cutscene positioning rollback

The verified pre-change files are in `backups/before-cutscene-position/working-tree.zip`, alongside the original public and private v4.3.5 ZIPs. If asked to revert this experiment, restore only its changes from this snapshot. Preserve later unrelated edits, player options, records and saves. The prior working tree contained uncommitted changes.

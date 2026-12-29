# Kobo Aura Frame

Picture-frame apps for the Kobo Aura (1st gen, N514). Each one is started from NickelMenu.

| Folder | What it shows | Notes |
|---|---|---|
| [`shanshui/`](shanshui/) | *Shan Shui Infinite* landscapes, generated on the device, and the older viewer for pre-rendered frames | [HANDOFF.md](shanshui/HANDOFF.md) |
| [`primitive/`](primitive/) | Photos redrawn one triangle at a time | [HANDOFF.md](primitive/HANDOFF.md) |

Each folder is a self-contained project: its `.adds/`, `src/` and `tools/` work as described in its notes,
with paths relative to that folder.

## History

The two projects were separate repositories. Their commits are unchanged here, so the hashes cited in the
notes are still valid. Each was then moved into its folder by one commit; use `git log --follow <file>` to
see a file's history from before the move.

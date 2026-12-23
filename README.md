
## Widget refresh rules (learned the hard way)

Ellipse Region widgets cache their built segments and rerun only
when a declared dependency changes. A widget that reads
asynchronously-arriving state must either:

- `watches` a Watched cell that bumps at the arrival site
  (icons via `iconVer` in tray/icons.storeEntry — the single
  choke point for texture stores; weather via `wxVer`; sway
  workspaces via `ipcVer`; tray items via `trayVer`; buttons
  config via `btnVer`), or
- poll on an island timer (`island(id, every(...))`), like the
  status blocks (clock 1s wall, cpu/mem/volume/media 1s, temp/
  network 2s, gpu 5s, date 60s).

Reading plain AppState fields from a cached widget without a
watch/timer replays stale segments forever (the `?` icon bug:
texture arrived, widget never reran). Loop-built widgets need
explicit IDs from stable keys, never occurrence auto-ids.

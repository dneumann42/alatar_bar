
# alatar_bar

Sway bar built on [Ellipse](https://github.com/dneumann42/ellipse):
workspace pills, status blocks (clock, CPU/mem, volume, media,
weather, tray), file-based + SNI tray applets, configurable
buttons, and the Settings and Menu dialogs. Wallust palette only.

## Build

Sibling-checkout workspace — ellipse's
[DEPENDENCIES.md](https://github.com/dneumann42/ellipse/blob/v0.2.0/DEPENDENCIES.md)
pins every dependency and `tools/bootstrap-workspace.sh` clones
them at their pins:

    git clone https://github.com/dneumann42/ellipse ../ellipse  # @ v0.2.0
    git clone https://github.com/dneumann42/plugnim  ../plugnim  # @ v0.2.0
    nimble test     # headless unit tests + GPU paint test
    nimble run      # bin/alatar_bar
    nimble release  # bin/alatar-bar (dashed name)

Pinned in `alatar_bar.nimble`: ellipse v0.2.0, plugnim v0.2.0,
tinydbus >= 0.5.2 (tray D-Bus/SNI). `config.nims` wires sibling
checkouts by path (`ELLIPSE_DIR` overrides) and adds the patched
SDL runtime from `../ellipse/bin` to the rpath (`nimble sdlRuntime`
copies the `libSDL3*.so*` here).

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

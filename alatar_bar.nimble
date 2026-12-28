# Package

version       = "0.1.0"
author        = "dneumann"
description   = "Alatar bar: sway bar (workspace pills, status blocks, tray applets, buttons) plus Settings and Menu dialogs, built on ellipse new widget UI. Wallust palette only."
license       = "MIT"
srcDir        = "src"
binDir        = "bin"
bin           = @["alatar_bar"]

# Dependencies
requires "nim >= 2.4.4"
# Pinned Ellipse workspace dependencies (see ../ellipse/DEPENDENCIES.md):
#   ellipse v0.2.0  https://github.com/dneumann42/ellipse#v0.2.0
#   plugnim v0.2.0  https://github.com/dneumann42/plugnim#v0.2.0
# ellipse's own deps (sdl3, vmath, chroma, bumpy, kiwiberry,
# nifkit 415e5bd fork, vendored niftree) resolve transitively through
# ellipse. config.nims prefers sibling checkouts at these same pins.
requires "https://github.com/dneumann42/ellipse#v0.2.0"
requires "https://github.com/dneumann42/plugnim#v0.2.0"
# System tray uses D-Bus NameOwnerChanged via tinydbus (tray/vendor adds
# the validation layer beside it in config.nims).
requires "tinydbus >= 0.5.2"
# ellipse is wired in by config.nims from the sibling checkout
# (../ellipse-alatar-bar-protocols preferred, else ../ellipse;
# ELLIPSE_DIR overrides).

task sdlRuntime, "Copy patched SDL runtime libs from ../ellipse-alatar-bar-protocols/bin into bin/":
  exec "cp -P ../ellipse-alatar-bar-protocols/bin/libSDL3*.so* bin/"

task release, "Build bin/alatar-bar (release, dashed output name)":
  exec "nim c -d:release -o:bin/alatar-bar src/alatar_bar.nim"

task test, "Run headless unit tests (theme/buttons/collectors/ipc parsers)":
  exec "nim c -r -o:bin/testAlatarBar tests/testAlatarBar.nim"

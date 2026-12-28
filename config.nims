# Pinned workspace deps: ellipse v0.2.0 (../ellipse), plugnim v0.2.0
# (../plugnim), nifkit 415e5bd (../nifkit), niftree vendored in ellipse.
# Bootstrap siblings: ../ellipse/tools/bootstrap-workspace.sh (DEPENDENCIES.md).
# alatar-bar config: build against the sibling ellipse checkout
# (Workspace2 layout). ELLIPSE_DIR overrides; default prefers the
# alatar-bar-protocols worktree (carries the Wayland protocol ports
# this project needs) and falls back to ../ellipse.
import std/os

when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"

when defined(linux):
  # bundled patched SDL runtime (bin/libSDL3*.so*, see nimble
  # sdlRuntime task) wins over the system SDL via $ORIGIN
  switch("passL", "-Wl,--disable-new-dtags,-rpath,'$ORIGIN'")

switch("threads", "on")
switch("define", "tinydbus.disableValidation")
switch("path", thisDir() / "src" / "alatarbar" / "tray" / "vendor")

let ellipseEnv = getEnv("ELLIPSE_DIR")
let worktreeEllipse = thisDir() & "/../ellipse-alatar-bar-protocols"
let siblingEllipse = thisDir() & "/../ellipse"
let ellipseRoot =
  if ellipseEnv.len > 0: ellipseEnv
  elif dirExists(worktreeEllipse & "/src"): worktreeEllipse
  else: siblingEllipse

when dirExists(thisDir() & "/../ellipse-alatar-bar-protocols/src"):
  when withDir(thisDir(), system.fileExists("../ellipse-alatar-bar-protocols/nimble.paths")):
    include "../ellipse-alatar-bar-protocols/nimble.paths"
elif dirExists(thisDir() & "/../ellipse/src"):
  when withDir(thisDir(), system.fileExists("../ellipse/nimble.paths")):
    include "../ellipse/nimble.paths"

let localNifkit = ellipseRoot & "/../nifkit/src"
if dirExists(localNifkit):
  switch("path", localNifkit)
let localNiftree = ellipseRoot & "/../niftree/src"
if dirExists(localNiftree):
  switch("path", localNiftree)
else:
  switch("path", ellipseRoot & "/third_party/niftree/src")
let localPlugnim = ellipseRoot & "/../plugnim/src"
if dirExists(localPlugnim):
  switch("path", localPlugnim)
switch("path", ellipseRoot & "/src")
switch("path", thisDir() & "/src")

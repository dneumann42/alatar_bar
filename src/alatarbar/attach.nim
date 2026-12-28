## Dialog attachment geometry, ported from nomicon
## attachment.nim: with --attach OUTPUT SIDE INSET OUTPUT_WIDTH
## the dialog becomes a top-layer surface anchored under its bar
## button; without it, a plain window (sway floats/centers it via
## window-rules). Also owns the single-instance focus check.

import std/[os, strutils]
import ellipse/platform/layershell
import ./util

const
  SDL_XdgToplevelProp = "SDL.window.wayland.xdg_toplevel"

type
  AttachInfo* = object
    attached*: bool
    output*: string
    side*: string
    inset*: int
    outputWidth*: int

proc parseAttach*(args: seq[string]): AttachInfo =
  ## args after the mode word; --attach consumes 5 argv entries
  ## total in the old contract (the bar appends them).
  var i = 0
  while i < args.len:
    if args[i] == "--attach" and i + 4 < args.len:
      result.attached = true
      result.output = args[i + 1]
      result.side = args[i + 2]
      result.inset = (try: args[i + 3].parseInt except ValueError: 0)
      result.outputWidth =
        (try: args[i + 4].parseInt except ValueError: 0)
      return
    inc i

proc dialogLayer*(title: string; width, height: int32;
                  att: AttachInfo): tuple[layer: LayerConfig, w: int32] =
  ## Layer config + possibly clamped width for an attached dialog.
  result.w = width
  if not att.attached: return
  let outW = max(1, att.outputWidth)
  let popupW = min(int(width), outW)
  let margin =
    if att.side == "left": outW - att.inset - popupW
    else: att.inset
  result.w = popupW.int32
  result.layer = LayerConfig(
    enabled: true, edge: Edge.Top, level: LayerLevel.Overlay,
    thickness: height, length: result.w, exclusive: 0,
    anchorEnd: true,
    marginEnd: int32(clamp(margin, 0, outW - popupW)),
    output: att.output, keyboard: KeyboardMode.OnDemand,
    namespace: title, transparent: false)
  ## opaque: SDL GPU/Vulkan cannot claim transparent windows;
  ## the dialog root paints the full panel colour edge-to-edge.

proc focusExistingDialog*(title: string): bool =
  ## Single-instance: if a window titled exactly this exists,
  ## focus it and report true (caller exits without opening).
  let tree = sh("swaymsg", "-t", "get_tree")
  if tree.contains("\"title\":\"" & title & "\"") or
     tree.contains("\"title\": \"" & title & "\""):
    discard sh("swaymsg",
      "[app_id=\"alatar-bar\" title=\"^" & title & "$\"] focus")
    discard sh("swaymsg",
      "[title=\"^" & title & "$\"] focus")
    return true
  false

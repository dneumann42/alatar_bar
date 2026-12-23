## Tray/button icon decoding: SNI pixmaps become Artist2D
## textures directly; theme-file icons (Steam/Spotify) decode
## through ImageMagick children (identify, then bgra:- bytes),
## same two-stage job chain as the old tray. Textures are created
## in tick/ensure on the update hook (never inside paint).
## Cache keyed by item key + source signature (pixmap bytes or
## theme file path), pruned when items disappear.

import std/[os, osproc, sets, streams, strutils, tables]
import chroma
import ellipse/drawing/artist2d
import ./sni
import ../util

type
  IconStage = enum jSize, jPixels

  IconJob = object
    p: Process
    stage: IconStage
    key, sig, path: string
    w, h: int32

  TrayIconEntry = object
    tex: Texture2D
    w, h: int32
    sig: string

  TrayIcons* = ref object
    onTexture*: proc () {.closure.}
    jobs: seq[IconJob]
    icons: Table[string, TrayIconEntry]
    inflight: Table[string, string] ## key -> sig being decoded

const
  iconMax* = 48
  iconSizeDirs = ["48x48", "32x32", "24x24", "22x22", "16x16", "scalable"]
  iconCatDirs = ["apps", "status", "panel", "actions", "devices"]
  iconThemeDirs2 = ["hicolor", "Adwaita"]

proc newTrayIcons*(): TrayIcons =
  TrayIcons(inflight: initTable[string, string]())

proc findIconFile*(name, themePath: string): string =
  if name.len == 0: return ""
  var dirs: seq[string] = @[]
  if themePath.len > 0: dirs.add themePath
  let home = getHomeDir()
  for th in iconThemeDirs2:
    dirs.add home / ".local/share/icons" / th
    dirs.add "/usr/share/icons/" & th
  for d in dirs:
    for ext in [".png", ".svg"]:
      let direct = d / (name & ext)
      if fileExists(direct): return direct
  for d in dirs:
    for sz in iconSizeDirs:
      for cat in iconCatDirs:
        for ext in [".png", ".svg"]:
          let cand = d / sz / cat / (name & ext)
          if fileExists(cand): return cand
  ""

func itemKey*(it: TrayItem): string = it.service & it.path

func pixmapSig*(it: TrayItem): string =
  if it.pixmaps.len == 0: ""
  else:
    let p = it.pixmaps[^1]
    $p.width & "x" & $p.height & ":" & $p.argb.len & ":" &
      $p.argb[0] & ":" & $p.argb[^1]

proc cacheSig*(it: TrayItem): string =
  ## Identity of the current icon source: pixmap bytes, or the
  ## theme file on disk (repoint busts the cache).
  if it.pixmaps.len > 0: "px:" & it.pixmapSig
  else:
    let f = findIconFile(it.iconName, it.iconThemePath)
    if f.len > 0: "file:" & f else: ""

proc argbToTexture(artist: Artist2D; argb: seq[uint32];
                   w, h: int32): Texture2D =
  if w <= 0 or h <= 0 or argb.len < int(w) * int(h): return nil
  var px = newSeq[uint8](int(w) * int(h) * 4)
  for i in 0 ..< int(w) * int(h):
    let a = argb[i]
    px[i * 4 + 0] = uint8((a shr 16) and 0xFF)
    px[i * 4 + 1] = uint8((a shr 8) and 0xFF)
    px[i * 4 + 2] = uint8(a and 0xFF)
    px[i * 4 + 3] = uint8((a shr 24) and 0xFF)
  artist.createTexture(int(w), int(h), px, Linear)

proc bgraToTexture(artist: Artist2D; bytes: string;
                   w, h: int32): Texture2D =
  ## magick bgra:- bytes are B,G,R,A per pixel; Texture2D wants
  ## R,G,B,A uint8 rows.
  let n = int(w) * int(h)
  if n <= 0 or bytes.len < n * 4: return nil
  var px = newSeq[uint8](n * 4)
  for i in 0 ..< n:
    let o = i * 4
    px[o + 0] = uint8(bytes[o + 2])
    px[o + 1] = uint8(bytes[o + 1])
    px[o + 2] = uint8(bytes[o + 0])
    px[o + 3] = uint8(bytes[o + 3])
  artist.createTexture(int(w), int(h), px, Linear)

proc iconDbg(msg: string) =
  if getEnv("ELLIPSE_ICON_DEBUG").len > 0:
    try:
      var f = open("/tmp/opencode/icon-jobs-" &
        $getCurrentProcessId() & ".log", fmAppend)
      f.writeLine(msg)
      f.close()
    except CatchableError:
      discard

proc startJob(ti: TrayIcons; key, sig, path: string) =
  for j in ti.jobs:
    if j.key == key and j.sig == sig: return
  if ti.inflight.hasKey(key) and ti.inflight[key] == sig: return
  let exe = findExe("magick")
  iconDbg("startJob key=" & key & " exe=" & exe)
  if exe.len == 0:
    iconDbg("magick NOT FOUND on PATH")
    return
  var j = IconJob(stage: jSize, key: key, sig: sig, path: path)
  try:
    j.p = startProcess(exe,
      args = ["identify", "-format", "%w %h", path],
      options = {poUsePath})
  except CatchableError:
    return
  ti.jobs.add j
  ti.inflight[key] = sig
  iconDbg("identify started path=" & path)

proc dropEntry(ti: TrayIcons; key: string; artist: Artist2D) =
  if ti.icons.hasKey(key):
    let e = ti.icons[key]
    if e.tex != nil:
      artist.destroyTexture(e.tex)
    ti.icons.del(key)
  ti.inflight.del(key)

proc storeEntry*(ti: TrayIcons; key: string; entry: TrayIconEntry) =
  ## Single choke point for texture stores: every new texture
  ## bumps iconVer so watching widgets (FileButtonIcon/TraySlot)
  ## rerun instead of replaying their cached fallback segment.
  ti.icons[key] = entry
  if ti.onTexture != nil: ti.onTexture()

proc finishJob(ti: TrayIcons; artist: Artist2D; j: IconJob) =
  let bytes = (try: j.p.outputStream.readAll() except CatchableError: "")
  iconDbg("pixels done bytes=" & $bytes.len & " w=" & $j.w & " h=" & $j.h)
  let tex = bgraToTexture(artist, bytes, j.w, j.h)
  if tex != nil:
    ti.dropEntry(j.key, artist)
    ti.storeEntry(j.key, TrayIconEntry(tex: tex, w: j.w, h: j.h, sig: j.sig))
  ti.inflight.del(j.key)

proc tick*(ti: TrayIcons; artist: Artist2D) =
  ## Poll magick jobs; create textures for finished ones.
  var i = 0
  while i < ti.jobs.len:
    var j = ti.jobs[i]
    if j.p == nil or j.p.peekExitCode() >= 0:
      if j.p != nil:
        if j.stage == jSize:
          let dims = (try: j.p.outputStream.readAll() except CatchableError: "").strip().splitWhitespace()
          iconDbg("identify done dims=" & $dims & " exit=" & $j.p.peekExitCode())
          j.p.close()
          if dims.len >= 2 and dims[0].isUnsignedInt and dims[1].isUnsignedInt:
            var w = dims[0].parseInt
            var h = dims[1].parseInt
            if max(w, h) > iconMax:
              let sc = float(iconMax) / float(max(w, h))
              w = max(1, int(float(w) * sc))
              h = max(1, int(float(h) * sc))
            j.w = w.int32
            j.h = h.int32
            var args = @["magick", j.path, "-depth", "8"]
            if max(w, h) < iconMax or dims[0].parseInt > iconMax or
               dims[1].parseInt > iconMax:
              args.add @["-resize", $w & "x" & $h]
            args.add "bgra:-"
            try:
              j.p = startProcess(findExe("magick"), args = args[1 .. ^1],
                options = {poUsePath})
              j.stage = jPixels
              ti.jobs[i] = j
              inc i
              continue
            except CatchableError:
              discard
          ti.inflight.del(j.key)
          ti.jobs.del(i)
          continue
        else:
          finishJob(ti, artist, j)
          j.p.close()
      else:
        ti.inflight.del(j.key)
      ti.jobs.del(i)
      continue
    inc i

proc entry*(ti: TrayIcons; key: string): tuple[tex: Texture2D, w, h: int32] =
  if ti.icons.hasKey(key):
    let e = ti.icons[key]
    (e.tex, e.w, e.h)
  else:
    var empty: TrayIconEntry
    (empty.tex, 0'i32, 0'i32)

proc ensureItem*(ti: TrayIcons; artist: Artist2D; it: TrayItem) =
  ## Queue/create the icon for an item (pixmaps synchronously,
  ## theme files through the magick job chain).
  let key = it.itemKey
  let sig = it.cacheSig
  if sig.len == 0: return
  if ti.icons.hasKey(key) and ti.icons[key].sig == sig: return
  if ti.inflight.getOrDefault(key) == sig: return
  ti.dropEntry(key, artist)
  # NOTE: do not set inflight[key] here — startJob owns it and
  # early-returns when inflight[key] already equals sig, which
  # wedged every file-based tray icon at the letter fallback
  if it.pixmaps.len > 0:
    let p = it.pixmaps[^1]
    let tex = argbToTexture(artist, p.argb, p.width, p.height)
    if tex != nil:
      ti.storeEntry(key, TrayIconEntry(tex: tex, w: p.width, h: p.height,
                                       sig: sig))
    ti.inflight.del(key)
    return
  let file = findIconFile(it.iconName, it.iconThemePath)
  if file.len > 0:
    ti.startJob(key, sig, file)

proc ensureFile*(ti: TrayIcons; artist: Artist2D; path: string) =
  iconDbg("ensureFile path=" & path & " exists=" & $fileExists(path) & " cached=" & $ti.icons.hasKey("file:" & path))
  ## Button icon file (beside buttons.toml): same job chain.
  if path.len == 0 or not fileExists(path): return
  let key = "file:" & path
  if ti.icons.hasKey(key): return
  ti.startJob(key, "", path)

proc prune*(ti: TrayIcons; artist: Artist2D; alive: HashSet[string]) =
  var gone: seq[string]
  for k in ti.icons.keys:
    # file-icon entries (button icons) are not tray items: their
    # lifecycle is ensureFile's, never prune them here
    if k.startsWith("file:"): continue
    if k notin alive: gone.add k
  for k in gone: ti.dropEntry(k, artist)

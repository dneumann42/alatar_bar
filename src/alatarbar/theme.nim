## Wallust theme handling for alatar-bar, mapped onto ellipse
## WidgetTheme. This is the ONLY theme source: no built-in palettes,
## no chrome, no per-app custom themes (the old desktoptheme /
## desktopchrome / nomicon gothic theme are gone). The selected
## wallust variant palette (salience/ansi/kmeans, staged by
## sway/scripts/wallust-variants.sh under ~/.cache/wallust/variants/)
## is parsed from the same bar-theme.conf the sway bar used; the
## canonical ~/.cache/wallust/bar-theme.conf is the fallback.
## Light mode (system prefer-light) applies the old light-wallust
## contrast transforms: surfaces rise toward paper, ink sinks.

import std/[math, os, osproc, strutils]
import chroma
import ellipse/ui/widgets/context

const
  wallustVariantIds* = ["salience", "ansi", "kmeans"]
  wallustVariantNames* = ["Salience", "ANSI", "K-Means"]

proc configDir(): string =
  getEnv("XDG_CONFIG_HOME", getHomeDir() / ".config") / "alatar"

proc readOptional(path: string): string =
  try: readFile(path) except CatchableError: ""

proc wallustVariant*(): string =
  ## Persisted variant id (~/.config/alatar/wallust-variant);
  ## missing/unknown means the canonical salience palette.
  let name = readOptional(configDir() / "wallust-variant").strip.toLowerAscii
  if name in wallustVariantIds: name else: wallustVariantIds[0]

proc wallustVariantIndex*(): int =
  let v = wallustVariant()
  for i, id in wallustVariantIds:
    if id == v: return i
  0

proc selectWallustVariant*(variant: string) =
  let name = variant.strip.toLowerAscii
  if name notin wallustVariantIds:
    raise newException(ValueError, "Unknown wallust variant: " & variant)
  createDir(configDir())
  writeFile(configDir() / "wallust-variant", name & "\n")

func validHex(value: string): bool =
  let hex = value.strip.strip(chars = {'#'}, trailing = false)
  hex.len in [3, 6, 8] and hex.allCharsInSet(HexDigits)

func hexColor*(value: string): Color =
  if not validHex(value): return
  let hex = value.strip.strip(chars = {'#'}, trailing = false)
  if hex.len == 3:
    return color(float32(parseHexInt(repeat(hex[0], 2))) / 255,
                 float32(parseHexInt(repeat(hex[1], 2))) / 255,
                 float32(parseHexInt(repeat(hex[2], 2))) / 255)
  color(float32(parseHexInt(hex[0 .. 1])) / 255,
        float32(parseHexInt(hex[2 .. 3])) / 255,
        float32(parseHexInt(hex[4 .. 5])) / 255,
        if hex.len == 8: float32(parseHexInt(hex[6 .. 7])) / 255 else: 1'f32)

func mix(a, b: Color; t: float32): Color =
  color(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t,
        a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t)

func luminance(c: Color): float32 =
  func lin(x: float32): float32 =
    if x <= 0.04045: x / 12.92 else: pow((x + 0.055) / 1.055, 2.4)
  0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)

func contrastingInk*(face: Color): Color =
  ## Black or white ink with at least ~4.5:1 on face when possible.
  let bg = luminance(face)
  let onBlack = (bg + 0.05) / 0.05
  let onWhite = 1.05 / (bg + 0.05)
  if onBlack >= 4.5 or onBlack >= onWhite: color(0, 0, 0)
  else: color(1, 1, 1)

proc wallustFile(): string =
  let cache = getEnv("XDG_CACHE_HOME", getHomeDir() / ".cache")
  let variantRel = "wallust" / "variants" / wallustVariant() / "bar-theme.conf"
  let plainRel = "wallust" / "bar-theme.conf"
  for cand in [cache / variantRel, getHomeDir() / ".cache" / variantRel,
               cache / plainRel, getHomeDir() / ".cache" / plainRel]:
    if fileExists(cand): return cand
  ""

type WallustVars* = object
  bg*, surface*, text*, muted*, accent*, accent2*, inactive*, urgent*: Color
  haveBg*, haveSurface*, haveText*, haveMuted*, haveAccent*, haveAccent2*,
    haveInactive*, haveUrgent*: bool

proc parseWallustVars*(contents: string): WallustVars =
  for raw in contents.splitLines:
    let parts = raw.splitWhitespace()
    if parts.len != 3 or parts[0] != "set": continue
    if not validHex(parts[2]): continue
    let value = hexColor(parts[2])
    case parts[1]
    of "$bar_bg": result.bg = value; result.haveBg = true
    of "$surface": result.surface = value; result.haveSurface = true
    of "$text": result.text = value; result.haveText = true
    of "$muted": result.muted = value; result.haveMuted = true
    of "$accent": result.accent = value; result.haveAccent = true
    of "$accent2": result.accent2 = value; result.haveAccent2 = true
    of "$inactive": result.inactive = value; result.haveInactive = true
    of "$urgent": result.urgent = value; result.haveUrgent = true
    else: discard

var
  cachedContents: string
  cachedPath: string

proc wallustVars(): WallustVars =
  ## Re-reads the variant file when its text changes (a wallpaper
  ## switch repaints a running bar on its next refresh tick).
  let path = wallustFile()
  let contents = if path.len > 0: readOptional(path) else: ""
  if path != cachedPath or contents != cachedContents:
    cachedPath = path
    cachedContents = contents
  parseWallustVars(cachedContents)

proc wallustTheme*(light: bool): WidgetTheme =
  ## The ellipse theme for the current wallust palette. Missing
  ## slots fall back to ellipse darkWidgets() so a fresh install
  ## (no bar-theme.conf yet) still paints sanely.
  result = darkWidgets()
  result.syntax = darkWidgets().syntax
  let v = wallustVars()
  let paper = hexColor("#e0ded6")
  let ink = hexColor("#181718")
  if v.haveUrgent and not light: result.danger = v.urgent
  if light:
    if v.haveSurface: result.panel = mix(paper, v.surface, 0.16)
    if v.haveText: result.text = mix(ink, v.text, 0.06)
    if v.haveMuted: result.muted = mix(ink, v.muted, 0.25)
    if v.haveAccent:
      result.background = mix(paper, v.accent, 0.13)
      result.accent = mix(ink, v.accent, 0.37)
    if v.haveInactive: result.border = mix(paper, v.inactive, 0.43)
  else:
    if v.haveBg:
      result.background = v.bg
      result.panel = v.bg
    if v.haveSurface: result.panel = v.surface
    if v.haveText: result.text = v.text
    if v.haveMuted: result.muted = v.muted
    if v.haveAccent: result.accent = v.accent
    if v.haveInactive: result.border = v.inactive
  if v.haveAccent2:
    result.field = mix(result.panel, v.accent2, if light: 0.18 else: 0.12)
  elif v.haveInactive:
    result.field = mix(result.panel, result.border, 0.35)
  result.onAccent = contrastingInk(result.accent)

# --- dark/light preference (old desktopmode, via gsettings) -------------------

proc isLightSystem*(): bool =
  ## GNOME color-scheme probe matching what setDarkMode writes;
  ## unknown/missing means dark (wallust palettes are dark-first).
  let (outp, code) = execCmdEx(
    "gsettings get org.gnome.desktop.interface color-scheme")
  if code != 0: return false
  outp.strip.contains("prefer-light")

proc systemDark*(): bool =
  not isLightSystem()

proc setDarkMode*(dark: bool) =
  ## Write the shared GNOME color scheme (old appearance.nim).
  when defined(linux):
    let value = if dark: "prefer-dark" else: "prefer-light"
    let (output, code) = execCmdEx(
      "gsettings set org.gnome.desktop.interface color-scheme " & value)
    if code != 0:
      raise newException(IOError,
        "Could not set the desktop color scheme: " & output.strip())
  else:
    raise newException(IOError,
      "Setting desktop appearance is unavailable on this platform")

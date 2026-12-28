## Bar buttons config: the same statusbar/buttons.toml the old
## bars read (live-reloaded by the bar view). Subset TOML parser
## ported from _apps/bar/buttons.nim; colors/font keys are parsed
## and ignored now -- wallust owns the palette and ellipse owns
## the type design. Glyph buttons carry a Nerd Font codepoint;
## faGlyphIcon maps the Font Awesome codepoints this setup uses
## onto vendored Lucide icons (new ellipse design language).

import std/[os, strutils, unicode]
import ellipse/ui/widgets/icons
import ./util

type
  BarButton* = ref object
    side*: string      ## "left" | "right"
    icon*: string      ## resolved file path ("" if none)
    id*, glyph*, command*, attachCommand*: string

  ButtonsCfg* = object
    buttonWidth*: int
    iconHeight*: int
    items*: seq[BarButton]

func decodeUnicodeEsc(s: string): string =
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    if s[i] == '\\' and i + 1 < s.len:
      case s[i + 1]
      of 'n': result.add '\n'; inc i, 2
      of 't': result.add '\t'; inc i, 2
      of 'r': result.add '\r'; inc i, 2
      of '"': result.add '"'; inc i, 2
      of '\\': result.add '\\'; inc i, 2
      of 'u', 'U':
        let digits = if s[i + 1] == 'u': 4 else: 8
        if i + 2 + digits <= s.len:
          try:
            let cp = parseHexInt(s[i + 2 ..< i + 2 + digits])
            var rs = newSeq[Rune](1)
            rs[0] = Rune(uint32(cp))
            result.add $rs
            inc i, 2 + digits
            continue
          except ValueError: discard
        result.add s[i]; inc i
      else:
        result.add s[i]; inc i
    else:
      result.add s[i]; inc i

func unq(v: string): string =
  var val = v.strip
  if val.startsWith("'''") and val.endsWith("'''") and val.len >= 6:
    return val[3 ..< val.len - 3]
  if val.startsWith('"'):
    let close = val.find('"', 1)
    val = if close >= 0: val[1 ..< close] else: val
    return decodeUnicodeEsc(val)
  let hash = val.find('#')
  if hash >= 0: val = val[0 ..< hash].strip
  val

func parseIntSafe(v: string, def: int): int =
  try: parseInt(v) except ValueError: def

proc buttonsFile*(): string =
  getEnv("XDG_CONFIG_HOME", getHomeDir() / ".config") /
    "sway" / "statusbar" / "buttons.toml"

proc parseButtons*(text: string): ButtonsCfg =
  ## The TOML subset buttons.toml uses: bare key=value globals and
  ## [[button]] tables. Ints and quoted strings only.
  result.buttonWidth = 24
  result.iconHeight = 16
  var cur: BarButton = nil
  let dir = buttonsFile().parentDir
  for raw in text.splitLines:
    let line = raw.strip
    if line.len == 0 or line.startsWith('#'): continue
    if line == "[[button]]":
      cur = BarButton(side: "left")
      result.items.add cur
      continue
    let eq = line.find('=')
    if eq < 0: continue
    let key = line[0 ..< eq].strip
    let val = unq(line[eq + 1 ..^ 1])
    if cur != nil:
      case key
      of "id": cur.id = val
      of "side": cur.side = val
      of "icon":
        cur.icon = if not val.startsWith("/"): dir / val else: val
      of "glyph": cur.glyph = val
      of "command": cur.command = val
      of "attach_command": cur.attachCommand = val
      else: discard
    else:
      case key
      of "button_width": result.buttonWidth = parseIntSafe(val, 24)
      of "icon_height": result.iconHeight = parseIntSafe(val, 16)
      else: discard

proc rightWidth*(cfg: ButtonsCfg): int =
  ## Span of the right-side buttons: the margin a dropped tray
  ## menu keeps clear of them.
  var n = 0
  for b in cfg.items:
    if b.side == "right": inc n
  n * cfg.buttonWidth

proc readButtonsConfig*(): ButtonsCfg =
  ## Current buttons.toml, or defaults when missing/unreadable
  ## (a half-saved file must not blank the bar).
  let text = readOrEmpty(buttonsFile())
  if text.len == 0:
    result.buttonWidth = 24
    result.iconHeight = 16
  else:
    result = parseButtons(text)

func glyphCodepoint*(glyph: string): int =
  ## First rune's codepoint, -1 for empty/non-BMP text.
  for r in glyph.runes:
    return int(uint32(r))
  -1

func faGlyphIcon*(glyph: string): tuple[found: bool, icon: IconGlyph] =
  ## Font Awesome 5 solid codepoints used by this setup and the
  ## old statusbar palette, mapped to Lucide. found=false means
  ## the caller should render the raw glyph as text.
  case glyphCodepoint(glyph)
  of 0xF013: (true, IconSettings)      ## gear -> settings/menu buttons
  of 0xF080: (true, IconChartBar)      ## bar-chart -> processes
  of 0xF120: (true, IconTerminal)
  of 0xF187: (true, IconArchive)       ## pamac packages
  of 0xF0E0: (true, IconMail)
  of 0xF02D: (true, IconBook)
  of 0xF26C: (true, IconTv)
  of 0xF011: (true, IconPower)
  of 0xF04B: (true, IconPlay)
  of 0xF04C: (true, IconPause)
  of 0xF04E: (true, IconSkipForward)
  of 0xF048: (true, IconSkipBack)
  of 0xF017: (true, IconClock)
  of 0xF073: (true, IconCalendar)
  of 0xF0C1: (true, IconCable)         ## link -> wired
  of 0xF1EB: (true, IconWifi)
  of 0xF127: (true, IconWifiOff)
  of 0xF4BC: (true, IconCpu)
  of 0xF2DB: (true, IconMemoryStick)
  of 0xF2C9: (true, IconThermometer)
  of 0xF06D: (true, IconGauge)         ## fire -> gpu temp/util
  of 0xF026: (true, IconVolumeX)
  of 0xF027: (true, IconVolume1)
  of 0xF028: (true, IconVolume2)
  else: (false, IconGlyph(0))

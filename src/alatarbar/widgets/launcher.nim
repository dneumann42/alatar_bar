## Configured launcher buttons (buttons.toml): one widget per
## button, grouped in Left/Right rows watching the config
## version. Icon-file buttons draw their decoded texture;
## glyph buttons map Font Awesome codepoints to Lucide.

import std/[hashes, strutils]
import chroma
import ellipse/ui/widgets
import ellipse/drawing/artist2d
import ../[appState, barActions, buttons]
import ../tray/icons as trayIconsMod
import ./common

widget FileButtonIcon(s: AppState, path: string, hit: var bool) -> WidgetNode
    {.category = "bar", Focusable, Interactive, Region.}:
  ## A buttons.toml icon-file button cell (operator icon).
  watches s.iconVer
  let key = "file:" & path
  let (tex, tw, th) = s.trayIcons.entry(key)
  let cell = 28'f32
  if activated(id): hit = true
  box(id, id = id, width = px(cell), height = px(cell), shrink = 0):
    if interaction.hovered: fill(theme.field, 6)
    if tex != nil:
      let sc = min(20'f32 / float32(max(1, tw)),
                   20'f32 / float32(max(1, th)))
      let w = float32(tw) * sc
      let h = float32(th) * sc
      let cmd = CustomDraw(
        signature: hash((key, tw, th)),
        paint: proc(artist: Artist2D; bounds: bumpy.Rect;
                    options: DrawOptions) =
          artist.draw(tex, bumpy.rect(bounds.x + (bounds.w - w) / 2,
                                      bounds.y + (bounds.h - h) / 2,
                                      w, h)))
      cmd
    else:
      textPaint("?", 13, theme.muted, insetArea(0, 0, 0, 0))

widget LauncherButton(s: AppState, btn: buttons.BarButton,
                      idx: int) -> WidgetNode
    {.category = "bar", Region.}:
  let id = barActions.buttonWidgetId(btn, idx)
  let isOpen = btn.id.len > 0 and s.openButtonKey == btn.id
  var node: WidgetNode
  var hit = false
  if btn.icon.len > 0:
    node = FileButtonIcon(id, s, btn.icon, hit)
  else:
    let (found, glyph) = buttons.faGlyphIcon(btn.glyph)
    if found:
      node = iconActionButton(id, glyph, hit, selected = isOpen)
    else:
      node = actionButton(id, btn.glyph, hit, selected = isOpen,
                          width = px(32))
  if hit:
    let b = widgetBounds(id)
    let (x, w) = if b.isSome: (b.get.x, b.get.w) else: (0'f32, 28'f32)
    s.activateButtonAt(btn, x, w)
  node

proc sideButtonWidth(s: AppState; side: string): float32 =
  ## Definite width of one side's button row (28px cells, 32px for
  ## raw-glyph text buttons, 2px gaps). The row is anonymous with
  ## this explicit width so its size re-measures when buttons.toml
  ## gains/loses buttons (an id would cache a stale placeholder).
  var first = true
  for btn in s.btnCfg.items:
    if btn.side != side: continue
    if not first: result += 2
    first = false
    result += (if btn.icon.len > 0 or
                  buttons.faGlyphIcon(btn.glyph).found: 28'f32
               else: 32'f32)

widget LeftButtons(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  watches s.btnVer
  var kids: seq[WidgetNode]
  for i, btn in s.btnCfg.items:
    if btn.side == "left": kids.add LauncherButton(s, btn, i)
  if kids.len == 0:
    WidgetNode()
  else:
    Row(kids, gap = 2'px, align = AlignCenter,
        width = px(sideButtonWidth(s, "left")), height = px(28))

widget RightButtons(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  watches s.btnVer
  var kids: seq[WidgetNode]
  for i, btn in s.btnCfg.items:
    if btn.side == "right": kids.add LauncherButton(s, btn, i)
  if kids.len == 0:
    WidgetNode()
  else:
    Row(kids, gap = 2'px, align = AlignCenter,
        width = px(sideButtonWidth(s, "right")), height = px(28))

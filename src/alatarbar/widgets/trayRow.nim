## Tray applet row: one widget watching the SNI host version.
## Each slot is its own Interactive widget (texture, else letter
## tile); clicks record an intent the update hook acts on.

import std/[hashes, strutils]
import chroma
import ellipse/ui/widgets
import ellipse/drawing/artist2d
import ../appState
import ../tray/sni
import ../tray/icons as trayIconsMod

widget TraySlot(s: AppState, item: sni.TrayItem) -> WidgetNode
    {.category = "bar", Focusable, Interactive, Region.}:
  ## One tray applet cell: pixmap/theme texture, else letter tile.
  watches s.iconVer
  let key = trayIconsMod.itemKey(item)
  let (tex, tw, th) = s.trayIcons.entry(key)
  let active = s.openItemKey == key
  let hot = interaction.hovered
  let cell = 28'f32
  if activated(id):
    s.trayClickKey = key
  elif hot and input.pressedButton() == PointerButton.Right:
    # activated() is left-only; right click opens the item's menu
    # (other hosts: left = activate, right = context menu)
    s.trayRightKey = key
  box(id, id = id, width = px(cell), height = px(cell), shrink = 0):
    if active: fill(theme.accent, 6)
    elif hot: fill(theme.field, 6)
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
      let letter = (if item.id.len > 0: item.id[0] else: '?').toUpperAscii()
      textPaint($letter, 13, theme.text, insetArea(0, 0, 0, 0))

widget TrayRow(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  watches s.trayVer
  if not s.cfg.trayHost or s.host == nil:
    WidgetNode()
  else:
    let items = s.host.snapshot
    if items.len == 0:
      WidgetNode()
    else:
      var kids: seq[WidgetNode]
      for it in items:
        kids.add TraySlot(widgetId("bar/tray/" &
          trayIconsMod.itemKey(it)), s, it)
      # anonymous row (no id): an id would wrap the row in a cached
      # NoDeps region whose placeholder width goes stale when tray
      # items arrive after first paint (slots then paint under the
      # following siblings). Explicit size: 28px cells, 2px gaps.
      let tw = float32(items.len * 28 + (items.len - 1) * 2)
      Row(kids, gap = 2'px, align = AlignCenter, width = px(tw),
          height = px(28))

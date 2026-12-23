## Shared helpers for bar widgets: color roles, text runs, and
## the pressed-event button wrappers (gallery action() pattern).

import chroma
import ellipse/ui/widgets
import ../collectors

proc roleColor*(role: collectors.ColorRole; bold: bool): Color =
  let t = theme
  result = case role
  of crText: t.text
  of crMuted: t.muted
  of crAccent: t.accent
  of crAccent2: shade(t.accent, 0.82'f32)
  of crDanger: t.danger
  if bold and role == crText: result = t.text

proc textRun*(id: WidgetId; text: string;
              role: collectors.ColorRole; bold: bool): WidgetNode =
  ## One colored run at status text size, explicit id (occurrence
  ## auto-ids shift when blocks insert/remove and collide).
  let w = textWidth(text, 14'f32) + 2
  currentUi().build:
    box(id, id = id, width = px(w), height = px(24), shrink = 0):
      textPaint(text, 14, roleColor(role, bold), insetArea(0, 0, 0, 0))

proc actionButton*(id: WidgetId; label: string; fired: var bool;
                   selected = false; width = Length();
                   enabled = true): WidgetNode =
  var hit = false
  result = Button(id, label, selected = selected, width = width,
                  enabled = enabled):
    event Pressed:
      hit = true
  if hit: fired = true

proc iconActionButton*(id: WidgetId; glyph: IconGlyph; fired: var bool;
                       selected = false; enabled = true;
                       tipText = ""): WidgetNode =
  var hit = false
  result = IconButton(id, glyph, selected = selected, enabled = enabled):
    event Pressed:
      hit = true
  if tipText.len > 0: result = result.tip(tipText)
  if hit: fired = true

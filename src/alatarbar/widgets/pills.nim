## Workspace pills + binding-mode pill: one widget watching the
## IPC version (bumped by the update hook when sway reports
## workspace/mode changes). Wheel over the pills cycles
## workspaces with wrap (old bar.conf wrap_scroll).

import std/strutils
import chroma
import ellipse/ui/widgets
import ../[appState, swayipc]
import ../theme as barTheme
import ./common

widget UrgentPill(name: string, hit: var bool, w: float32) -> WidgetNode
    {.category = "bar", Focusable, Interactive, Region.}:
  if activated(id): hit = true
  box(id, id = id, width = px(w), height = px(28), shrink = 0):
    fill(theme.danger, 6)
    textPaint(name, 14, contrastingInk(theme.danger),
              insetArea(8, 0, 8, 0))

widget ModePill(name: string) -> WidgetNode {.category = "bar", Region.}:
  box(WidgetId(), width = px(textWidth(name, 14'f32) + 16),
      height = px(28), shrink = 0):
    fill(theme.field, 6)
    outline(theme.accent)
    textPaint(name, 14, theme.accent, insetArea(8, 0, 8, 0))

widget WorkspacePills(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  watches s.ipcVer
  var shown: seq[swayipc.Worksp]
  for w in s.ipc.workspaces:
    if w.output == s.cfg.output or w.output.len == 0 or w.urgent:
      shown.add w
  var kids: seq[WidgetNode]
  var totalW = 0'f32
  for w in shown:
    let pid = widgetId("bar/ws." & w.name)
    let pw = max(44'f32, textWidth(w.name, 14'f32) + 20)
    totalW += pw + 4
    if w.urgent:
      var hit = false
      kids.add UrgentPill(pid, w.name, hit, pw)
      if hit: s.ipc.runCommand("workspace \"" & w.name & "\"")
    else:
      var hit = false
      kids.add actionButton(pid, w.name, hit, selected = w.focused,
                            width = px(pw))
      if hit: s.ipc.runCommand("workspace \"" & w.name & "\"")
  if s.ipc.modeName.len > 0 and s.ipc.modeName != "default":
    totalW += textWidth(s.ipc.modeName, 14'f32) + 16 + 4
    kids.add ModePill(s.ipc.modeName)
  # wheel over pills cycles workspaces (wrap)
  let wheelY = input.wheel().y
  var pillsHot = false
  for w in shown:
    if hovered(widgetId("bar/ws." & w.name)): pillsHot = true
  if wheelY != 0 and shown.len > 1 and pillsHot:
    var idx = -1
    for i, w in shown:
      if w.focused: idx = i
    let dir = if wheelY > 0: -1 else: 1
    let next =
      if idx < 0: (if dir > 0: 0 else: shown.len - 1)
      else: (idx + dir + shown.len) mod shown.len
    s.ipc.runCommand("workspace \"" & shown[next].name & "\"")
  # anonymous row (no id) + explicit width: an id would wrap the
  # row in a cached NoDeps region whose placeholder width goes
  # stale when workspaces appear after first paint (the new pill
  # then paints under following siblings). Width is a definite
  # placeholder size for the parent solver.
  Row(kids, gap = 4'px,
      align = AlignCenter, width = px(max(0'f32, totalW - 4)))

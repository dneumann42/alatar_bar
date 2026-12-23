## Menu dialog (renamed from the Nomicon launcher) and the
## tray-applet dbusmenu dialog. Both are separate dialog windows
## (own processes spawned by the bar: "menu" attached under its
## button, "tray-menu" dropped from the clicked applet).

import std/[os, osproc, strutils]
import chroma
import ellipse/ui/widgets
import ./[appState, util]
import ./tray/[dbusd]
import ./tray/menu as trayMenuMod
import tinydbus

const
  menuW* = 280'f32
  menuRowH = 30'f32

proc actionButton(id: WidgetId; label: string; fired: var bool;
                  selected = false; width = Length();
                  enabled = true): WidgetNode =
  var hit = false
  result = Button(id, label, selected = selected, width = width,
                  enabled = enabled):
    event Pressed:
      hit = true
  if hit: fired = true

proc launchSystemdui(s: AppState) =
  let sibling = getAppDir() / "systemdui"
  let executable = if fileExists(sibling): sibling else: findExe("systemdui")
  if executable.len == 0:
    s.launchError = "Could not find the systemdui executable."
    s.bumpMenu()
    return
  try:
    let child = startProcess(executable, options = {poParentStreams})
    close(child)
    s.quitRequested = true
  except CatchableError as e:
    s.launchError = "Could not launch systemdui: " & e.msg
    s.bumpMenu()

proc runSessionCommand(s: AppState; cmd: string; args: seq[string]) =
  s.launchError = ""
  try:
    s.sessionProcess = startProcess(cmd, args = args,
      options = {poUsePath, poStdErrToStdOut})
    s.bumpMenu()
  except CatchableError as e:
    s.launchError = "Could not run " & cmd & ": " & e.msg
    s.bumpMenu()

widget VSpace8() -> WidgetNode {.category = "menu", Region.}:
  box(WidgetId(), width = px(8), height = px(8), shrink = 0):
    fill(theme.panel)

widget DangerText(text: string) -> WidgetNode {.category = "menu", Region.}:
  box(WidgetId(), width = px(textWidth(text, 13'f32) + 4),
      height = px(20), shrink = 0):
    textPaint(text, 13, theme.danger, insetArea(0, 0, 0, 0))

widget MenuApp(s: AppState) -> WidgetNode {.category = "menu", Region.}:
  watches s.menuVer
  if input.hasKey(Escape):
    s.quitRequested = true
  paint(widgetId("menu/root"), PaintRect(fill: theme.panel))
  var kids: seq[WidgetNode]
  kids.add Label("Menu", size = 22, height = 32)
  var sysHit = false
  kids.add actionButton(widgetId("menu/systemdui"), "systemdui", sysHit,
                        width = px(272))
  kids.add Label("Manage systemd units", size = 13, muted = true,
                 height = 20)
  if sysHit: s.launchSystemdui()
  if s.sessionProcess != nil:
    kids.add Label("Waiting for systemd…", size = 13, muted = true,
                   height = 20)
  elif s.launchError.len > 0:
    kids.add DangerText(s.launchError)
  kids.add VSpace8()
  var logoutHit, restartHit, powerHit = false
  let ready = s.sessionProcess == nil
  kids.add actionButton(widgetId("menu/logout"), "Logout", logoutHit,
                        width = px(272), enabled = ready)
  kids.add actionButton(widgetId("menu/restart"), "Restart", restartHit,
                        width = px(272), enabled = ready)
  kids.add actionButton(widgetId("menu/power"), "Shut Down", powerHit,
                        width = px(272), enabled = ready)
  if logoutHit and ready:
    s.runSessionCommand("loginctl",
      @["terminate-session", getEnv("XDG_SESSION_ID")])
  if restartHit and ready:
    s.runSessionCommand("systemctl", @["reboot"])
  if powerHit and ready:
    s.runSessionCommand("systemctl", @["poweroff"])
  column(kids, gap = 8'px,
         padding = Insets(left: 14'px, top: 12'px, right: 14'px,
                          bottom: 14'px))

widget SepLine() -> WidgetNode {.category = "menu", Region.}:
  box(WidgetId(), width = px(menuW - 16), height = px(1), shrink = 0):
    fill(theme.border)

func prefixOf(e: trayMenuMod.MenuEntry): string =
  if e.toggleType == "checkmark":
    (if e.toggleState == "on": "✓ " elif e.toggleState == "mixed": "– "
     else: "  ")
  elif e.toggleType == "radio":
    (if e.toggleState == "on": "● " else: "○ ")
  elif e.depth > 0: "  ".repeat(e.depth) else: ""

widget TrayMenuApp(s: AppState) -> WidgetNode {.category = "menu", Region.}:
  watches s.trayVer
  if input.hasKey(Escape):
    s.quitRequested = true
  paint(widgetId("traymenu/root"), PaintRect(fill: theme.panel))
  var rows = 0
  var kids: seq[WidgetNode]
  if s.fetching and s.entries.len == 0:
    kids.add Label("loading…", size = 14, muted = true, height = 26)
    rows = 1
  var picked: trayMenuMod.MenuEntry
  var havePick = false
  for e in s.entries:
    if not e.visible: continue
    inc rows
    if e.label.len == 0:
      kids.add SepLine()
    else:
      var hit = false
      kids.add actionButton(widgetId("traymenu/row" & $e.id),
                            prefixOf(e) & e.label, hit,
                            width = px(menuW - 16),
                            enabled = e.enabled and not s.fetching)
      if hit:
        picked = e
        havePick = true
  if havePick:
    trayMenuMod.activateItem(s.bus, s.cfg.menuService, s.cfg.menuPath, picked)
    s.quitRequested = true
  let h = (8'f32 + float32(rows) * menuRowH).int32
  if h != s.reqH and h > 0:
    s.reqH = h
    s.trayResizePending = true
  column(kids, gap = 2'px,
         padding = Insets(left: 8'px, top: 4'px, right: 8'px,
                          bottom: 4'px))

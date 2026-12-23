## Bar actions (non-widget): button activation, attached
## dialog spawning, tray applet activation/menus, color-mode
## toggle. Called from widget bodies and the update hook.

import std/[os, osproc, strutils]
import ellipse/ui/widgets
import tinydbus
import ./[appState, buttons]
import ./tray/[dbusd, sni]
import ./tray/icons as trayIconsMod
import ./theme as barTheme

proc spawnSh(s: AppState; cmd: string) =
  ## Detached sh -c (quick wrapper exits, real app lives on).
  try:
    let p = startProcess("sh",
      args = ["-c", cmd & " >/dev/null 2>&1 & disown"],
      options = {poUsePath})
    s.fired.add p
  except CatchableError:
    discard

proc closeChild*(s: AppState) =
  s.openItemKey = ""
  s.openButtonKey = ""
  if s.childRunning and s.child != nil:
    try: s.child.terminate()
    except CatchableError: discard
    s.fired.add s.child
    s.child = nil
    s.childRunning = false
  s.bumpTray()

proc spawnAttached(s: AppState; btn: buttons.BarButton; x, w: float32) =
  ## Attach a dialog under this button: spawn self with
  ## --attach OUTPUT SIDE INSET OUTPUT_WIDTH (old contract).
  let outW = int(visible.w)
  let inset = if btn.side == "left": max(0, int(x))
              else: max(0, outW - int(x + w))
  let args = @["sh", "-c", "exec " & btn.attachCommand & " \"$@\"",
               "bar-attachment", "--attach", s.cfg.output, btn.side,
               $inset, $outW]
  try:
    s.child = startProcess("sh", args = args[1 .. ^1],
                           options = {poUsePath})
    s.childRunning = s.child != nil
    if s.childRunning: s.openButtonKey = btn.id
  except CatchableError:
    s.child = nil
    s.childRunning = false

proc activateButtonAt*(s: AppState; btn: buttons.BarButton;
                       x, w: float32) =
  ## Run or attach-toggle a config button (click + IPC shortcut).
  if btn.attachCommand.len > 0:
    if s.openButtonKey == btn.id and btn.id.len > 0:
      s.closeChild()
      return
    s.closeChild()
    s.spawnAttached(btn, x, w)
  elif btn.command.len > 0:
    s.spawnSh(btn.command)

proc itemInset(s: AppState; item: sni.TrayItem): tuple[inset, outW: int32] =
  ## Distance from the output's right edge to this slot's right
  ## edge (for anchoring the tray-menu under the clicked applet).
  result = (-1'i32, 0'i32)
  if s.uiPtr == nil: return
  let b = s.uiPtr.gui.widgetBounds(
    widgetId("bar/tray/" & trayIconsMod.itemKey(item)))
  if b.isNone: return
  let vw = s.uiPtr.gui.runtime.layout.viewport.w
  result = (int32(vw - (b.get.x + b.get.w)), int32(vw))

proc openTrayMenu*(s: AppState; item: sni.TrayItem) =
  s.closeChild()
  s.openItemKey = item.itemKey
  var args = @[getAppFilename(), "tray-menu", item.service, item.menu]
  if item.uniqueName.len > 0: args.add item.uniqueName
  if s.cfg.output.len > 0: args.add @["--out", s.cfg.output]
  let (inset, outW) = s.itemInset(item)
  if inset >= 0: args.add @["--inset", $inset, "--outw", $outW]
  try:
    s.child = startProcess(args[0], args = args[1 .. ^1],
                           options = {poUsePath})
    s.childRunning = s.child != nil
    if not s.childRunning: s.openItemKey = ""
  except CatchableError:
    s.child = nil
    s.childRunning = false
  s.bumpTray()

proc activateOrMenu*(s: AppState; item: sni.TrayItem) =
  if s.openItemKey == item.itemKey:
    s.closeChild()
    return
  if item.isMenu:
    s.openTrayMenu(item)
    return
  var m = dbusd.methodCall(item.service, item.path,
                           "org.kde.StatusNotifierItem", "Activate")
  var bb = initBodyBuilder()
  bb.add 0'i32
  bb.add 0'i32
  m.setBody(bb)
  let want = item
  proc done(bus: dbusd.Bus; reply: Message) {.closure, gcsafe.} =
    # Record only; the update hook acts (gcsafe pump -> main thread).
    if reply.kind == Error and "UnknownMethod" in reply.errorName:
      s.pendingTrayKey = trayIconsMod.itemKey(want)
      s.pendingTrayOpen = true
    else:
      s.pendingTrayKey = trayIconsMod.itemKey(want)
      s.pendingTrayOpen = false
  s.bus.request(m, done)

proc contextOrMenu*(s: AppState; item: sni.TrayItem) =
  ## Right click (other hosts): show the item's dbusmenu; items
  ## without a menu path get the SNI ContextMenu call instead.
  if s.openItemKey == item.itemKey:
    s.closeChild()
    return
  if item.menu.len > 0:
    s.openTrayMenu(item)
    return
  if s.bus == nil: return
  var m = dbusd.methodCall(item.service, item.path,
                           "org.kde.StatusNotifierItem", "ContextMenu")
  var bb = initBodyBuilder()
  bb.add 0'i32
  bb.add 0'i32
  m.setBody(bb)
  proc done(bus: dbusd.Bus; reply: Message) {.closure, gcsafe.} =
    discard
  s.bus.request(m, done)

proc toggleColorMode*(s: AppState) =
  try:
    barTheme.setDarkMode(s.lightMode)
  except CatchableError as e:
    stderr.writeLine("alatar-bar: could not save color mode: " & e.msg)

proc buttonWidgetId*(btn: buttons.BarButton; idx: int): WidgetId =
  widgetId((if btn.side == "left": "bar/lbtn." else: "bar/rbtn.") & $idx)

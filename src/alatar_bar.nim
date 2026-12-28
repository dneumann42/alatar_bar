## alatar-bar: sway bar + Settings + Menu dialogs in one
## ellipse binary (see README.md). Modes:
##   alatar-bar [--output NAME] [--tray]   bar (one per output)
##   alatar-bar settings [--attach ...]    Settings dialog window
##   alatar-bar menu [--attach ...]        Menu dialog window
##   alatar-bar tray-menu SVC PATH [UNIQ]  applet dbusmenu dialog

import std/[monotimes, os, osproc, sets, streams, strutils, tables, times]
import ellipse/applications
import ellipse/streaming/serverPlugin
import ellipse/ui/widgets
import ellipse/platform/fdwatch
import ellipse/platform/wayland/protocols
import sdl3
import ./alatarbar/[appState, attach, barActions, buttons, collectors,
                    menuView, settingsActions, settingsState, settingsView,
                    swayipc, theme]
import ./alatarbar/widgets/barRoot
import ./alatarbar/tray/[dbusd, sni]
import ./alatarbar/tray/icons as trayIconsMod
import ./alatarbar/tray/menu as trayMenuMod
import tinydbus
import ./alatarbar/util

# --- settings loaders (thread per group, old nomicon pattern) -------------------

proc loadInitialSettings(arg: tuple[s: AppState,
                                group: SettingsGroup]) {.thread.} =
  arg.s.loadedSettings.send(
    (arg.group, settingsActions.loadSettings(arg.group)))

# --- per-mode init --------------------------------------------------------------

proc requestFrameOf(s: AppState) =
  if s.uiPtr != nil:
    s.uiPtr.gui.requestFrame()

proc watchIpc(s: AppState) =
  let f = s.ipc.fd()
  if f == s.ipcWatch: return
  if s.ipcWatch >= 0: fdwatch.unwatchFd(s.ipcWatch)
  if f >= 0:
    discard fdwatch.watchFd(f, proc() {.closure.} =
      if s.ipc != nil:
        discard s.ipc.poll()
        s.bumpIpc()
        s.requestFrameOf())
  s.ipcWatch = f

proc initBar(s: AppState) =
  s.ipc = swayipc.newIpc(s.cfg.output)
  collectors.primeCpu()
  collectors.wxChan.open()
  var tWx: Thread[void]
  createThread(tWx, collectors.wxWorker)
  s.btnCfg = buttons.readButtonsConfig()
  s.btnText = util.readOrEmpty(buttons.buttonsFile())
  s.trayIcons = trayIconsMod.newTrayIcons()
  s.trayIcons.onTexture = proc() {.closure.} =
    s.bumpIcon()
  discard s.ipc.poll()
  s.watchIpc()
  # first paint data
  s.blocks = collectors.assembleBlocks("", wxCloud, false)
  if s.cfg.trayHost:
    try:
      s.bus = dbusd.newBus()
      s.host = sni.newHost(s.bus)
      s.host.onItemsChanged =
        proc (h: sni.Host) {.closure, gcsafe.} =
          s.bumpTray()
      discard fdwatch.watchFd(s.bus.fd(), proc() {.closure.} =
        if s.bus != nil:
          s.bus.pump()
          s.requestFrameOf())
    except CatchableError as e:
      stderr.writeLine("alatar-bar: tray host unavailable: " & e.msg)
      s.bus = nil
      s.host = nil

proc initSettings(s: AppState) =
  s.scr = settingsState.newState()
  s.scr.darkStyle = not systemThemeIsLight()
  s.scr.pending = {low(SettingsGroup) .. high(SettingsGroup)}
  s.loadedSettings.open(ord(high(SettingsGroup)) + 1)
  for group in SettingsGroup:
    createThread(s.loaders[group], loadInitialSettings, (s, group))

proc initTrayMenu(s: AppState) =
  try:
    s.bus = dbusd.newBus()
  except CatchableError as e:
    stderr.writeLine("alatar-bar tray-menu: no D-Bus session: " & e.msg)
    quit(1)
  let bus = s.bus
  discard fdwatch.watchFd(bus.fd(), proc() {.closure.} =
    bus.pump()
    s.requestFrameOf())
  s.fetching = true
  trayMenuMod.fetchMenu(s.bus, s.cfg.menuService, s.cfg.menuPath,
    proc (entries: seq[trayMenuMod.MenuEntry]) {.closure, gcsafe.} =
      s.entries = entries
      s.fetching = false
      s.bumpTray())
  s.bus.onSignal =
    proc (b: dbusd.Bus; m: Message) {.closure, gcsafe.} =
      if trayMenuMod.isOurSignal(m, s.cfg.menuService, s.cfg.menuUnique,
                          s.cfg.menuPath) and
         m.member in ["LayoutChanged", "ItemsPropertiesChanged"] and
         not s.fetching:
        s.fetching = true
        trayMenuMod.fetchMenu(b, s.cfg.menuService, s.cfg.menuPath,
          proc (entries: seq[trayMenuMod.MenuEntry]) {.closure, gcsafe.} =
            s.entries = entries
            s.fetching = false
            s.bumpTray())

# --- ticks ------------------------------------------------------------------------

proc activateShortcut(s: AppState; ui: var WidgetUi; action: string) =
  if action == "color-mode":
    s.toggleColorMode()
    return
  if action.len == 0: return
  for i, btn in s.btnCfg.items:
    if btn.id == action:
      let b = ui.gui.widgetBounds(buttonWidgetId(btn, i))
      let (x, w) = if b.isSome: (b.get.x, b.get.w) else: (0'f32, 28'f32)
      s.activateButtonAt(btn, x, w)
      return

proc tickBar(s: AppState; ui: var WidgetUi; artist: Artist2D) =
  if s.ipc.poll():
    s.bumpIpc()
  s.watchIpc()
  if s.bus != nil: s.bus.pump()
  s.trayIcons.tick(artist)
  # tray applet click/reply intents recorded from widgets/pump
  if s.trayClickKey.len > 0:
    let key = s.trayClickKey
    s.trayClickKey = ""
    if s.host != nil:
      for it in s.host.snapshot:
        if trayIconsMod.itemKey(it) == key:
          s.activateOrMenu(it)
          break
  if s.trayRightKey.len > 0:
    let key = s.trayRightKey
    s.trayRightKey = ""
    if s.host != nil:
      for it in s.host.snapshot:
        if trayIconsMod.itemKey(it) == key:
          s.contextOrMenu(it)
          break
  if s.pendingTrayKey.len > 0:
    let key = s.pendingTrayKey
    let openIt = s.pendingTrayOpen
    s.pendingTrayKey = ""
    if openIt:
      if s.host != nil:
        for it in s.host.snapshot:
          if trayIconsMod.itemKey(it) == key:
            s.openTrayMenu(it)
            break
    else:
      s.closeChild()
  # 1 Hz: collectors, buttons config, theme, tray icons
  let sec = getMonoTime().ticks div 1_000_000_000
  if sec != s.lastTickSec:
    s.lastTickSec = sec
    while collectors.wxChan.peek() > 0:
      let v = collectors.wxChan.recv()
      let parts = v.split('\t')
      if parts.len == 2:
        s.wxTemp = parts[0]
        s.wxKind = WeatherKind(parseInt(parts[1]))
        s.hasWx = true
        s.bumpWx()
    s.blocks = collectors.assembleBlocks(s.wxTemp, s.wxKind, s.hasWx)
    let btnText = util.readOrEmpty(buttons.buttonsFile())
    if btnText != s.btnText:
      s.btnText = btnText
      s.btnCfg = buttons.parseButtons(btnText)
      if s.openButtonKey.len > 0: s.closeChild()
      s.bumpBtn()
    let light = systemThemeIsLight()
    s.lightMode = light
    let nt = theme.wallustTheme(light)
    if ui.theme != nt: ui.theme = nt
    if s.host != nil:
      var alive: HashSet[string]
      for it in s.host.snapshot:
        alive.incl(trayIconsMod.itemKey(it))
        s.trayIcons.ensureItem(artist, it)
      s.trayIcons.prune(artist, alive)
    for btn in s.btnCfg.items:
      if btn.icon.len > 0:
        s.trayIcons.ensureFile(artist, btn.icon)
  # attached-dialog / tray-menu child exit clears highlights
  if s.childRunning and s.child != nil and
     s.child.peekExitCode() >= 0:
    s.child.close()
    s.child = nil
    s.childRunning = false
    s.openItemKey = ""
    s.openButtonKey = ""
    s.bumpTray()
  var i = 0
  while i < s.fired.len:
    if s.fired[i].peekExitCode() >= 0:
      s.fired[i].close()
      s.fired.del(i)
    else:
      inc i
  for action in s.ipc.takeButtonActions():
    s.activateShortcut(ui, action)

proc tickSettings(s: AppState) =
  while s.scr.pending != {}:
    let loaded = s.loadedSettings.tryRecv()
    if not loaded.dataAvailable: break
    let (group, loadedState) = loaded.msg
    joinThread(s.loaders[group])
    s.scr.applySettings(group, loadedState)
    if group == settingsOutput:
      s.volumeCell := float(s.scr.volumeUi) / 100
    if group == settingsInput:
      s.micCell := float(s.scr.micUi) / 100
    s.bumpSettings()
  let sec = getMonoTime().ticks div 1_000_000_000
  if sec != s.lastTickSec:
    s.lastTickSec = sec
    if s.scr != nil:
      s.scr.darkStyle = not systemThemeIsLight()

proc tickMenu(s: AppState) =
  if s.sessionProcess != nil:
    let code = s.sessionProcess.peekExitCode()
    if code >= 0:
      if code == 0:
        s.quitRequested = true
      else:
        var outp = ""
        try:
          outp = s.sessionProcess.outputStream.readAll().strip()
        except CatchableError:
          outp = ""
        s.launchError = outp
        if s.launchError.len == 0:
          s.launchError = "Session command failed (exit " & $code & ")."
      try: s.sessionProcess.close()
      except CatchableError: discard
      s.sessionProcess = nil
      s.bumpMenu()

proc syncMonitorCell(s: AppState) =
  ## Keep the monitor combo selection following sway state until
  ## the user picks explicitly (old combo re-derived each frame).
  if s.scr == nil or s.monitorPicked: return
  let modes = settingsView.monitorModesOf(s.scr)
  let cur = modes.find(s.scr.monitorMode)
  if cur >= 0 and s.monitorIdx.value != cur:
    s.monitorSyncing = true
    s.monitorIdx := cur
    s.monitorSyncing = false

plugin AlatarBar:
  var s = newAppState(parseCli(commandLineParams()))

  proc load(app: var Application; s: var AppState;
            ui: var WidgetUi; artist: Artist2D) =
    s.uiPtr = ui
    discard app.setWindowTitle(
      case s.cfg.mode
      of modeBar: "alatar-bar" & (if s.cfg.output.len > 0: "@" & s.cfg.output else: "")
      of modeSettings: "settings"
      of modeMenu: "menu"
      of modeTrayMenu: "tray-menu")
    s.lightMode = systemThemeIsLight()
    ui.theme = theme.wallustTheme(s.lightMode)
    case s.cfg.mode
    of modeBar: s.initBar()
    of modeSettings: s.initSettings()
    of modeMenu: discard
    of modeTrayMenu: s.initTrayMenu()

  proc update(app: var Application; ui: var WidgetUi;
              artist: Artist2D; s: var AppState) {.order: -90.} =
    discard app.pollLayer()
    if s.quitRequested:
      app.stop()
      return
    fdwatch.runReadyFds()
    case s.cfg.mode
    of modeBar:
      s.tickBar(ui, artist)
      ui.wakeIn(initDuration(milliseconds = 200))
    of modeSettings:
      s.tickSettings()
      s.syncMonitorCell()
      let light = systemThemeIsLight()
      if light != s.lightMode:
        s.lightMode = light
        ui.theme = theme.wallustTheme(light)
      if s.scr.pending != {}:
        ui.wakeIn(initDuration(milliseconds = 50))
    of modeMenu:
      s.tickMenu()
      if s.sessionProcess != nil:
        ui.wakeIn(initDuration(milliseconds = 100))
    of modeTrayMenu:
      if s.trayResizePending:
        s.trayResizePending = false
        discard resizeAppLayer(app, menuView.menuW.int32, s.reqH)
      if s.bus != nil: s.bus.pump()
      let light = systemThemeIsLight()
      if light != s.lightMode:
        s.lightMode = light
        ui.theme = theme.wallustTheme(light)
      ui.wakeIn(initDuration(milliseconds = 100))

  proc unload(s: var AppState) =
    if s.scr != nil:
      for group in s.scr.pending:
        joinThread(s.loaders[group])
    if s.childRunning and s.child != nil:
      try: s.child.terminate()
      except CatchableError: discard

  proc buildUi(ui: var WidgetUi; root: var WidgetNode;
               s: var AppState) =
    root = ui.build:
      RootView(s)

when isMainModule:
  let cfg = parseCli(commandLineParams())
  var title = "alatar-bar"
  var size = vec2(1280, barRoot.barH)
  var layer = LayerConfig(enabled: true, edge: Edge.Top, level: LayerLevel.Top,
                          thickness: barRoot.barH.int32, length: 0,
                          exclusive: barRoot.barH.int32,
                          keyboard: KeyboardMode.None,
                          namespace: "alatar-bar", output: cfg.output,
                          transparent: true)
  case cfg.mode
  of modeBar:
    title = "alatar-bar" & (if cfg.output.len > 0: "@" & cfg.output else: "")
  of modeSettings:
    title = "settings"
    let (lcfg, w) = attach.dialogLayer("alatar-bar-settings", 640, 720,
                                       cfg.att)
    layer = lcfg
    size = vec2(float32(w), 720)
    if not cfg.att.attached and attach.focusExistingDialog(title):
      quit(0)
  of modeMenu:
    title = "menu"
    let (lcfg, w) = attach.dialogLayer("alatar-bar-menu", 320, 300,
                                       cfg.att)
    layer = lcfg
    size = vec2(float32(w), 300)
    if not cfg.att.attached and attach.focusExistingDialog(title):
      quit(0)
  of modeTrayMenu:
    title = "tray-menu"
    let rightW = buttons.readButtonsConfig().rightWidth
    var marginEnd = int32(rightW) + 72
    if cfg.hasMenuInset:
      ## anchor the menu's right edge under the clicked tray slot
      let outW = max(cfg.trayOutW, int32(menuView.menuW))
      marginEnd = clamp(cfg.menuInset, 0'i32,
                        max(0'i32, outW - int32(menuView.menuW)))
    layer = LayerConfig(enabled: true, edge: Edge.Top,
                        level: LayerLevel.Overlay, thickness: 60,
                        length: menuView.menuW.int32, exclusive: 0,
                        anchorEnd: true,
                        marginEnd: marginEnd,
                        keyboard: KeyboardMode.Exclusive,
                        namespace: "alatar-bar-tray-menu",
                        output: cfg.output, transparent: false)
    size = vec2(menuView.menuW, 60)
  startApplication(ApplicationConfig(applicationId: "alatar-bar",
                                     title: title, size: size,
                                     layer: layer))

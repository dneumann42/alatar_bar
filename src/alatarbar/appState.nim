## Application state and CLI parsing for alatar-bar's four
## modes (bar / settings / menu / tray-menu). One binary, one
## plugin; main() picks the window config from the same parse,
## load() builds this state from it.

import std/[os, osproc, strutils]
import ellipse/applications
import ellipse/ui/widgets/context
import ellipse/ui/watched
export watched
import ./[attach, buttons, collectors, settingsState, swayipc, theme]
import ./tray/[dbusd, sni]
import ./tray/icons as trayIconsMod
import ./tray/menu as trayMenuMod

type
  Mode* = enum
    modeBar, modeSettings, modeMenu, modeTrayMenu

  CliConfig* = object
    mode*: Mode
    output*: string
    trayHost*: bool
    att*: AttachInfo
    menuService*, menuPath*, menuUnique*: string
    menuInset*: int32        ## tray-menu: slot right-edge distance from
    hasMenuInset*: bool      ## the right edge (-1/unknown = old formula)
    trayOutW*: int32
    rest*: seq[string]

  AppState* = ref object
    cfg*: CliConfig
    uiPtr*: WidgetUi
    ipcVer*: Watched[int]
    btnVer*: Watched[int]
    wxVer*: Watched[int]
    iconVer*: Watched[int]
    quitRequested*: bool
    lightMode*: bool
    # bar
    ipc*: swayipc.Ipc
    ipcWatch*: int32
    blocks*: seq[StatusBlock]
    wxTemp*: string
    wxKind*: WeatherKind
    hasWx*: bool
    btnCfg*: ButtonsCfg
    btnText*: string
    lastTickSec*: int64
    lastMiddle*: bool
    bus*: dbusd.Bus
    host*: sni.Host
    trayIcons*: trayIconsMod.TrayIcons
    openItemKey*: string
    child*: Process
    childRunning*: bool
    openButtonKey*: string
    fired*: seq[Process]
    # settings
    scr*: settingsState.State
    scrVer*: Watched[int]
    loadedSettings*: Channel[tuple[group: SettingsGroup, state: settingsState.State]]
    loaders*: array[SettingsGroup,
      Thread[tuple[s: AppState, group: SettingsGroup]]]
    loadersDone*: bool
    # menu (launcher)
    menuVer*: Watched[int]
    launchError*: string
    terminalChild*: string
    sessionProcess*: Process
    variantIdx*: Watched[int]
    monitorIdx*: Watched[int]
    monitorSyncing*: bool
    monitorPicked*: bool
    volumeCell*: Watched[float]
    micCell*: Watched[float]
    brightCell*: Watched[float]
    volHeld*: bool
    micHeld*: bool
    pendingTrayKey*: string
    pendingTrayOpen*: bool
    trayClickKey*: string
    trayRightKey*: string
    # tray menu child
    trayVer*: Watched[int]
    entries*: seq[trayMenuMod.MenuEntry]
    fetching*: bool
    reqH*: int32
    trayResizePending*: bool

proc bumpIpc*(s: AppState) =
  s.ipcVer := s.ipcVer.value + 1

proc bumpBtn*(s: AppState) =
  s.btnVer := s.btnVer.value + 1

proc bumpWx*(s: AppState) =
  s.wxVer := s.wxVer.value + 1

proc bumpIcon*(s: AppState) =
  s.iconVer := s.iconVer.value + 1

proc bumpSettings*(s: AppState) =
  s.scrVer := s.scrVer.value + 1

proc bumpMenu*(s: AppState) =
  s.menuVer := s.menuVer.value + 1

proc bumpTray*(s: AppState) =
  s.trayVer := s.trayVer.value + 1

proc parseCli*(args: seq[string]): CliConfig =
  ## args = commandLineParams(). Mode is the first non-flag word;
  ## --output/--out and --tray work anywhere (old bar contract).
  result.mode = modeBar
  var i = 0
  var modeSeen = false
  while i < args.len:
    let a = args[i]
    case a
    of "--output", "--out":
      if i + 1 < args.len:
        result.output = args[i + 1]; inc i
    of "--tray":
      result.trayHost = true
    of "--inset":
      if i + 1 < args.len:
        result.menuInset = (try: args[i + 1].parseInt.int32 except ValueError: -1)
        result.hasMenuInset = result.menuInset >= 0
    of "--outw":
      if i + 1 < args.len:
        result.trayOutW = (try: args[i + 1].parseInt.int32 except ValueError: 0)
    of "settings":
      if not modeSeen: result.mode = modeSettings; modeSeen = true
    of "menu":
      if not modeSeen: result.mode = modeMenu; modeSeen = true
    of "tray-menu", "--menu-child":
      if not modeSeen: result.mode = modeTrayMenu; modeSeen = true
    else:
      result.rest.add a
    inc i
  result.att = parseAttach(args)
  if result.mode == modeTrayMenu:
    var pos: seq[string]
    var j = 0
    while j < result.rest.len:
      if result.rest[j] in ["--output", "--out"]:
        inc j, 2
        continue
      pos.add result.rest[j]
      inc j
    if pos.len > 0: result.menuService = pos[0]
    if pos.len > 1: result.menuPath = pos[1]
    if pos.len > 2: result.menuUnique = pos[2]

proc newAppState*(cfg: CliConfig): AppState =
  AppState(cfg: cfg, ipcVer: watched(0), btnVer: watched(0),
           wxVer: watched(0), iconVer: watched(0), scrVer: watched(0),
           menuVer: watched(0), trayVer: watched(0), ipcWatch: -1,
           reqH: -1, variantIdx: watched(theme.wallustVariantIndex()),
           monitorIdx: watched(0), volumeCell: watched(0.5),
           micCell: watched(0.5), brightCell: watched(0.6))

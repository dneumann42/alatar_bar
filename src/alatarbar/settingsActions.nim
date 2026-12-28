## Settings actions, ported from nomicon actions.nim with the
## theme picker removed (wallust is the only theme now; the
## variant picker stays and applies through sway's
## apply-wallust-variant.sh) and Dark Style routed through
## theme.setDarkMode. Group loaders stay thread-per-group so a
## slow nmcli cannot stall the dialog's first paint.

import std/[os, sequtils]
import ./controls
import ./swaycontrols
import ./settingsState
import ./theme

template attempt(s: State; body: untyped) =
  try:
    body
    s.note = ""
  except ControlError as e:
    s.note = e.msg

proc refreshOutput(s: State) =
  attempt s:
    s.sinks = sinks()
    s.volumeUi = s.defaultSink.volume

proc refreshInput(s: State) =
  attempt s:
    s.sources = sources()
    s.micUi = s.defaultSource.volume

proc syncAirplane(s: State) =
  s.airplane = not s.connected

proc refreshWifi(s: State) =
  attempt s:
    s.wifiOn = wifiEnabled()
    s.networks = wifiNetworks()
  syncAirplane(s)

proc refreshWired(s: State) =
  attempt s:
    let connection = wiredConnection()
    s.wiredDevice = connection.device
    s.wiredName = connection.name
    s.wiredOn = connection.name.len > 0
  syncAirplane(s)

proc refreshBluetooth(s: State) =
  attempt s:
    s.btAvailable = bluetoothAvailable()
    s.btOn = s.btAvailable and bluetoothEnabled()
    s.btDevices = if s.btOn: bluetoothDevices() else: @[]
  syncAirplane(s)

proc refreshDisplays(s: State) =
  attempt s:
    s.outputs = swayOutputs()
    s.tvName = tvOutputName(s.outputs)
    if s.tvName.len == 0:
      for candidate in tvOutputNames():
        if s.outputs.anyIt(it.name == candidate):
          s.tvName = candidate
          break
    var name = portraitOutputName(s.outputs)
    if name.len == 0: name = s.monitorName
    if name.len > 0 and not s.outputs.anyIt(it.name == name): name = ""
    if name.len == 0:
      for candidate in rotatedOutputNames():
        if s.outputs.anyIt(it.name == candidate):
          name = candidate
          break
    if name.len == 0: name = s.tvName
    s.monitorName = name
    s.monitorOn = s.outputs.anyIt(it.name == name and it.power)
    s.primaryName = primaryOutputName(s.outputs)

proc loadSettings*(group: SettingsGroup): State =
  result = newState()
  case group
  of settingsWifi: refreshWifi(result)
  of settingsWired: refreshWired(result)
  of settingsBluetooth: refreshBluetooth(result)
  of settingsDisplays: refreshDisplays(result)
  of settingsOutput: refreshOutput(result)
  of settingsInput: refreshInput(result)

proc applySettings*(s: State; group: SettingsGroup; loaded: State) =
  case group
  of settingsWifi:
    s.wifiOn = loaded.wifiOn
    s.networks = loaded.networks
  of settingsWired:
    s.wiredOn = loaded.wiredOn
    s.wiredDevice = loaded.wiredDevice
    s.wiredName = loaded.wiredName
  of settingsBluetooth:
    s.btAvailable = loaded.btAvailable
    s.btOn = loaded.btOn
    s.btDevices = loaded.btDevices
  of settingsDisplays:
    s.outputs = loaded.outputs
    s.monitorName = loaded.monitorName
    s.tvName = loaded.tvName
    s.monitorOn = loaded.monitorOn
    s.primaryName = loaded.primaryName
  of settingsOutput:
    s.sinks = loaded.sinks
    s.volumeUi = loaded.volumeUi
  of settingsInput:
    s.sources = loaded.sources
    s.micUi = loaded.micUi
  s.pending.excl(group)
  syncAirplane(s)

proc refreshPanel*(s: State; panel: Panel) =
  case panel
  of panelWifi: refreshWifi(s)
  of panelWired: refreshWired(s)
  of panelBluetooth: refreshBluetooth(s)
  of panelOutput: refreshOutput(s)
  of panelInput: refreshInput(s)
  else: discard

proc toggleWifi*(s: State) =
  attempt s:
    setWifiEnabled(not s.wifiOn)
    refreshWifi(s)

proc toggleWired*(s: State) =
  attempt s:
    setWiredEnabled(s.wiredDevice, not s.wiredOn)
    refreshWired(s)

proc toggleBluetooth*(s: State) =
  attempt s:
    setBluetoothEnabled(not s.btOn)
    refreshBluetooth(s)

proc toggleAirplane*(s: State) =
  attempt s:
    let enable = s.connected
    setWifiEnabled(not enable)
    if s.btAvailable: setBluetoothEnabled(not enable)
    if s.wiredDevice.len > 0: setWiredEnabled(s.wiredDevice, not enable)
    refreshWifi(s)
    refreshWired(s)
    refreshBluetooth(s)

proc resizeMain(main: DisplayOutput; mode: DisplayMode) {.
    raises: [ControlError].} =
  let outputs = swayOutputs()
  setOutputMode(main.name, mode)
  let resized = swayOutputs()
  for output in resized:
    if output.name != main.name: continue
    let delta = output.width - main.width
    if delta != 0:
      for side in outputs:
        if side.active and side.x >= main.x + main.width:
          setOutputPosition(side.name, side.x + delta, side.y)
    break

## TV transitions go through monitor-mode.sh (via sway exec):
## it owns the exact TV/desk layouts and restarts the bars.
proc waitDisplays(s: State; wantTvOnly: bool): bool =
  for i in 1 .. 150:
    refreshDisplays(s)
    if (if wantTvOnly: s.tvOnly else: s.deskRestored): return true
    sleep(100)
  if wantTvOnly: s.tvOnly else: s.deskRestored

## swaymsg can lose its IPC reply (3 s timeout) while the
## compositor reconfigures a 4K output; verify by re-reading.
proc setEnabledVerified(name: string; enable: bool) {.
    raises: [ControlError].} =
  try:
    setOutputEnabled(name, enable)
  except ControlError as e:
    for i in 1 .. 30:
      sleep(100)
      try:
        for o in swayOutputs():
          if o.name == name and o.active == enable: return
      except ControlError:
        discard
    raise newException(ControlError, e.msg, e)

proc selectMonitorMode*(s: State; mode: MonitorMode) =
  s.monitorError = ""
  try:
    if mode == mmTvOnly:
      if s.tvName.len == 0:
        raise newException(ControlError, "No 4K TV output found")
      if not s.tvOnly:
        swayExecScript("monitor-mode.sh")
        if not s.waitDisplays(true):
          raise newException(ControlError, "TV switch did not complete")
    else:
      if s.tvLayout:
        swayExecScript("monitor-mode.sh")
        discard s.waitDisplays(false)
      if mode != mmSingle and
          strandedPortraitOutputs(s.outputs, rotatedOutputNames()).len > 0:
        ## Portrait monitor left landscape by a failed TV switch:
        ## enabling outputs cannot rotate it back, and the combo
        ## already reads Dual so re-picking it is a no-op. Reload
        ## re-applies displays.conf (and restarts the bars, this
        ## process included); fall through on the restored outputs.
        discard runOk("swaymsg", @["reload"])
        refreshDisplays(s)
      let main = s.mainOutput
      if main.name.len == 0 or s.monitorName.len == 0:
        raise newException(ControlError, "Monitor layout unavailable")
      if mode == mmMainSmall and not main.canUseMainSmall:
        raise newException(ControlError,
          "The main monitor does not support Main Small")
      if mode != mmMainSmall and main.canUseMainSmall and
         main.currentMode.isMainSmall:
        resizeMain(main, main.modes[0])
      let enable = mode != mmSingle
      for output in s.outputs:
        if output.name == main.name: continue
        if output.active != enable:
          setEnabledVerified(output.name, enable)
        elif enable and not output.power:
          setOutputPowerOn(output.name)
      if mode == mmMainSmall and not main.currentMode.isMainSmall:
        resizeMain(main, DisplayMode(width: MainSmallWidth,
                                     height: MainSmallHeight))
  except ControlError as e:
    s.monitorError = e.msg
  refreshDisplays(s)
  if s.monitorError.len == 0:
    s.monitorError = s.note

proc switchWallpaper*(s: State) =
  attempt s:
    swayExecScript("set-wallpaper.sh")
    s.note = "Wallpaper picker opened"

## Full-apply the just-selected wallust variant through sway exec
## (the script must survive the sway reload its hooks trigger).
proc applyWallustVariant*(s: State) =
  attempt s:
    swayExecScript("apply-wallust-variant.sh")
    s.note = "Wallust variant applied"

proc connectNetwork*(s: State; ssid: string) =
  attempt s:
    connectWifi(ssid)
    refreshWifi(s)

proc toggleDevice*(s: State; address: string) =
  attempt s:
    for d in s.btDevices:
      if d.address == address:
        if d.connected: disconnectBluetooth(address)
        else: connectBluetooth(address)
        break
    refreshBluetooth(s)
    if settingsOutput notin s.pending: refreshOutput(s)
    if settingsInput notin s.pending: refreshInput(s)

proc toggleMute*(s: State) =
  attempt s:
    setMuted(s.defaultSink(), not s.defaultSink().muted)
    refreshOutput(s)

proc toggleMicMute*(s: State) =
  attempt s:
    setMuted(s.defaultSource(), not s.defaultSource().muted)
    refreshInput(s)

proc setSinkVolume*(s: State; percent: int) =
  attempt s:
    setVolume(s.defaultSink(), percent)
    refreshOutput(s)

proc setMicVolume*(s: State; percent: int) =
  attempt s:
    setVolume(s.defaultSource(), percent)
    refreshInput(s)

proc selectSink*(s: State; name: string) =
  attempt s:
    for node in s.sinks:
      if node.name == name:
        setPreferred(node)
        break
    refreshOutput(s)

proc selectSource*(s: State; name: string) =
  attempt s:
    for node in s.sources:
      if node.name == name:
        setPreferred(node)
        break
    refreshOutput(s)

proc toggleNightLight*(s: State) =
  s.nightLight = not s.nightLight

proc toggleDarkStyle*(s: State) =
  try:
    setDarkMode(not s.darkStyle)
    s.darkStyle = not s.darkStyle
    s.note = ""
  except CatchableError as err:
    s.note = "Could not save color mode: " & err.msg

proc cycleBacklight*(s: State) =
  s.backlight = (s.backlight + 1) mod 3

proc togglePower*(s: State) =
  ## Local UI state only (as in the old settings): power profiles
  ## are picked here, applied by the system profile daemon.
  if s.powerMode == pmSaver:
    s.powerMode = s.powerWas
  else:
    s.powerWas = s.powerMode
    s.powerMode = pmSaver

proc pickMode*(s: State; mode: PowerMode) =
  if mode != pmSaver: s.powerWas = mode
  s.powerMode = mode

proc setPanel*(s: State; panel: Panel) =
  s.panel = if s.panel == panel: panelNone else: panel
  if s.panel != panelNone:
    refreshPanel(s, s.panel)

proc dismiss*(s: State) =
  s.panel = panelNone
  s.note = ""

func closeApp*(s: State; name: string) =
  for i, app in s.background:
    if app == name:
      s.background.delete(i)
      break

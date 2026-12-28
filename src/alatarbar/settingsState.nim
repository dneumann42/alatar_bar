## Settings screen state + pure helpers, ported from nomicon
## state.nim (monitor-mode derivation, subtitles, output naming).
## All system interaction lives in controls.nim / swaycontrols.nim
## / settingsActions.nim; this file stays pure and testable.

import ./controls
import ./swaycontrols

type
  Panel* = enum
    panelNone, panelWifi, panelWired, panelBluetooth, panelPower,
    panelOutput, panelInput, panelBackground

  PowerMode* = enum
    pmBalanced, pmSaver, pmPerformance

  MonitorMode* = enum
    mmDual = "Dual", mmSingle = "Single", mmMainSmall = "Main Small",
    mmTvOnly = "TV Only"

  SettingsGroup* = enum
    settingsWifi, settingsWired, settingsBluetooth, settingsDisplays,
    settingsOutput, settingsInput

  State* = ref object
    pending*: set[SettingsGroup]
    sinks*: seq[AudioNode]
    sources*: seq[AudioNode]
    networks*: seq[WifiNetwork]
    btDevices*: seq[BluetoothDevice]
    outputs*: seq[DisplayOutput]
    wiredDevice*: string
    wiredName*: string
    wifiOn*: bool
    wiredOn*: bool
    btOn*: bool
    btAvailable*: bool
    airplane*: bool
    nightLight*: bool
    themeError*: string
    darkStyle*: bool
    monitorName*: string
    tvName*: string
    monitorOn*: bool
    monitorError*: string
    primaryName*: string
    backlight*: int
    powerMode*: PowerMode
    powerWas*: PowerMode
    brightness*: int
    volumeUi*: int
    micUi*: int
    panel*: Panel
    note*: string
    background*: seq[string]

func newState*(): State =
  State(
    darkStyle: true,
    powerMode: pmBalanced, powerWas: pmBalanced,
    brightness: 60, volumeUi: 50, micUi: 50,
    background: @["Discord", "Syncthing", "Flameshot"])

func defaultNode(nodes: seq[AudioNode]): AudioNode =
  for node in nodes:
    if node.preferred: return node
  if nodes.len > 0: nodes[0] else: AudioNode()

func defaultSink*(s: State): AudioNode = s.sinks.defaultNode()
func defaultSource*(s: State): AudioNode = s.sources.defaultNode()

func connected*(s: State): bool =
  s.wifiOn or s.btOn or s.wiredOn

func powerLabel*(mode: PowerMode): string =
  case mode
  of pmBalanced: "Balanced"
  of pmSaver: "Power Saver"
  of pmPerformance: "Performance"

func backlightLabel*(s: State): string =
  ["Off", "Low", "High"][s.backlight]

func connectedSsid*(s: State): string =
  for network in s.networks:
    if network.connected: return network.ssid
  ""

func wifiSubtitle*(s: State): string =
  if not s.wifiOn: "Off"
  else:
    let ssid = s.connectedSsid
    if ssid.len > 0: ssid else: "Not Connected"

func wiredSubtitle*(s: State): string =
  if not s.wiredOn: "Off"
  else: s.wiredName

func btSubtitle*(s: State): string =
  if not s.btAvailable: "Unavailable"
  elif not s.btOn: "Off"
  else:
    var names = 0
    var first = ""
    for d in s.btDevices:
      if d.connected:
        if first.len == 0: first = d.name
        inc names
    if names == 0: "No Devices"
    elif names == 1: first
    else: $names & " Devices"

## Logical (post-transform) portrait size identifies the vertical
## monitor; a powered-off output reports 0x0, so callers fall back
## to the remembered connector name or the sway config scan.
func portraitOutputName*(outputs: seq[DisplayOutput]): string =
  for o in outputs:
    if o.active and o.height > o.width: return o.name
  ""

## Configured-portrait outputs currently landscape: the shape a
## failed TV switch leaves the vertical monitor in. Enable/power
## alone cannot rotate them back (the mode combo already reads
## Dual), only re-applying displays.conf can.
func strandedPortraitOutputs*(outputs: seq[DisplayOutput];
    rotated: seq[string]): seq[string] =
  for o in outputs:
    if o.active and o.name in rotated and
        not o.transform.isPortraitTransform():
      result.add o.name

## Alatar places the main monitor at the origin for XWayland, so
## the output at 0,0 is primary-preferred over a larger side
## monitor (the 4K TV sits at negative X in the desk layout).
## Only in TV Only mode does the TV itself sit at the origin.
func primaryOutputName*(outputs: seq[DisplayOutput]): string =
  var best = 0
  for o in outputs:
    if o.active and o.x == 0 and o.y == 0:
      return o.name
    if o.active and o.width >= o.height and o.width * o.height > best:
      best = o.width * o.height
      result = o.name

func mainOutput*(s: State): DisplayOutput =
  for output in s.outputs:
    if output.name == s.primaryName: return output

func canUseMainSmall*(output: DisplayOutput): bool =
  if output.modes.len > 0 and not output.modes[0].isMainSmall:
    for mode in output.modes:
      if mode.isMainSmall: return true

## The 4K TV: the output advertising a 3840x2160-class mode.
func tvOutputName*(outputs: seq[DisplayOutput]): string =
  for o in outputs:
    if o.currentMode.width >= 3840 and o.currentMode.height >= 2160:
      return o.name
    for mode in o.modes:
      if mode.width >= 3840 and mode.height >= 2160:
        return o.name
  ""

func tvOnly*(s: State): bool =
  if s.tvName.len == 0: return false
  var tvActive = false
  for o in s.outputs:
    if o.name == s.tvName: tvActive = o.active
    elif o.active: return false
  tvActive

## TV owns the origin slot: full TV Only, or a switch interrupted
## mid-way. Leaving goes through monitor-mode.sh, not stored
## positions.
func tvLayout*(s: State): bool =
  if s.tvName.len == 0 or s.mainOutput.name != s.tvName: return false
  for o in s.outputs:
    if o.name != s.tvName and not o.active: return true
  false

func deskRestored*(s: State): bool =
  if s.tvName.len == 0 or s.tvOnly: return false
  var tvActive = false
  for o in s.outputs:
    if not o.active: return false
    if o.name == s.tvName: tvActive = true
  let main = s.mainOutput
  tvActive and main.name.len > 0 and main.name != s.tvName

func monitorMode*(s: State): MonitorMode =
  if s.tvOnly: mmTvOnly
  elif not s.monitorOn: mmSingle
  elif s.mainOutput.canUseMainSmall and
       s.mainOutput.currentMode.isMainSmall: mmMainSmall
  else: mmDual

func nodeSubtitle(node: AudioNode): string =
  if node.name.len == 0: "No Device"
  elif node.muted: "Muted"
  else: $node.volume & "%"

func sinkSubtitle*(s: State): string = nodeSubtitle(s.defaultSink())
func micSubtitle*(s: State): string = nodeSubtitle(s.defaultSource())

func signalLabel*(signal: int): string =
  if signal >= 75: "Excellent"
  elif signal >= 50: "Good"
  elif signal >= 25: "Fair"
  else: "Weak"

## System controls for Settings: wifi/wired/bluetooth/audio over
## nmcli, bluetoothctl and pactl subprocesses. Reconstructs the
## old shared alatar/controls surface (runOk/ControlError + the
## node/network/device types actions.nim drives), stdlib only.

import std/[json, os, osproc, sequtils, strutils]
import ./util

type
  ControlError* = object of CatchableError

  AudioNode* = object
    name*, description*: string
    muted*: bool
    volume*: int
    preferred*: bool
    isSource*: bool

  WifiNetwork* = object
    ssid*: string
    signal*: int
    connected*: bool

  BluetoothDevice* = object
    address*, name*: string
    connected*: bool
    battery*: int

  WiredConnection* = object
    device*, name*: string

proc shellQuote(s: string): string =
  "'" & s.replace("'", "'\\''") & "'"

proc runOk*(cmd: string, args: openArray[string]): string {.raises: [ControlError].} =
  ## Run cmd+args through sh (quoted), return stdout; raise
  ## ControlError with stderr/exit on failure.
  var full = shellQuote(cmd)
  for a in args: full.add " " & shellQuote(a)
  var outp: string
  var code: int
  try:
    (outp, code) = execCmdEx(full)
  except CatchableError as e:
    raise newException(ControlError, cmd & " could not run: " & e.msg, e)
  if code != 0:
    raise newException(ControlError,
      cmd & " failed (" & $code & "): " & outp.strip())
  outp

proc runText*(cmd: string, args: openArray[string]): string =
  ## Best-effort stdout, "" on failure (read-only probes).
  try:
    let exe = findExe(cmd)
    if exe.len == 0: return ""
    result = execProcess(exe, args = args, options = {}).strip()
  except CatchableError:
    result = ""

func unescapeTerse(s: string): string =
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    if s[i] == '\\' and i + 1 < s.len and s[i + 1] in {':', '\\'}:
      result.add s[i + 1]
      inc i, 2
    else:
      result.add s[i]
      inc i

func splitTerse(line: string): seq[string] =
  ## Split an nmcli -t line on unescaped colons.
  var cur = ""
  var i = 0
  while i < line.len:
    if line[i] == '\\' and i + 1 < line.len:
      cur.add line[i]; cur.add line[i + 1]; inc i, 2
    elif line[i] == ':':
      result.add unescapeTerse(cur); cur = ""; inc i
    else:
      cur.add line[i]; inc i
  result.add unescapeTerse(cur)

# --- wifi / wired ---------------------------------------------------------------

proc wifiEnabled*(): bool {.raises: [ControlError].} =
  runOk("nmcli", ["radio", "wifi"]).strip() == "enabled"

proc setWifiEnabled*(on: bool) {.raises: [ControlError].} =
  discard runOk("nmcli", ["radio", "wifi", if on: "on" else: "off"])

proc wifiNetworks*(): seq[WifiNetwork] {.raises: [ControlError].} =
  let outp = runOk("nmcli",
    ["-t", "-f", "SSID,SIGNAL,IN-USE", "dev", "wifi", "list"])
  var seen: seq[string]
  for line in outp.splitLines:
    if line.len == 0: continue
    let f = splitTerse(line)
    if f.len < 3: continue
    let ssid = f[0]
    if ssid.len == 0 or ssid in seen: continue
    seen.add ssid
    result.add WifiNetwork(ssid: ssid,
      signal: (try: f[1].parseInt except ValueError: 0),
      connected: f[2].strip() == "*")

proc connectWifi*(ssid: string) {.raises: [ControlError].} =
  discard runOk("nmcli", ["dev", "wifi", "connect", ssid])

proc wiredConnection*(): WiredConnection {.raises: [ControlError].} =
  ## Active ethernet connection (device, connection name), empty
  ## when none is up.
  let outp = runOk("nmcli",
    ["-t", "-f", "NAME,DEVICE,TYPE", "connection", "show", "--active"])
  for line in outp.splitLines:
    if line.len == 0: continue
    let f = splitTerse(line)
    if f.len >= 3 and f[2].strip() in ["ethernet", "802-3-ethernet"]:
      return WiredConnection(device: f[1].strip(), name: f[0])
  WiredConnection()

proc ethernetDevice*(): string =
  let outp = runText("nmcli", ["-t", "-f", "DEVICE,TYPE", "dev", "status"])
  for line in outp.splitLines:
    let f = splitTerse(line)
    if f.len >= 2 and f[1].strip() == "ethernet":
      return f[0].strip()
  ""

proc setWiredEnabled*(device: string, on: bool) {.raises: [ControlError].} =
  let dev = if device.len > 0: device else: ethernetDevice()
  if dev.len == 0:
    raise newException(ControlError, "No wired device found")
  discard runOk("nmcli",
    ["device", if on: "connect" else: "disconnect", dev])

# --- bluetooth ------------------------------------------------------------------

proc bluetoothAvailable*(): bool =
  findExe("bluetoothctl").len > 0

proc bluetoothEnabled*(): bool {.raises: [ControlError].} =
  runOk("bluetoothctl", ["show"]).contains("Powered: yes")

proc setBluetoothEnabled*(on: bool) {.raises: [ControlError].} =
  discard runOk("bluetoothctl", ["power", if on: "on" else: "off"])

proc bluetoothDevices*(): seq[BluetoothDevice] {.raises: [ControlError].} =
  let outp = runOk("bluetoothctl", ["devices", "Paired"])
  for line in outp.splitLines:
    # "Device AA:BB:CC:DD:EE:FF Name With Spaces"
    let f = line.strip().splitWhitespace()
    if f.len < 3 or f[0] != "Device": continue
    let devAddr = f[1]
    var dev = BluetoothDevice(address: devAddr,
      name: f[2 .. ^1].join(" "))
    let info = runText("bluetoothctl", ["info", devAddr])
    dev.connected = info.contains("Connected: yes")
    for iline in info.splitLines:
      let s = iline.strip()
      if s.startsWith("Battery Percentage:"):
        let hex = s.split(':')[1].strip().splitWhitespace()
        if hex.len > 0:
          dev.battery = (try: hex[^1].parseInt except ValueError: 0)
    result.add dev

proc connectBluetooth*(address: string) {.raises: [ControlError].} =
  discard runOk("bluetoothctl", ["connect", address])

proc disconnectBluetooth*(address: string) {.raises: [ControlError].} =
  discard runOk("bluetoothctl", ["disconnect", address])

# --- audio (pactl) ----------------------------------------------------------------

func pctOfVolumeLine(line: string): int =
  ## First "NN%" in a pactl Volume: line, -1 when absent.
  let p = util.percentValue(line)
  if p.len == 0: -1 else: (try: p.parseInt except ValueError: -1)

proc flushPactlNode(nodes: var seq[AudioNode]; cur: AudioNode;
                       have: bool; defaultName: string) =
  if have:
    var node = cur
    node.preferred = cur.name == defaultName
    nodes.add node

proc parsePactlNodes*(outp: string, isSource: bool,
                      defaultName: string): seq[AudioNode] =
  ## Blocks split on "Sink #"/"Source #" headers.
  var cur = AudioNode(isSource: isSource)
  var have = false
  for raw in outp.splitLines:
    let line = raw.strip()
    if line.startsWith("Sink #") or line.startsWith("Source #"):
      flushPactlNode(result, cur, have, defaultName)
      cur = AudioNode(isSource: isSource)
      have = true
      continue
    if not have: continue
    if line.startsWith("Name:"):
      cur.name = line[5 .. ^1].strip()
    elif line.startsWith("Description:"):
      cur.description = line[12 .. ^1].strip()
    elif line.startsWith("Mute:"):
      cur.muted = line.endsWith("yes")
    elif line.startsWith("Volume:") and cur.volume == 0:
      let pct = pctOfVolumeLine(line)
      if pct >= 0: cur.volume = pct
  flushPactlNode(result, cur, have, defaultName)

proc defaultSinkName(): string =
  for line in runText("pactl", ["info"]).splitLines:
    if line.startsWith("Default Sink:"):
      return line["Default Sink:".len .. ^1].strip()
  ""

proc defaultSourceName(): string =
  for line in runText("pactl", ["info"]).splitLines:
    if line.startsWith("Default Source:"):
      return line["Default Source:".len .. ^1].strip()
  ""

proc sinks*(): seq[AudioNode] {.raises: [ControlError].} =
  parsePactlNodes(runOk("pactl", ["list", "sinks"]), false,
                  defaultSinkName())

proc sources*(): seq[AudioNode] {.raises: [ControlError].} =
  parsePactlNodes(runOk("pactl", ["list", "sources"]), true,
                  defaultSourceName())

proc setMuted*(node: AudioNode, muted: bool) {.raises: [ControlError].} =
  discard runOk("pactl",
    [if node.isSource: "set-source-mute" else: "set-sink-mute",
     node.name, if muted: "1" else: "0"])

proc setVolume*(node: AudioNode, percent: int) {.raises: [ControlError].} =
  discard runOk("pactl",
    [if node.isSource: "set-source-volume" else: "set-sink-volume",
     node.name, $percent & "%"])

proc setPreferred*(node: AudioNode) {.raises: [ControlError].} =
  discard runOk("pactl",
    [if node.isSource: "set-default-source" else: "set-default-sink",
     node.name])

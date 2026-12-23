## System-state collectors, inlined from the old statusbar
## (collectors.nim + weather.nim + blocks.nim + clicks.nim):
## cpu | temp | gpu | ram | network | volume | media | weather |
## date | clock, assembled into plain data the bar widget paints
## with ellipse widgets. Pure parsers are exported for tests;
## polls keep the old cache intervals (gpu 5 s, ssid 15 s,
## weather thread 10 min).

import std/[algorithm, json, math, os, osproc, strutils, times]
import ./util

# --- pure parsers -------------------------------------------------------------

proc parseCpuLine*(line: string): (bool, uint64, uint64) =
  ## (ok, idleSum, total) from /proc/stat cpu line.
  let f = line.splitWhitespace()
  if f.len < 9 or f[0] != "cpu": return (false, 0, 0)
  try:
    let u = parseBiggestUInt(f[1])
    let n = parseBiggestUInt(f[2])
    let s = parseBiggestUInt(f[3])
    let idle = parseBiggestUInt(f[4])
    let io = parseBiggestUInt(f[5])
    let irq = parseBiggestUInt(f[6])
    let sirq = parseBiggestUInt(f[7])
    let st = parseBiggestUInt(f[8])
    (true, idle + io, u + n + s + idle + io + irq + sirq + st)
  except ValueError:
    (false, 0, 0)

proc cpuPctFrom*(idleSum, total, prevIdle, prevTotal: uint64): uint64 =
  if total <= prevTotal: return 0
  let di = if idleSum >= prevIdle: float(idleSum - prevIdle) else: 0.0
  let dt = float(total - prevTotal)
  var pct = round(100.0 * (1.0 - di / dt))
  if pct < 0: pct = 0
  if pct > 100: pct = 100
  uint64(pct)

proc parseMemInfo*(text: string): (bool, float, float) =
  ## (ok, used_gb, total_gb) from /proc/meminfo contents.
  var memTotal, memAvail = -1'i64
  for line in text.splitLines:
    let f = line.splitWhitespace
    if f.len >= 2:
      let key = f[0].strip(chars = {':'})
      case key
      of "MemTotal":
        memTotal = try: f[1].parseInt except ValueError: -1
      of "MemAvailable":
        memAvail = try: f[1].parseInt except ValueError: -1
      else: discard
  if memTotal < 0 or memAvail < 0: return (false, 0, 0)
  (true, (memTotal - memAvail).float / 1048576.0,
   memTotal.float / 1048576.0)

proc parseMediaLines*(outp: string): (bool, bool, string) =
  ## (found, playing, label) from playerctl -a metadata output.
  var playingLine, pausedLine: string
  for line in outp.splitLines:
    if playingLine.len == 0 and line.startsWith("Playing\t"):
      playingLine = line
    if pausedLine.len == 0 and line.startsWith("Paused\t"):
      pausedLine = line
  let (line, isPlaying) =
    if playingLine.len > 0: (playingLine, true)
    elif pausedLine.len > 0: (pausedLine, false)
    else: return (false, false, "")
  let parts = line.split('\t')
  let artist = if parts.len > 1: parts[1].strip() else: ""
  let title = if parts.len > 2: parts[2].strip() else: ""
  if title.len == 0: return (false, false, "")
  (true, isPlaying,
   if artist.len == 0: title else: artist & " — " & title)

# --- weather ------------------------------------------------------------------

type WeatherKind* = enum
  wxSun, wxPartly, wxCloud, wxRain, wxSnow, wxStorm, wxFog

proc weatherKind*(code: string): WeatherKind =
  case code
  of "113": wxSun
  of "116": wxPartly
  of "143", "248": wxFog
  of "179", "225", "227", "230", "329", "332", "335", "338", "350", "365",
     "367": wxSnow
  of "200", "386", "389", "392", "395", "398": wxStorm
  of "176", "263", "266", "269", "272", "275", "278", "281", "284", "293",
     "296", "299", "302", "305", "308", "311", "314", "317", "320", "353",
     "356", "359", "362", "368": wxRain
  else: wxCloud

const wxUrl = "https://wttr.in/46.0646,-118.3430?format=j1"

var wxChan*: Channel[string]

proc wxWorker*() {.thread.} =
  ## "tempF<TAB>kindOrd" every 10 minutes; last good kept by caller.
  while true:
    try:
      let outp = execProcess(findExe("curl"),
                             args = ["-s", "--max-time", "8", wxUrl],
                             options = {})
      if outp.len > 0:
        let j = outp.parseJson()
        let cur = j["current_condition"][0]
        let temp = cur["temp_F"].getStr("")
        let kind = weatherKind(cur["weatherCode"].getStr(""))
        if temp.len > 0:
          wxChan.send(temp & "\t" & $ord(kind))
    except CatchableError:
      discard
    sleep(10 * 60 * 1000)

# --- polls (cached like the old bar) -------------------------------------------

var
  havePrevCpu = false
  prevIdle, prevTotal: uint64
  gpuTs = -100.0
  gpuTempCache, gpuUtilCache: string
  ssidTs = -100.0
  ssidCache: string

proc primeCpu*() =
  ## First sample only primes the delta (first tick has no number).
  let line = try: readOrEmpty("/proc/stat").splitLines[0]
             except CatchableError: ""
  let (ok, idle, total) = parseCpuLine(line)
  if ok:
    prevIdle = idle
    prevTotal = total
    havePrevCpu = true

proc cpuPct*(): uint64 =
  let line = try: readOrEmpty("/proc/stat").splitLines[0]
             except CatchableError: ""
  let (ok, idle, total) = parseCpuLine(line)
  if not ok: return 0
  if havePrevCpu: result = cpuPctFrom(idle, total, prevIdle, prevTotal)
  prevIdle = idle
  prevTotal = total
  havePrevCpu = true

proc memStats*(): (bool, float, float) =
  parseMemInfo(readOrEmpty("/proc/meminfo"))

proc cpuTemp*(): string =
  for k in walkDir("/sys/class/hwmon"):
    let nf = k.path / "name"
    if k.kind in [pcDir, pcLinkToDir] and fileExists(nf) and
       readOrEmpty(nf).strip() in ["k10temp", "coretemp", "zenpower"]:
      let v = readOrEmpty(k.path / "temp1_input").strip()
      if v.len > 0:
        try: return $round(parseFloat(v) / 1000.0).int
        except ValueError: discard
  ""

proc gpuStats*(): (string, string) =
  let now = getTime().toUnixFloat()
  if now - gpuTs >= 5:
    let outp = sh("nvidia-smi",
                  "--query-gpu=temperature.gpu,utilization.gpu",
                  "--format=csv,noheader,nounits")
    (gpuTempCache, gpuUtilCache) = csvIntPair(outp)
    gpuTs = now
  (gpuTempCache, gpuUtilCache)

proc wifiSsid(): string =
  let now = getTime().toUnixFloat()
  if now - ssidTs >= 15:
    ssidCache = ""
    for line in sh("nmcli", "-t", "-f", "active,ssid",
                   "dev", "wifi").splitLines:
      if line.startsWith("yes:"):
        ssidCache = line[4 .. ^1]
        break
    ssidTs = now
  ssidCache

proc netState*(): (string, string) =
  ## (kind, label); kind: wired | wifi | none
  var devs: seq[string]
  for k in walkDir("/sys/class/net"):
    if k.kind in [pcFile, pcDir, pcLinkToFile, pcLinkToDir]:
      devs.add k.path.splitPath().tail
  devs.sort()
  for d in devs:
    if d == "lo": continue
    if d.startsWith("virbr") or d.startsWith("docker") or
       d.startsWith("br-") or d.startsWith("veth") or
       d.startsWith("tun") or d.startsWith("tap"): continue
    let p = "/sys/class/net/" & d
    if readOrEmpty(p / "operstate").strip() == "up" and
       readOrEmpty(p / "carrier").strip() == "1":
      if dirExists(p / "wireless") or fileExists(p / "wireless"):
        var ssid = wifiSsid()
        if ssid.len == 0: ssid = d.toUpper()
        return ("wifi", ssid)
      return ("wired", "ETH")
  ("none", "")

proc volState*(): (bool, string) =
  ## (muted, pct); pct "" when no sink exists.
  let muted = sh("pactl", "get-sink-mute", "@DEFAULT_SINK@").endsWith("yes")
  let pct = percentValue(sh("pactl", "get-sink-volume", "@DEFAULT_SINK@"))
  (muted, pct)

proc mediaState*(): (bool, bool, string) =
  let fmt = "{{status}}\t{{artist}}\t{{title}}"
  parseMediaLines(sh("playerctl", "-a", "metadata", "-f", fmt))

# --- block assembly -------------------------------------------------------------

type
  ColorRole* = enum
    crText, crMuted, crAccent, crAccent2, crDanger

  TextPart* = object
    text*: string
    role*: ColorRole
    bold*: bool

  BlockKind* = enum
    bkMedia, bkCpu, bkTemp, bkGpu, bkMemory, bkNetwork, bkVolume,
    bkWeather, bkDate, bkClock

  StatusBlock* = object
    kind*: BlockKind
    name*: string          ## old i3bar instance name (media/date/volume)
    parts*: seq[TextPart]

proc assembleBlocks*(wxTemp: string, wxKind: WeatherKind,
                     hasWx: bool): seq[StatusBlock] =
  ## The old per-second block line as data (order preserved).
  let (mdOk, playing, label) = mediaState()
  if mdOk:
    result.add StatusBlock(kind: bkMedia, name: "media", parts: @[
      TextPart(text: (if playing: "play" else: "pause"),
               role: (if playing: crAccent else: crMuted)),
      TextPart(text: truncateRunes(label, 40),
               role: (if playing: crText else: crMuted))])
  result.add StatusBlock(kind: bkCpu, name: "cpu", parts: @[
    TextPart(text: "cpu", role: crAccent2),
    TextPart(text: $cpuPct() & "%", role: crText)])
  let t = cpuTemp()
  if t.len > 0:
    result.add StatusBlock(kind: bkTemp, name: "temp", parts: @[
      TextPart(text: "temp", role: crAccent2),
      TextPart(text: t & "°",
               role: (if t.parseInt >= 75: crDanger else: crText))])
  let (gtemp, gutil) = gpuStats()
  if gtemp.len > 0:
    result.add StatusBlock(kind: bkGpu, name: "gpu", parts: @[
      TextPart(text: "gpu", role: crAccent2),
      TextPart(text: gtemp & "°",
               role: (if gtemp.parseInt >= 80: crDanger else: crText)),
      TextPart(text: gutil & "%", role: crMuted)])
  let (memOk, used, total) = memStats()
  if memOk:
    result.add StatusBlock(kind: bkMemory, name: "memory", parts: @[
      TextPart(text: "ram", role: crAccent2),
      TextPart(text: formatFloat(used, ffDecimal, 1) & "G", role: crText),
      TextPart(text: "/" & $int(round(total)) & "G", role: crMuted)])
  let (kind, netLabel) = netState()
  case kind
  of "wired":
    result.add StatusBlock(kind: bkNetwork, name: "network", parts: @[
      TextPart(text: "network", role: crAccent2),
      TextPart(text: netLabel, role: crMuted)])
  of "wifi":
    result.add StatusBlock(kind: bkNetwork, name: "network", parts: @[
      TextPart(text: "wifi", role: crAccent2),
      TextPart(text: truncateRunes(netLabel, 12), role: crMuted)])
  else:
    result.add StatusBlock(kind: bkNetwork, name: "network", parts: @[
      TextPart(text: "offline", role: crDanger),
      TextPart(text: "offline", role: crDanger)])
  let (muted, pct) = volState()
  if muted:
    result.add StatusBlock(kind: bkVolume, name: "volume", parts: @[
      TextPart(text: "voloff", role: crDanger),
      TextPart(text: "MUTE", role: crDanger)])
  elif pct.len == 0:
    result.add StatusBlock(kind: bkVolume, name: "volume", parts: @[
      TextPart(text: "voloff", role: crMuted),
      TextPart(text: "--", role: crMuted)])
  else:
    result.add StatusBlock(kind: bkVolume, name: "volume", parts: @[
      TextPart(text: (if pct.parseInt < 40: "vollo" else: "volhi"),
               role: crAccent2),
      TextPart(text: pct & "%", role: crText)])
  if hasWx and wxTemp.len > 0:
    result.add StatusBlock(kind: bkWeather, name: "weather", parts: @[
      TextPart(text: "wx" & $ord(wxKind), role: crAccent2),
      TextPart(text: wxTemp & "°F", role: crText)])
  let nowT = getTime()
  let dateStr = nowT.format("ddd MMM dd")
  var timeStr = nowT.format("hh:mm tt")
  if timeStr.startsWith("0"): timeStr = timeStr[1 .. ^1]
  result.add StatusBlock(kind: bkDate, name: "date", parts: @[
    TextPart(text: "calendar", role: crMuted),
    TextPart(text: dateStr, role: crMuted)])
  result.add StatusBlock(kind: bkClock, name: "clock", parts: @[
    TextPart(text: "clock", role: crAccent),
    TextPart(text: timeStr, role: crText, bold: true)])

# --- click actions (old clicks.nim) -------------------------------------------

const strawberryId* = "org.strawberrymusicplayer.strawberry"

proc openStrawberry*() =
  for id in ["strawberry", strawberryId]:
    if findWindow(id):
      discard sh("swaymsg", "[app_id=\"" & id & "\"] focus")
      return
  if findExe("strawberry").len > 0:
    spawnDetached("strawberry")
  else:
    spawnDetached("flatpak run " & strawberryId)

proc openCalcurse*() =
  if findWindow("calcurse"):
    discard sh("swaymsg", "[app_id=\"calcurse\"] focus")
  else:
    spawnDetached("kitty --class calcurse -e calcurse")

proc mediaClick*(button: int) =
  ## 1 left, 3 right, 4 wheel-up, 5 wheel-down (swaybar numbering).
  case button
  of 1: openStrawberry()
  of 3: discard sh("playerctl", "play-pause")
  of 4: discard sh("playerctl", "next")
  of 5: discard sh("playerctl", "previous")
  else: discard

proc volumeClick*(button: int) =
  case button
  of 1: discard sh("pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle")
  of 4: discard sh("pactl", "set-sink-volume", "@DEFAULT_SINK@", "+5%")
  of 5: discard sh("pactl", "set-sink-volume", "@DEFAULT_SINK@", "-5%")
  else: discard

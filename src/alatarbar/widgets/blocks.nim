## Status block widgets: one widget per applet, each an island
## with its own refresh cadence (ellipse timer system). Static
## labels do not tick; clocks tick 1 s wall-aligned; cpu/memory/
## volume/media poll at 1 s; gpu at its 5 s cache cadence;
## weather repaints on arrival (wxVer) with a 60 s fallback.
## Click/wheel handling is polled inside each island body
## (hover/wheel interests note on the island region).

import std/[math, strutils, times]
import chroma
import ellipse/ui/widgets
import ../[appState, collectors, util]
import ./common

const statusTextSize = 14'f32

proc blockShell(id: WidgetId; glyph: IconGlyph; glyphMuted: bool;
                parts: seq[collectors.TextPart]): WidgetNode =
  var kids: seq[WidgetNode]
  kids.add Icon(glyph, size = 16'f32, muted = glyphMuted)
  for i, part in parts:
    kids.add textRun(childId($id, "run" & $i), part.text, part.role,
                     part.bold)
  # anonymous row (no id) + explicit width: an id would wrap the
  # row in a cached NoDeps region whose placeholder width goes
  # stale when a label changes length (text then paints under the
  # next block). Width: icon 16 + per part (run box + gap).
  var w = 16'f32
  for part in parts:
    w += textWidth(part.text, statusTextSize) + 2 + 6
  Row(kids, gap = 6'px, align = AlignCenter, width = px(w),
      height = px(24))

proc blockInput(id: WidgetId; kind: collectors.BlockKind) =
  ## One-frame input edges while hovered (old swaybar numbering:
  ## 1 left, 3 right, 4 wheel-up, 5 wheel-down).
  if not hovered(id): return
  let wheelY = input.wheel().y
  let btn =
    if input.pressedButton() == PointerButton.Left: 1
    elif input.pressedButton() == PointerButton.Right: 3
    elif wheelY > 0: 4
    elif wheelY < 0: 5
    else: 0
  if btn == 0: return
  case kind
  of bkMedia: collectors.mediaClick(btn)
  of bkVolume: collectors.volumeClick(btn)
  of bkDate:
    if btn == 1: collectors.openCalcurse()
  else: discard

proc blockWidth*(b: collectors.StatusBlock): float32 =
  ## icon (16) + gap + runs, at status size. Used by the bar's
  ## width budget (narrow outputs drop blocks from the left).
  result = 16'f32 + 6
  for i in 1 ..< b.parts.len:
    result += textWidth(b.parts[i].text, statusTextSize) + 6

widget MediaBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/block-media"), every(initDuration(seconds = 1))):
    let (found, playing, label) = collectors.mediaState()
    if not found:
      WidgetNode()
    else:
      let node = blockShell(widgetId("bar/block-media"),
        (if playing: IconPlay else: IconPause), not playing, @[
          TextPart(text: util.truncateRunes(label, 40),
                   role: (if playing: crText else: crMuted))])
      blockInput(widgetId("bar/block-media"), bkMedia)
      node

widget CpuBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/block-cpu"), every(initDuration(seconds = 1))):
    let node = blockShell(widgetId("bar/block-cpu"), IconCpu, false, @[
      TextPart(text: $collectors.cpuPct() & "%", role: crText)])
    blockInput(widgetId("bar/block-cpu"), bkCpu)
    node

widget TempBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/block-temp"), every(initDuration(seconds = 2))):
    let t = collectors.cpuTemp()
    if t.len == 0:
      WidgetNode()
    else:
      let node = blockShell(widgetId("bar/block-temp"),
        IconThermometer, false, @[
          TextPart(text: t & "°",
                   role: (if t.parseInt >= 75: crDanger else: crText))])
      blockInput(widgetId("bar/block-temp"), bkTemp)
      node

widget GpuBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/block-gpu"), every(initDuration(seconds = 5))):
    let (gtemp, gutil) = collectors.gpuStats()
    if gtemp.len == 0:
      WidgetNode()
    else:
      let node = blockShell(widgetId("bar/block-gpu"), IconFlame, false, @[
        TextPart(text: gtemp & "°",
                 role: (if gtemp.parseInt >= 80: crDanger else: crText)),
        TextPart(text: gutil & "%", role: crMuted)])
      blockInput(widgetId("bar/block-gpu"), bkGpu)
      node

widget MemoryBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/block-memory"), every(initDuration(seconds = 1))):
    let (ok, used, total) = collectors.memStats()
    if not ok:
      WidgetNode()
    else:
      let node = blockShell(widgetId("bar/block-memory"),
        IconMemoryStick, false, @[
          TextPart(text: formatFloat(used, ffDecimal, 1) & "G",
                   role: crText),
          TextPart(text: "/" & $int(round(total)) & "G", role: crMuted)])
      blockInput(widgetId("bar/block-memory"), bkMemory)
      node

widget NetworkBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/block-network"), every(initDuration(seconds = 2))):
    let (kind, netLabel) = collectors.netState()
    let node = case kind
      of "wired":
        blockShell(widgetId("bar/block-network"), IconCable, true, @[
          TextPart(text: netLabel, role: crMuted)])
      of "wifi":
        blockShell(widgetId("bar/block-network"), IconWifi, true, @[
          TextPart(text: util.truncateRunes(netLabel, 12),
                   role: crMuted)])
      else:
        blockShell(widgetId("bar/block-network"), IconWifiOff, true, @[
          TextPart(text: "offline", role: crDanger)])
    blockInput(widgetId("bar/block-network"), bkNetwork)
    node

widget VolumeBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/block-volume"), every(initDuration(seconds = 1))):
    let (muted, pct) = collectors.volState()
    let (glyph, glyphMuted, parts) =
      if muted:
        (IconVolumeX, true, @[
          TextPart(text: "MUTE", role: crDanger)])
      elif pct.len == 0:
        (IconVolumeX, true, @[
          TextPart(text: "--", role: crMuted)])
      else:
        ((if pct.parseInt < 40: IconVolume1 else: IconVolume2), false, @[
          TextPart(text: pct & "%", role: crText)])
    let node = blockShell(widgetId("bar/block-volume"), glyph,
                          glyphMuted, parts)
    blockInput(widgetId("bar/block-volume"), bkVolume)
    node

proc weatherIcon(kind: collectors.WeatherKind): IconGlyph =
  case kind
  of wxSun: IconSun
  of wxPartly: IconCloudSun
  of wxCloud: IconCloud
  of wxRain: IconCloudRain
  of wxSnow: IconSnowflake
  of wxStorm: IconCloudLightning
  of wxFog: IconCloudFog

widget WeatherBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  watches s.wxVer
  island(widgetId("bar/block-weather"), every(initDuration(seconds = 60))):
    if not s.hasWx:
      WidgetNode()
    else:
      let node = blockShell(widgetId("bar/block-weather"),
        weatherIcon(s.wxKind), false, @[
          TextPart(text: s.wxTemp & "°F", role: crText)])
      blockInput(widgetId("bar/block-weather"), bkWeather)
      node

widget DateBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/block-date"),
         every(initDuration(seconds = 60), wall = true)):
    let node = blockShell(widgetId("bar/block-date"), IconCalendar, true, @[
      TextPart(text: getTime().format("ddd MMM dd"), role: crMuted)])
    blockInput(widgetId("bar/block-date"), bkDate)
    node

widget ClockBlock(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/block-clock"),
         every(initDuration(seconds = 1), wall = true)):
    var timeStr = getTime().format("hh:mm tt")
    if timeStr.startsWith("0"): timeStr = timeStr[1 .. ^1]
    let node = blockShell(widgetId("bar/block-clock"), IconClock, false, @[
      TextPart(text: timeStr, role: crText, bold: true)])
    blockInput(widgetId("bar/block-clock"), bkClock)
    node

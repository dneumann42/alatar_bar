import std/[math, options, os, sets, strutils, unittest]
import sdl3
import chroma
import ellipse/ui/widgets
import ellipse/platform/video
import alatarbar/[appState, attach, barActions, buttons, collectors,
                  controls, settingsState, swaycontrols, swayipc, theme,
                  util]
import alatarbar/tray/icons as trayIconsMod
import alatarbar/widgets/barRoot

suite "wallust theme":
  test "bar-theme vars parse":
    let v = theme.parseWallustVars("""
set $bar_flat     #000000
set $bar_bg       #112233d9
set $surface      #445566
set $text         #aabbcc
set $muted        #778899
set $accent       #336699
set $accent2      #6699bb
set $inactive     #223344
set $urgent       #f38ba8
set $bogus        not-a-color
# comment line
set $onlytwo      #fff
""")
    check v.haveBg and v.haveSurface and v.haveText and v.haveAccent
    check v.haveUrgent
    check abs(v.accent.r - 0x33.float32 / 255) < 0.01
    check abs(v.bg.a - 0xd9.float32 / 255) < 0.01

  test "hex + contrasting ink":
    check theme.hexColor("#fff") == color(1, 1, 1)
    check theme.hexColor("nope").a == 0
    let onDark = theme.contrastingInk(color(0.05, 0.05, 0.08))
    check onDark == color(1, 1, 1)
    let onLight = theme.contrastingInk(color(0.95, 0.95, 0.9))
    check onLight == color(0, 0, 0)

  test "variant ids":
    check theme.wallustVariant() in theme.wallustVariantIds
    expect ValueError:
      theme.selectWallustVariant("bogus-variant")

suite "buttons config":
  test "subset parse with glyph escapes and attach":
    let cfg = buttons.parseButtons("""
button_width = 24
icon_height = 16
background = "#000000"

[[button]]
id = "settings"
side = "left"
glyph = "\uf013"
attach_command = '''/bin/true --attach "$@"'''

[[button]]
id = "term"
side = "right"
glyph = "\uf120"
command = "kitty"
""")
    check cfg.items.len == 2
    check cfg.items[0].id == "settings"
    check cfg.items[0].attachCommand.contains("--attach")
    check buttons.glyphCodepoint(cfg.items[0].glyph) == 0xF013
    let (found, glyph) = buttons.faGlyphIcon(cfg.items[0].glyph)
    check found and glyph == IconSettings
    check cfg.rightWidth == 24

suite "collectors parsers":
  test "cpu line + pct":
    let (ok, idle, total) = collectors.parseCpuLine(
      "cpu  100 0 50 800 20 5 5 0 0 0")
    check ok and idle == 820 and total == 980
    check collectors.cpuPctFrom(900, 1080, idle, total) == 20
    check collectors.parseCpuLine("bogus")[0] == false

  test "meminfo":
    let (ok, used, total) = collectors.parseMemInfo(
      "MemTotal:       16384 kB\nMemAvailable:    8192 kB\n")
    check ok and abs(total - 16384.0 / 1048576) < 0.001
    check abs(used - 8192.0 / 1048576) < 0.001

  test "csv/percent/media":
    check util.csvIntPair("57, 43") == ("57", "43")
    check util.csvIntPair("nope") == ("", "")
    check util.percentValue("front-left: 29491 / 45%") == "45"
    let (found, playing, label) = collectors.parseMediaLines(
      "Paused\tArtist B\tSong B\nPlaying\tArtist A\tSong A")
    check found and playing and label == "Artist A — Song A"

  test "weather codes":
    check collectors.weatherKind("113") == wxSun
    check collectors.weatherKind("116") == wxPartly
    check collectors.weatherKind("353") == wxRain
    check collectors.weatherKind("338") == wxSnow
    check collectors.weatherKind("389") == wxStorm
    check collectors.weatherKind("143") == wxFog
    check collectors.weatherKind("999") == wxCloud

suite "attach + cli":
  test "parseAttach + margins":
    let att = attach.parseAttach(
      @["--attach", "DP-1", "left", "48", "1920"])
    check att.attached and att.output == "DP-1" and att.inset == 48
    let (layer, w) = attach.dialogLayer("settings", 640, 720, att)
    check w == 640
    check layer.marginEnd == 1920 - 48 - 640
    let attR = attach.parseAttach(
      @["--attach", "HDMI-A-1", "right", "100", "2560"])
    let (layerR, _) = attach.dialogLayer("menu", 320, 300, attR)
    check layerR.marginEnd == 100

  test "parseCli modes":
    check parseCli(@[]).mode == modeBar
    check parseCli(@["--output", "DP-1", "--tray"]).trayHost
    check parseCli(@["settings"]).mode == modeSettings
    check parseCli(@["menu", "--attach", "DP-1", "left", "0", "1920"]).mode == modeMenu
    let tm = parseCli(@["tray-menu", ":1.42", "/StatusNotifierItem",
                       ":1.42", "--out", "DP-1"])
    check tm.mode == modeTrayMenu and tm.menuService == ":1.42"
    check tm.output == "DP-1"

suite "pactl parse":
  test "sinks with default":
    let nodes = controls.parsePactlNodes("""
Sink #1
	State: RUNNING
	Name: alsa_output.pci
	Description: Starship Controller
	Mute: no
	Volume: front-left: 29491 /  45% / -21.00 dB
Sink #2
	State: IDLE
	Name: alsa_output.usb
	Description: USB Headset
	Mute: yes
	Volume: front-left: 29491 /  70% / -9.00 dB
""", false, "alsa_output.usb")
    check nodes.len == 2
    check nodes[0].name == "alsa_output.pci"
    check nodes[0].volume == 45 and not nodes[0].preferred
    check nodes[1].muted and nodes[1].preferred

suite "settings state pure funcs":
  test "tv + primary detection":
    let outs = @[
      DisplayOutput(name: "DP-1", active: true, x: 0, y: 0,
                    width: 2560, height: 1440,
                    currentMode: swaycontrols.DisplayMode(width: 2560,
                                             height: 1440)),
      DisplayOutput(name: "HDMI-A-1", active: true, x: -3840, y: 0,
                    width: 3840, height: 2160,
                    currentMode: swaycontrols.DisplayMode(width: 3840,
                                             height: 2160))]
    check tvOutputName(outs) == "HDMI-A-1"
    check primaryOutputName(outs) == "DP-1"
    check portraitOutputName(outs) == ""
    let strandedOuts = @[DisplayOutput(name: "HDMI-A-2", active: true,
      x: 0, y: 0, width: 1920, height: 1080, transform: "normal")]
    check strandedPortraitOutputs(strandedOuts, @["HDMI-A-2"]) == @["HDMI-A-2"]
    let portraitOuts = @[DisplayOutput(name: "HDMI-A-2", active: true,
      x: -1080, y: -398, width: 1080, height: 1920, transform: "270")]
    check strandedPortraitOutputs(portraitOuts, @["HDMI-A-2"]).len == 0
    check strandedPortraitOutputs(outs, @["HDMI-A-2"]).len == 0
    check signalLabel(80) == "Excellent"
    check signalLabel(10) == "Weak"

# --- widget harness (gallery pattern) ------------------------------------------

const view = rect(0, 0, 1280, 720)

type Harness = object
  ui: WidgetUi
  s: AppState
  pointer: Vec2
  artist: Artist2D
  canvas: Canvas

proc frame(h: var Harness; input: WidgetInput) =
  h.ui.beginWidgets(view, view, input)
  let tree = h.ui.build:
    RootView(h.s)
  if h.artist != nil:
    h.artist.beginFrame()
    discard h.ui.gui.renderDamage(h.artist, h.canvas, tree,
      (if h.ui.theme.background.a >= 1: some(h.ui.theme.background)
       else: none(chroma.Color)))
    h.artist.endFrame()
  else:
    h.ui.gui.resolveOnly(tree)

proc idle(h: var Harness) =
  h.frame(WidgetInput(pointer: h.pointer))

proc settle(h: var Harness) =
  for i in 0 ..< 60:
    h.idle()
    if h.ui.gui.nextWake().isNone and not h.ui.gui.frameWanted(): break

proc center(h: Harness; key: string): Vec2 =
  let b = h.ui.gui.widgetBounds(widgetId(key))
  doAssert b.isSome, "no bounds for " & key
  b.get.xy + b.get.wh * 0.5'f32

proc click(h: var Harness; key: string) =
  let p = h.center(key)
  h.pointer = p
  h.frame(WidgetInput(pointer: p, pressed: some(p), held: true))
  h.frame(WidgetInput(pointer: p))

proc testState(mode: Mode): AppState =
  result = newAppState(CliConfig(mode: mode, output: "DP-1"))
  result.ipc = swayipc.newIpc("DP-1")
  result.trayIcons = trayIconsMod.newTrayIcons()
  result.blocks = @[
    StatusBlock(kind: bkCpu, name: "cpu", parts: @[
      TextPart(text: "cpu", role: crAccent2),
      TextPart(text: "12%", role: crText)]),
    StatusBlock(kind: bkClock, name: "clock", parts: @[
      TextPart(text: "clock", role: crAccent),
      TextPart(text: "9:12 PM", role: crText, bold: true)])]
  result.btnCfg = buttons.parseButtons("""
[[button]]
id = "settings"
side = "left"
glyph = "\uf013"
command = "true"
""")
  result.scr = settingsState.newState()

proc startHarness(mode: Mode): Harness =
  result.s = testState(mode)
  result.ui = newWidgetUi()
  result.ui.theme = darkWidgets()
  result.pointer = vec2(-1, -1)

proc ipcSeed(h: var Harness): bool =
  ## Give the bar fake workspaces through the real IPC state.
  h.s.ipc.workspaces = @[
    swayipc.Worksp(name: "1", output: "DP-1", focused: true),
    swayipc.Worksp(name: "2", output: "DP-1")]
  true

suite "widget builds":
  test "bar builds pills, buttons, toggle":
    var h = startHarness(modeBar)
    discard h.ipcSeed()
    h.idle(); h.settle()
    check h.ui.gui.widgetBounds(widgetId("bar/color-mode")).isSome
    check h.ui.gui.widgetBounds(widgetId("bar/ws.1")).isSome
    h.click("bar/ws.2")
    h.idle(); h.settle()

  test "settings builds sections and combos":
    var h = startHarness(modeSettings)
    h.idle(); h.settle()
    check h.ui.gui.widgetBounds(widgetId("settings/variant")).isSome
    check h.ui.gui.widgetBounds(widgetId("settings/dark")).isSome

suite "gpu paint":
  test "bar and settings paint panel pixels":
    doAssert initEllipseVideo(offscreen = true), $getError()
    defer: sdl3.quit()
    for mode in [modeBar, modeSettings]:
      var h = startHarness(mode)
      discard h.ipcSeed()
      h.artist = createArtist2D(nil, vec2(1280, 720))
      defer: h.artist.close()
      h.canvas = h.artist.createCanvas(1280, 720)
      let assets = currentSourcePath.parentDir / ".." /
        ".." / "ellipse" / "assets" / "fonts"
      h.ui.font = h.artist.loadWidgetFontData(
        readFile(assets / "inter" / "Inter-Regular.ttf"),
        [readFile(assets / "dejavu" / "DejaVuSans-Symbols.ttf")],
        icons = [readFile(assets / "lucide" / "lucide.ttf")])
      h.ui.gui.debug = false
      h.ui.theme = theme.wallustTheme(false)
      h.ui.gui.damageAll()
      h.idle(); h.settle()
      h.ui.gui.damageAll()
      h.idle()
      let pixels = h.artist.readPixels(h.canvas)
      var nonBg = 0
      var panelPx = 0
      let panel = h.ui.theme.panel
      for p in pixels:
        if p.a > 0: inc nonBg
        if abs(p.r.float32 / 255 - panel.r) < 0.02 and
           abs(p.g.float32 / 255 - panel.g) < 0.02 and
           abs(p.b.float32 / 255 - panel.b) < 0.02:
          inc panelPx
      check nonBg > 1000
      if mode == modeBar:
        # bar background tint carries the wallust alpha ($bar_bg)
        let expectA = int(h.ui.theme.background.a * 255)
        check abs(int(pixels[2 * 1280 + 2].a) - expectA) <= 2
        let pill = h.ui.gui.widgetBounds(widgetId("bar/ws.1")).get
        let pc = pixels[int(pill.y + pill.h / 2) * 1280 +
                        int(pill.x + pill.w / 2)]
        check pc.a > 0
      else:
        check panelPx > 100

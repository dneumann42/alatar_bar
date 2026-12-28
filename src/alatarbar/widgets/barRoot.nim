## Bar root composition: left buttons, workspace pills,
## status blocks (each its own island widget), tray row, right
## buttons, color toggle. No root fill — the surface is
## transparent and the wallpaper shows through.
## Width budget: the status group is pinned right and cut from
## its left on narrow outputs (old swaybar overflow rule), using
## block widths assembled once per second by the tick.

import std/[math, times]
import ellipse/ui/widgets
import ../[appState, barActions, collectors, menuView, settingsView,
        swayipc]
import ../tray/sni
import ./[blocks, common, launcher, pills, trayRow]

const barH* = 36'f32

widget BarSpacer() -> WidgetNode {.category = "bar", Region.}:
  # invisible by construction: transparent fill (a panel-colored
  # 1px box rendered as a line across the pills when the parent
  # solver placed it over them)
  box(WidgetId(), width = px(8), height = px(1), shrink = 0):
    fill(color(0, 0, 0, 0))

widget ColorToggle(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  island(widgetId("bar/color-mode"), every(initDuration(seconds = 1))):
    var hit = false
    let node = actionButton(widgetId("bar/color-mode"),
                            (if s.lightMode: "Light" else: "Dark"), hit,
                            width = px(72))
    if hit:
      s.toggleColorMode()
      s.lightMode = not s.lightMode
    node

widget BarApp(s: AppState) -> WidgetNode {.category = "bar", Region.}:
  # Bar background tint at the wallust alpha ($bar_bg, 85%): an
  # absolute-bounds paint enqueued first in this segment, under
  # all child widgets.
  currentUi().gui.paint(rect(0, 0, visible.w, barH),
                        PaintRect(fill: theme.background))
  # middle-click anywhere: back_and_forth (old bar.conf button2)
  if input.pressedButton() == PointerButton.Middle and not s.lastMiddle:
    s.ipc.runCommand("workspace back_and_forth")
  s.lastMiddle = input.pressedButton() == PointerButton.Middle

  # width budget
  var cost = 12'f32
  for btn in s.btnCfg.items: cost += 32'f32
  for w in s.ipc.workspaces:
    if w.output == s.cfg.output or w.output.len == 0 or w.urgent:
      cost += max(44'f32, textWidth(w.name, 14'f32) + 20)
  if s.ipc.modeName.len > 0 and s.ipc.modeName != "default":
    cost += textWidth(s.ipc.modeName, 14'f32) + 24
  if s.cfg.trayHost and s.host != nil:
    cost += float32(s.host.snapshot.len) * 30'f32
  cost += 72'f32
  var pre: seq[(collectors.BlockKind, float32)]
  var statusCost = 0'f32
  for blk in s.blocks:
    let bw = blocks.blockWidth(blk)
    statusCost += bw + 10
    pre.add (blk.kind, bw)
  let avail = visible.w - cost - 2'f32
  while pre.len > 0 and statusCost > avail:
    statusCost -= pre[0][1] + 10
    pre.delete(0)

  var kids: seq[WidgetNode]
  kids.add LeftButtons(s)
  kids.add WorkspacePills(s)
  kids.add BarSpacer().withSizing(grow = 1)
  for (kind, _) in pre:
    case kind
    of bkMedia: kids.add MediaBlock(s)
    of bkCpu: kids.add CpuBlock(s)
    of bkTemp: kids.add TempBlock(s)
    of bkGpu: kids.add GpuBlock(s)
    of bkMemory: kids.add MemoryBlock(s)
    of bkNetwork: kids.add NetworkBlock(s)
    of bkVolume: kids.add VolumeBlock(s)
    of bkWeather: kids.add WeatherBlock(s)
    of bkDate: kids.add DateBlock(s)
    of bkClock: kids.add ClockBlock(s)
  kids.add TrayRow(s)
  kids.add RightButtons(s)
  kids.add ColorToggle(s)
  # no explicit height: Row height is content-box, padding adds
  # outside it (28 content + 4+4 padding = barH exactly)
  # anonymous row (no id): an id would put a cached NoDeps region
  # between BarApp and its children, breaking the runtime's
  # placeholder patch chain — a child region that grows (tray
  # items arriving, workspaces appearing) would never reallocate
  # its following siblings and would paint underneath them
  Row(kids, gap = 6'px,
      align = AlignCenter,
      padding = Insets(left: 6'px, right: 6'px, top: 4'px,
                       bottom: 4'px))

widget RootView(s: AppState) -> WidgetNode {.category = "app", Region.}:
  var node: WidgetNode
  case s.cfg.mode
  of modeBar: node = BarApp(s)
  of modeSettings: node = SettingsApp(s)
  of modeMenu: node = MenuApp(s)
  of modeTrayMenu: node = TrayMenuApp(s)
  node

## Settings dialog window (renamed from Nomicon Settings):
## quick-settings built from stock ellipse widgets -- Sections,
## Buttons, IconButtons, Switch-style toggles, ComboBoxes and
## Sliders. Disclosure panels open under their row, inline.
## The Theme picker is gone (wallust is the only theme); the
## Wallust Variant picker stays and applies immediately.

import std/[math, sequtils, strutils]
import chroma
import ellipse/ui/widgets
import ./[appState, controls, settingsActions, settingsState]
import ./theme as barTheme

proc actionButton(id: WidgetId; label: string; fired: var bool;
                  selected = false; width = Length();
                  enabled = true): WidgetNode =
  var hit = false
  result = Button(id, label, selected = selected, width = width,
                  enabled = enabled):
    event Pressed:
      hit = true
  if hit: fired = true

proc dangerLabel(text: string): WidgetNode =
  currentUi().build:
    box(WidgetId(), width = px(textWidth(text, 13'f32) + 4),
        height = px(20), shrink = 0):
      textPaint(text, 13, theme.danger, insetArea(0, 0, 0, 0))

proc mutedLabel(text: string): WidgetNode =
  Label(text, size = 13, muted = true, height = 20)

widget SpacerBox() -> WidgetNode {.category = "settings", Region.}:
  box(WidgetId(), width = px(8), height = px(1), shrink = 0):
    fill(theme.panel)

proc spacer(): WidgetNode =
  SpacerBox().withSizing(grow = 1)

proc sourceRow(key, title, status: string; active: bool): tuple[node: WidgetNode, hit: bool] =
  var hit = false
  let node = actionButton(childId(key, "btn"),
                          (if status.len > 0: title & "  ·  " & status
                           else: title), hit, selected = active,
                          width = px(280))
  (node, hit)

proc monitorModesOf*(scr: settingsState.State): seq[settingsState.MonitorMode] =
  result = @[mmDual, mmSingle]
  if scr.mainOutput.canUseMainSmall: result.add mmMainSmall
  if scr.tvName.len > 0: result.add mmTvOnly

proc iconAction(id: WidgetId; glyph: IconGlyph; fired: var bool;
                selected = false): WidgetNode =
  var hit = false
  result = IconButton(id, glyph, selected = selected):
    event Pressed:
      hit = true
  if hit: fired = true

proc moreLink(s: AppState; key, label: string): WidgetNode =
  ## Old nomicon link rows: clicking dismisses the panel.
  var hit = false
  result = TextLink(childId("settings/links", key), label):
    event Pressed:
      hit = true
  if hit:
    s.scr.dismiss()
    s.bumpSettings()

proc serviceRowNode(s: AppState; key, title, subtitle: string;
                    active: bool; panel: settingsState.Panel;
                    enabled: bool;
                    onToggle: proc (scr: settingsState.State)): WidgetNode =
  var tog = false
  var exp = false
  var kids: seq[WidgetNode]
  kids.add actionButton(childId(key, "btn"), title, tog,
                        selected = active, width = px(170),
                        enabled = enabled)
  kids.add mutedLabel(if enabled: subtitle else: "Loading…")
  kids.add spacer()
  kids.add iconAction(childId(key, "exp"),
                      (if s.scr.panel == panel: IconChevronUp
                       else: IconChevronDown), exp,
                      selected = s.scr.panel == panel)
  if tog:
    onToggle(s.scr)
    s.bumpSettings()
  if exp:
    s.scr.setPanel(panel)
    s.bumpSettings()
  Row(kids, gap = 8'px, align = AlignCenter)

proc panelCard(s: AppState; title: string;
               rows: seq[WidgetNode]): WidgetNode =
  Card(title, column(rows, gap = 6'px))

proc plainRow(s: AppState; key, title, status: string; active: bool;
              onToggle: proc (scr: settingsState.State)): WidgetNode =
  var tog = false
  var kids: seq[WidgetNode]
  kids.add actionButton(childId(key, "btn"), title, tog,
                        selected = active, width = px(170))
  kids.add mutedLabel(status)
  if tog:
    onToggle(s.scr)
    s.bumpSettings()
  Row(kids, gap = 8'px, align = AlignCenter)

widget SettingsApp(s: AppState) -> WidgetNode {.category = "settings", Region.}:
  watches s.scrVer
  let scr = s.scr
  var rootNode: WidgetNode
  if scr == nil:
    rootNode = Label("Loading…", size = 16)
  else:
    if input.hasKey(Escape):
      s.quitRequested = true
    paint(widgetId("settings/root"), PaintRect(fill: theme.panel))
    var kids: seq[WidgetNode]
    kids.add Label("Settings", size = 22, height = 32)
    if scr.note.len > 0:
      kids.add mutedLabel(scr.note)
    # --- Appearance: wallust variant + dark style ---------------------
    var appearance: seq[WidgetNode]
    block:
      var labels: seq[string]
      for n in barTheme.wallustVariantNames: labels.add n
      let before = s.variantIdx.value
      let cell = s.variantIdx.bound(v):
        ComboBox(widgetId("settings/variant"),
                 "settings/variant", labels, v, width = 220)
      appearance.add Labeled("Wallust Variant", cell)
      if s.variantIdx.value != before and
         s.variantIdx.value in 0 ..< labels.len:
        try:
          barTheme.selectWallustVariant(barTheme.wallustVariantIds[s.variantIdx.value])
          scr.applyWallustVariant()
          scr.themeError = ""
        except CatchableError as e:
          scr.themeError = e.msg
        s.bumpSettings()
    if scr.themeError.len > 0:
      appearance.add dangerLabel(scr.themeError)
    block:
      var tog = false
      appearance.add actionButton(
        widgetId("settings/dark"),
        "Dark Style: " & (if scr.darkStyle: "On" else: "Off"), tog,
        selected = scr.darkStyle, width = px(220))
      if tog:
        scr.toggleDarkStyle()
        s.bumpSettings()
    block:
      var tog = false
      appearance.add actionButton(
        widgetId("settings/night"),
        "Night Light: " & (if scr.nightLight: "On" else: "Off"), tog,
        selected = scr.nightLight, width = px(220))
      if tog:
        scr.toggleNightLight()
        s.bumpSettings()
    kids.add Section("Appearance", appearance)
    # --- Monitor ---------------------------------------------------------
    var monitor: seq[WidgetNode]
    if settingsDisplays in scr.pending:
      monitor.add mutedLabel("Loading…")
    elif scr.monitorName.len == 0 or scr.primaryName.len == 0:
      monitor.add mutedLabel("Unavailable")
    else:
      let modes = monitorModesOf(scr)
      var labels: seq[string]
      for m in modes: labels.add $m
      let cur = modes.find(scr.monitorMode)
      let before = s.monitorIdx.value
      if cur >= 0 and s.monitorIdx.value != cur and not s.monitorPicked:
        s.monitorIdx := cur
      let cell = s.monitorIdx.bound(v):
        ComboBox(widgetId("settings/monitor"),
                 "settings/monitor", labels, v, width = 220)
      monitor.add Labeled("Monitor Mode", cell)
      if s.monitorIdx.value != before and not s.monitorSyncing:
        s.monitorPicked = true
        scr.selectMonitorMode(modes[s.monitorIdx.value])
        s.bumpSettings()
    if scr.monitorError.len > 0:
      monitor.add dangerLabel(scr.monitorError)
    kids.add Section("Monitor", monitor)
    # --- Network -----------------------------------------------------------
    var network: seq[WidgetNode]
    network.add serviceRowNode(s, "wifi", "Wi-Fi", scr.wifiSubtitle,
      scr.wifiOn, panelWifi, settingsWifi notin scr.pending,
      toggleWifi)
    if scr.panel == panelWifi:
      var rows: seq[WidgetNode]
      if scr.networks.len == 0 and scr.note.len == 0:
        rows.add mutedLabel("No networks found.")
      var picked = ""
      for n in scr.networks:
        let (node, hit) = sourceRow("net." & n.ssid, n.ssid,
                                    signalLabel(n.signal), n.connected)
        rows.add node
        if hit: picked = n.ssid
      if picked.len > 0:
        scr.connectNetwork(picked)
        s.bumpSettings()
      rows.add moreLink(s, "wifi.more", "All Networks…")
      network.add panelCard(s, "Wi-Fi Networks", rows)
    network.add serviceRowNode(s, "wired", "Wired", scr.wiredSubtitle,
      scr.wiredOn, panelWired, settingsWired notin scr.pending,
      toggleWired)
    if scr.panel == panelWired:
      var rows: seq[WidgetNode]
      rows.add mutedLabel(if scr.wiredName.len > 0:
                            "Connected: " & scr.wiredName
                          else: "No wired connection.")
      rows.add moreLink(s, "wired.settings", "Wired Settings…")
      network.add panelCard(s, "Wired", rows)
    network.add serviceRowNode(s, "bt", "Bluetooth", scr.btSubtitle,
      scr.btOn, panelBluetooth, settingsBluetooth notin scr.pending,
      toggleBluetooth)
    if scr.panel == panelBluetooth:
      var rows: seq[WidgetNode]
      if not scr.btOn:
        if scr.note.len == 0: rows.add mutedLabel("Bluetooth is off.")
      else:
        var toggledAddr = ""
        for d in scr.btDevices:
          let status =
            if d.connected:
              (if d.battery > 0: $d.battery & "% Connected"
               else: "Connected")
            else: "Paired"
          let (node, hit) = sourceRow("dev." & d.address, d.name,
                                      status, d.connected)
          rows.add node
          if hit: toggledAddr = d.address
        if toggledAddr.len > 0:
          scr.toggleDevice(toggledAddr)
          s.bumpSettings()
      rows.add moreLink(s, "bt.settings", "Bluetooth Settings…")
      network.add panelCard(s, "Bluetooth Devices", rows)
    block:
      var tog = false
      network.add plainRow(s, "airplane", "Airplane Mode",
        if scr.airplane: "On" else: "Off", scr.airplane, toggleAirplane)
      discard tog
    kids.add Section("Network", network)
    # --- Sound -------------------------------------------------------------
    var sound: seq[WidgetNode]
    block:
      let ready = settingsOutput notin scr.pending
      var tog = false
      var exp = false
      var rowKids: seq[WidgetNode]
      rowKids.add actionButton(widgetId("settings/sound.btn"), "Sound",
        tog, selected = not scr.defaultSink.muted, width = px(140),
        enabled = ready)
      rowKids.add mutedLabel(if ready: scr.sinkSubtitle else: "Loading…")
      rowKids.add spacer()
      rowKids.add iconAction(widgetId("settings/sound.exp"),
        (if scr.panel == panelOutput: IconChevronUp
         else: IconChevronDown), exp,
        selected = scr.panel == panelOutput)
      sound.add Row(rowKids, gap = 8'px, align = AlignCenter)
      if tog: scr.toggleMute(); s.bumpSettings()
      if exp: scr.setPanel(panelOutput); s.bumpSettings()
      var volKids: seq[WidgetNode]
      volKids.add mutedLabel("Volume")
      let before = s.volumeCell.value
      let sliderNode = s.volumeCell.bound(v):
        Slider(widgetId("settings/volume"), "settings/volume", v,
               minimum = 0.0, maximum = 1.0, width = 240'f32,
               enabled = ready and not scr.defaultSink.muted)
      volKids.add sliderNode
      volKids.add Label($int(round(s.volumeCell.value * 100)) & "%",
                        size = 13, height = 20)
      sound.add Row(volKids, gap = 8'px, align = AlignCenter)
      if input.held():
        s.volHeld = true
      elif s.volHeld:
        s.volHeld = false
        if s.volumeCell.value != before:
          scr.setSinkVolume(int(round(s.volumeCell.value * 100)))
          s.bumpSettings()
      if scr.panel == panelOutput:
        var rows: seq[WidgetNode]
        var picked = ""
        for node in scr.sinks:
          let label = if node.description.len > 0: node.description
                      else: node.name
          let status = if node.muted: "Muted" else: $node.volume & "%"
          let (rn, hit) = sourceRow("out." & node.name, label, status,
                                    node.preferred)
          rows.add rn
          if hit: picked = node.name
        if picked.len > 0:
          scr.selectSink(picked)
          s.bumpSettings()
        sound.add panelCard(s, "Audio Outputs", rows)
    block:
      let ready = settingsInput notin scr.pending
      var tog = false
      var exp = false
      var rowKids: seq[WidgetNode]
      rowKids.add actionButton(widgetId("settings/mic.btn"), "Input",
        tog, selected = not scr.defaultSource.muted, width = px(140),
        enabled = ready)
      rowKids.add mutedLabel(if ready: scr.micSubtitle else: "Loading…")
      rowKids.add spacer()
      rowKids.add iconAction(widgetId("settings/mic.exp"),
        (if scr.panel == panelInput: IconChevronUp
         else: IconChevronDown), exp,
        selected = scr.panel == panelInput)
      sound.add Row(rowKids, gap = 8'px, align = AlignCenter)
      if tog: scr.toggleMicMute(); s.bumpSettings()
      if exp: scr.setPanel(panelInput); s.bumpSettings()
      var micKids: seq[WidgetNode]
      micKids.add mutedLabel("Mic")
      let before = s.micCell.value
      let sliderNode = s.micCell.bound(v):
        Slider(widgetId("settings/mic"), "settings/mic", v,
               minimum = 0.0, maximum = 1.0, width = 240'f32,
               enabled = ready and not scr.defaultSource.muted)
      micKids.add sliderNode
      micKids.add Label($int(round(s.micCell.value * 100)) & "%",
                        size = 13, height = 20)
      sound.add Row(micKids, gap = 8'px, align = AlignCenter)
      if input.held():
        s.micHeld = true
      elif s.micHeld:
        s.micHeld = false
        if s.micCell.value != before:
          scr.setMicVolume(int(round(s.micCell.value * 100)))
          s.bumpSettings()
      if scr.panel == panelInput:
        var rows: seq[WidgetNode]
        var picked = ""
        for node in scr.sources:
          let label = if node.description.len > 0: node.description
                      else: node.name
          let status = if node.muted: "Muted" else: $node.volume & "%"
          let (rn, hit) = sourceRow("in." & node.name, label, status,
                                    node.preferred)
          rows.add rn
          if hit: picked = node.name
        if picked.len > 0:
          scr.selectSource(picked)
          s.bumpSettings()
        sound.add panelCard(s, "Audio Inputs", rows)
    kids.add Section("Sound", sound)
    # --- System --------------------------------------------------------------
    var system: seq[WidgetNode]
    block:
      var tog = false
      var exp = false
      var rowKids: seq[WidgetNode]
      rowKids.add actionButton(widgetId("settings/power.btn"),
        "Power Mode", tog,
        selected = scr.powerMode != pmBalanced, width = px(170))
      rowKids.add mutedLabel(powerLabel(scr.powerMode))
      rowKids.add spacer()
      rowKids.add iconAction(widgetId("settings/power.exp"),
        (if scr.panel == panelPower: IconChevronUp
         else: IconChevronDown), exp, selected = scr.panel == panelPower)
      system.add Row(rowKids, gap = 8'px, align = AlignCenter)
      if tog: scr.togglePower(); s.bumpSettings()
      if exp: scr.setPanel(panelPower); s.bumpSettings()
      if scr.panel == panelPower:
        var rows: seq[WidgetNode]
        var pickedMode: PowerMode
        var havePick = false
        for mode in PowerMode:
          let (rn, hit) = sourceRow("mode." & $mode, powerLabel(mode),
                                    "", scr.powerMode == mode)
          rows.add rn
          if hit: pickedMode = mode; havePick = true
        if havePick:
          scr.pickMode(pickedMode)
          s.bumpSettings()
        rows.add moreLink(s, "power.settings", "Power Settings…")
        system.add panelCard(s, "Power Mode", rows)
    block:
      var brightKids: seq[WidgetNode]
      brightKids.add mutedLabel("Brightness")
      let sink = s.brightCell.bound(v):
        Slider(widgetId("settings/bright"), "settings/bright", v,
               minimum = 0.0, maximum = 1.0, width = 240'f32)
      brightKids.add sink
      system.add Row(brightKids, gap = 8'px, align = AlignCenter)
    block:
      var tog = false
      system.add plainRow(s, "backlight", "Keyboard",
        scr.backlightLabel, scr.backlight > 0, cycleBacklight)
      discard tog
    block:
      var tog = false
      system.add plainRow(s, "wallpaper", "Wallpaper",
        "Shift+Super+W", false, switchWallpaper)
      discard tog
    block:
      var exp = false
      var rowKids: seq[WidgetNode]
      rowKids.add actionButton(widgetId("settings/bg.btn"),
        "Background", exp,
        selected = scr.panel == panelBackground, width = px(170))
      rowKids.add mutedLabel($scr.background.len &
        (if scr.background.len == 1: " App" else: " Apps"))
      system.add Row(rowKids, gap = 8'px, align = AlignCenter)
      if scr.panel == panelBackground:
        var rows: seq[WidgetNode]
        if scr.background.len == 0:
          rows.add mutedLabel("No background apps.")
        var gone = ""
        for app in scr.background:
          let (rn, hit) = sourceRow("app." & app, app, "Running", false)
          rows.add rn
          if hit: gone = app
        if gone.len > 0:
          scr.closeApp(gone)
          s.bumpSettings()
        rows.add moreLink(s, "app.settings", "App Settings…")
        system.add panelCard(s, "Background Apps", rows)
    kids.add Section("System", system)
    rootNode = column(kids, gap = 14'px,
      padding = Insets(left: 14'px, top: 12'px, right: 14'px,
                       bottom: 14'px), overflowY = OverflowMode.Auto)
  rootNode

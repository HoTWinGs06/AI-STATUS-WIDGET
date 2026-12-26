import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
  id: root

  // ---------------------------------------------------------------- paths ---

  function envText(name, fallback) {
    var value = Quickshell.env(name)
    if (value === undefined || value === null) return fallback
    var text = String(value)
    return text.length > 0 ? text : fallback
  }

  readonly property string home: envText("HOME", "/home")
  readonly property string runtimeDir: envText("XDG_RUNTIME_DIR", "/tmp/ai-traffic-light")
  readonly property string configPath: envText("AI_TRAFFIC_LIGHT_CONFIG", home + "/.config/ai-traffic-light/config.json")
  readonly property string statePath: envText("AI_TRAFFIC_LIGHT_STATE", home + "/.local/state/ai-traffic-light/state.json")
  readonly property string socketPath: envText("AI_TRAFFIC_LIGHT_SOCKET", runtimeDir + "/ai-traffic-light/status.sock")
  readonly property string hyprSignature: envText("HYPRLAND_INSTANCE_SIGNATURE", "")

  readonly property string fontFamily: "Noto Sans"

  // ------------------------------------------------------------- geometry ---

  readonly property bool compact: sizeMode === "compact"
  readonly property real housingW: compact ? 62 : 88
  readonly property real housingH: compact ? 150 : 214
  readonly property real pad: compact ? 28 : 36
  readonly property real canvasW: housingW + pad * 2
  readonly property real canvasH: housingH + pad * 2

  readonly property real cardPadX: 24
  readonly property real cardPadTop: 22
  readonly property real cardPadBottom: 26
  readonly property real tooltipW: 268
  readonly property real tooltipH: 150
  readonly property real tooltipCanvasW: tooltipW + cardPadX * 2
  readonly property real tooltipCanvasH: tooltipH + cardPadTop + cardPadBottom
  readonly property real menuW: 256
  readonly property real menuH: 380
  readonly property real menuCanvasW: menuW + cardPadX * 2
  readonly property real menuCanvasH: menuH + cardPadTop + cardPadBottom

  // ------------------------------------------------------------- settings ---

  property bool configReady: false
  property string sizeMode: "large"
  property string motionMode: "full"
  property real brightness: 1.0
  property bool alwaysOnTop: true
  property bool autostart: true
  property bool hidden: false
  property bool shuttingDown: false

  // ------------------------------------------------------------- position ---

  property bool stateReady: false
  property bool positionInitialized: false
  property var stateDoc: ({ version: 1, monitors: {} })
  property real housingX: 0
  property real housingY: 0
  property string positionMonitor: ""
  property int geometryRevision: 0

  readonly property var targetScreen: {
    var list = Quickshell.screens || []
    var first = null
    for (var i = 0; i < list.length; i++) {
      var screen = list[i]
      if (!screen || !screen.name || screen.name === "FALLBACK") continue
      if (!(Number(screen.width) > 1 && Number(screen.height) > 1)) continue
      if (first === null) first = screen
      if (screen.name === "eDP-1") return screen
    }
    return first
  }

  readonly property real screenW: targetScreen ? Number(targetScreen.width) : 0
  readonly property real screenH: targetScreen ? Number(targetScreen.height) : 0

  function validScreen(screen) {
    return !!screen && !!screen.name && screen.name !== "FALLBACK"
      && Number(screen.width) > 1 && Number(screen.height) > 1
  }

  function clampHousing(x, y, screen) {
    var px = Number(x)
    var py = Number(y)
    if (!isFinite(px)) px = 0
    if (!isFinite(py)) py = 0
    if (!validScreen(screen)) return { x: Math.round(px), y: Math.round(py) }
    var maxX = Math.max(0, Number(screen.width) - root.housingW)
    var maxY = Math.max(0, Number(screen.height) - root.housingH)
    return {
      x: Math.round(Math.max(0, Math.min(maxX, px))),
      y: Math.round(Math.max(0, Math.min(maxY, py)))
    }
  }

  function defaultPosition(screen) {
    return {
      x: Math.round(Math.max(0, Number(screen.width) - root.housingW - 34)),
      y: Math.round(Math.max(84, Number(screen.height) * 0.22))
    }
  }

  function rememberPosition(monitorName, x, y) {
    if (!monitorName) return
    var doc = root.stateDoc
    if (!doc || typeof doc !== "object") doc = { version: 1, monitors: {} }
    if (!doc.monitors || typeof doc.monitors !== "object") doc.monitors = {}
    doc.version = 1
    var nx = Math.round(x)
    var ny = Math.round(y)
    var existing = doc.monitors[monitorName]
    if (existing && Math.round(Number(existing.x)) === nx && Math.round(Number(existing.y)) === ny) return
    doc.monitors[monitorName] = { x: nx, y: ny }
    root.stateDoc = doc
    if (!root.stateReady) return
    try {
      stateFile.setText(JSON.stringify(doc, null, 2) + "\n")
    } catch (error) {
      console.log("ai-traffic-light: could not save state: " + error)
    }
  }

  function applyStoredPosition(screen) {
    if (!root.validScreen(screen)) return
    var monitors = root.stateDoc && root.stateDoc.monitors ? root.stateDoc.monitors : {}
    var stored = monitors[screen.name]
    var hasStored = !!stored && isFinite(Number(stored.x)) && isFinite(Number(stored.y))
    var raw = hasStored ? { x: Number(stored.x), y: Number(stored.y) } : root.defaultPosition(screen)
    var clamped = root.clampHousing(raw.x, raw.y, screen)
    root.housingX = clamped.x
    root.housingY = clamped.y
    root.positionMonitor = screen.name
    root.positionInitialized = true
    if (!hasStored || clamped.x !== Math.round(raw.x) || clamped.y !== Math.round(raw.y)) {
      root.rememberPosition(screen.name, clamped.x, clamped.y)
    }
  }

  function ensurePosition() {
    if (!root.configReady || !root.stateReady) return
    if (!root.validScreen(root.targetScreen)) return
    if (!root.positionInitialized) root.applyStoredPosition(root.targetScreen)
  }

  function clampCurrentPosition(persist) {
    if (!root.positionInitialized || !root.validScreen(root.targetScreen)) return
    var clamped = root.clampHousing(root.housingX, root.housingY, root.targetScreen)
    if (clamped.x !== root.housingX || clamped.y !== root.housingY) {
      root.housingX = clamped.x
      root.housingY = clamped.y
      if (persist) root.rememberPosition(root.targetScreen.name, clamped.x, clamped.y)
    }
  }

  function handleScreenGeometryChanged() {
    root.geometryRevision += 1
    if (!root.configReady || !root.stateReady) return
    if (!root.positionInitialized) {
      root.ensurePosition()
      return
    }
    root.clampCurrentPosition(true)
  }

  onTargetScreenChanged: {
    root.geometryRevision += 1
    if (!root.configReady || !root.stateReady) return
    if (!root.validScreen(root.targetScreen)) return
    if (!root.positionInitialized) root.applyStoredPosition(root.targetScreen)
    else if (root.positionMonitor !== root.targetScreen.name) {
      root.endDrag()
      root.applyStoredPosition(root.targetScreen)
    } else {
      root.clampCurrentPosition(true)
    }
  }

  Connections {
    target: root.targetScreen
    function onWidthChanged() { root.handleScreenGeometryChanged() }
    function onHeightChanged() { root.handleScreenGeometryChanged() }
  }

  // ------------------------------------------------------- config handling ---

  function sanitizeSize(value) {
    return value === "compact" ? "compact" : "large"
  }

  function sanitizeMotion(value) {
    return (value === "full" || value === "reduced" || value === "off") ? value : "full"
  }

  function sanitizeBrightness(value) {
    var n = Number(value)
    if (!isFinite(n)) return 1.0
    return Math.max(0.5, Math.min(1.0, Math.round(n * 100) / 100))
  }

  function applyConfigObject(object) {
    if (!object || typeof object !== "object") object = {}
    root.sizeMode = root.sanitizeSize(object.size)
    root.motionMode = root.sanitizeMotion(object.motion)
    root.brightness = root.sanitizeBrightness(object.brightness)
    root.alwaysOnTop = typeof object.alwaysOnTop === "boolean" ? object.alwaysOnTop : true
    root.autostart = typeof object.autostart === "boolean" ? object.autostart : true
    if (root.positionInitialized) root.clampCurrentPosition(true)
  }

  function applyConfigText(text) {
    var parsed = null
    try {
      parsed = JSON.parse(String(text || ""))
    } catch (error) {
      console.log("ai-traffic-light: config is not valid JSON; using defaults")
    }
    root.applyConfigObject(parsed)
  }

  function persistConfig() {
    if (!root.configReady) return
    var payload = {
      size: root.sizeMode,
      motion: root.motionMode,
      brightness: root.brightness,
      alwaysOnTop: root.alwaysOnTop,
      autostart: root.autostart
    }
    var text = JSON.stringify(payload, null, 2) + "\n"
    try {
      if (configFile.text() !== text) configFile.setText(text)
    } catch (error) {
      console.log("ai-traffic-light: could not save config: " + error)
    }
  }

  function setSize(value) {
    var next = root.sanitizeSize(String(value || ""))
    if (root.sizeMode !== next) {
      root.sizeMode = next
      if (root.positionInitialized) root.clampCurrentPosition(true)
    }
    root.persistConfig()
    return true
  }

  function setMotion(value) {
    var next = root.sanitizeMotion(String(value || ""))
    if (root.motionMode !== next) root.motionMode = next
    root.persistConfig()
    return true
  }

  function setBrightness(value) {
    root.brightness = root.sanitizeBrightness(value)
    root.persistConfig()
    return true
  }

  function previewBrightness(value) {
    root.brightness = root.sanitizeBrightness(value)
  }

  function boolValue(value) {
    if (value === true || value === 1) return true
    if (value === false || value === 0 || value === null || value === undefined) return false
    var text = String(value).trim().toLowerCase()
    return text === "true" || text === "on" || text === "1" || text === "yes"
  }

  function setAlwaysOnTop(value) {
    var next = root.boolValue(value)
    if (root.alwaysOnTop !== next) root.alwaysOnTop = next
    root.persistConfig()
    return true
  }

  function setAutostart(value) {
    var next = root.boolValue(value)
    if (root.autostart !== next) root.autostart = next
    root.persistConfig()
    return true
  }

  FileView {
    id: configFile
    path: root.configPath
    blockLoading: true
    watchChanges: true
    printErrors: false

    onLoaded: {
      root.applyConfigText(text())
      root.configReady = true
      root.ensurePosition()
    }

    onLoadFailed: {
      root.configReady = true
      root.applyConfigObject({})
      root.persistConfig()
      root.ensurePosition()
    }

    onFileChanged: reload()
  }

  FileView {
    id: stateFile
    path: root.statePath
    blockLoading: true
    printErrors: false

    onLoaded: {
      var parsed = null
      try {
        parsed = JSON.parse(String(text() || ""))
      } catch (error) {
        parsed = null
      }
      root.applyStateObject(parsed)
      root.stateReady = true
      root.ensurePosition()
    }

    onLoadFailed: {
      root.applyStateObject(null)
      root.stateReady = true
      root.ensurePosition()
    }
  }

  function applyStateObject(parsed) {
    var doc = { version: 1, monitors: {} }
    if (parsed && typeof parsed === "object") {
      if (parsed.monitors && typeof parsed.monitors === "object") doc.monitors = parsed.monitors
    }
    root.stateDoc = doc
    root.positionInitialized = false
  }

  // --------------------------------------------------------- adapter state ---

  property bool adapterOnline: false
  property var snapshot: null
  property string lastBoot: ""
  property int lastSeq: -1
  property string pluginVersion: ""
  property string appVersion: ""
  property int reconnectDelay: 250

  readonly property string liveState: (root.adapterOnline && root.snapshot
    && (root.snapshot.state === "working" || root.snapshot.state === "waiting" || root.snapshot.state === "ready"))
    ? root.snapshot.state : "ready"

  readonly property string displayMessage: (root.adapterOnline && root.snapshot && root.snapshot.message)
    ? root.snapshot.message : "OpenCode adapter offline — reconnecting…"

  readonly property string statusColor: !root.adapterOnline ? "#4f9f79"
    : root.liveState === "working" ? "#ff5e4e"
    : root.liveState === "waiting" ? "#ffcb4d" : "#3ee68b"

  readonly property string statusWord: !root.adapterOnline ? "Offline"
    : root.liveState === "working" ? "Working"
    : root.liveState === "waiting" ? "Waiting" : "Ready"

  readonly property string statusLabel: root.statusWord.toUpperCase()

  readonly property string detailLine: {
    if (!root.adapterOnline || !root.snapshot) return "Reconnecting to OpenCode…"
    var sessions = root.snapshot.sessions || {}
    var pending = root.snapshot.pending || {}
    var parts = []
    var permissions = Number(pending.permissions) || 0
    var forms = Number(pending.forms) || 0
    var working = Number(sessions.working) || 0
    if (permissions > 0) parts.push(permissions + (permissions === 1 ? " permission pending" : " permissions pending"))
    if (forms > 0) parts.push(forms + (forms === 1 ? " question pending" : " questions pending"))
    if (working > 0) parts.push(working + (working === 1 ? " working session" : " working sessions"))
    if (parts.length === 0) parts.push("No active sessions")
    return parts.join(" · ")
  }

  function clipText(value, maxLength) {
    var text = value === undefined || value === null ? "" : String(value)
    text = text.replace(/[\u0000-\u001f\u007f]+/g, " ").replace(/\s+/g, " ").trim()
    if (text.length > maxLength) text = text.slice(0, maxLength - 1).trimEnd() + "…"
    return text
  }

  function countValue(value, fallback) {
    var n = Number(value)
    if (!isFinite(n) || n < 0) return fallback
    return Math.min(9999, Math.round(n))
  }

  function defaultMessageForState(state) {
    if (state === "working") return "Working…"
    if (state === "waiting") return "Waiting for your input…"
    return "Ready for your next prompt."
  }

  function handleAdapterLine(line) {
    var text = String(line || "").trim()
    if (!text) return
    var message = null
    try {
      message = JSON.parse(text)
    } catch (error) {
      return
    }
    if (!message || typeof message !== "object") return
    if (Number(message.v) !== 1) return
    if (message.type && message.type !== "snapshot") return
    var state = String(message.state || "")
    if (state !== "working" && state !== "waiting" && state !== "ready") return

    var boot = typeof message.boot === "string" ? message.boot.slice(0, 64) : ""
    var seq = Number(message.seq)
    if (!isFinite(seq)) seq = 0
    seq = Math.floor(seq)
    if (root.adapterOnline) {
      if (boot && boot === root.lastBoot && seq <= root.lastSeq) return
      if (!boot && seq <= root.lastSeq) return
    }

    var wasOnline = root.adapterOnline
    var previousState = root.liveState
    var rawSessions = message.sessions && typeof message.sessions === "object" ? message.sessions : {}
    var rawPending = message.pending && typeof message.pending === "object" ? message.pending : {}
    var clean = {
      v: 1,
      boot: boot,
      seq: seq,
      ts: Number(message.ts) || 0,
      state: state,
      message: root.clipText(message.message, 160) || root.defaultMessageForState(state),
      sessions: {
        total: root.countValue(rawSessions.total, 0),
        working: root.countValue(rawSessions.working, 0),
        waiting: root.countValue(rawSessions.waiting, 0)
      },
      pending: {
        permissions: root.countValue(rawPending.permissions, 0),
        forms: root.countValue(rawPending.forms, 0)
      },
      appVersion: root.clipText(message.appVersion, 24),
      pluginVersion: root.clipText(message.pluginVersion, 24)
    }

    root.snapshot = clean
    root.adapterOnline = true
    root.lastBoot = boot
    root.lastSeq = seq
    root.pluginVersion = clean.pluginVersion
    root.appVersion = clean.appVersion
    root.reconnectDelay = 250
    reconnectTimer.stop()
    snapshotTimeout.stop()

    if (clean.state !== "ready") {
      root.stopBloom()
    } else if (wasOnline && previousState !== "ready" && root.motionMode === "full") {
      root.triggerBloom()
    } else {
      root.stopBloom()
    }
  }

  function scheduleReconnect() {
    if (root.shuttingDown) return
    reconnectTimer.interval = root.reconnectDelay
    reconnectTimer.restart()
    root.reconnectDelay = Math.min(2000, root.reconnectDelay * 2)
  }

  // Marks the adapter as gone and paces retries. Never touches the socket's
  // `connected` property: Quickshell owns the connection lifecycle, and
  // forcing `connected = false` from these handlers races Quickshell 0.3.2's
  // error/disconnect cleanup (double cleanup dereferences a nulled socket).
  function adapterDropped() {
    var hadSnapshot = root.snapshot !== null
    root.adapterOnline = false
    root.snapshot = null
    root.lastBoot = ""
    root.lastSeq = -1
    root.pluginVersion = ""
    root.appVersion = ""
    root.stopBloom()
    if (hadSnapshot) snapshotTimeout.stop()
    root.scheduleReconnect()
  }

  function connectAdapter() {
    if (root.shuttingDown) return
    reconnectTimer.stop()
    if (!adapterSocket.connected) adapterSocket.connected = true
  }

  Socket {
    id: adapterSocket
    path: root.socketPath

    parser: SplitParser {
      onRead: function(line) { root.handleAdapterLine(line) }
    }

    onConnectionStateChanged: {
      if (connected) {
        root.reconnectDelay = 250
        reconnectTimer.stop()
        snapshotTimeout.restart()
      } else {
        snapshotTimeout.stop()
        root.adapterDropped()
      }
    }

    onError: function(error) {
      snapshotTimeout.stop()
      root.adapterDropped()
    }
  }

  Timer {
    id: reconnectTimer
    repeat: false
    onTriggered: root.connectAdapter()
  }

  Timer {
    id: snapshotTimeout
    interval: 2200
    repeat: false
    onTriggered: {
      // Connected but no snapshot: treat as offline. The socket is left for
      // Quickshell to settle; the reconnect timer keeps probing.
      if (adapterSocket.connected && !root.adapterOnline) root.adapterDropped()
    }
  }

  // --------------------------------------------------------------- motion ---

  property real redPulse: 1.0
  property real yellowPulse: 1.0
  property real greenBloomLevel: 0.0

  SequentialAnimation {
    id: redPulseAnim
    running: root.motionMode === "full" && root.adapterOnline && root.liveState === "working" && !root.hidden
    loops: Animation.Infinite
    NumberAnimation { target: root; property: "redPulse"; from: 1.0; to: 0.72; duration: 1350; easing.type: Easing.InOutSine }
    NumberAnimation { target: root; property: "redPulse"; from: 0.72; to: 1.0; duration: 1350; easing.type: Easing.InOutSine }
    onStopped: root.redPulse = 1.0
  }

  SequentialAnimation {
    id: yellowPulseAnim
    running: root.motionMode === "full" && root.adapterOnline && root.liveState === "waiting" && !root.hidden
    loops: Animation.Infinite
    NumberAnimation { target: root; property: "yellowPulse"; from: 1.0; to: 0.52; duration: 430; easing.type: Easing.InOutSine }
    NumberAnimation { target: root; property: "yellowPulse"; from: 0.52; to: 1.0; duration: 520; easing.type: Easing.InOutSine }
    onStopped: root.yellowPulse = 1.0
  }

  SequentialAnimation {
    id: greenBloomAnim
    NumberAnimation { target: root; property: "greenBloomLevel"; from: 0.0; to: 1.0; duration: 140; easing.type: Easing.OutQuad }
    NumberAnimation { target: root; property: "greenBloomLevel"; from: 1.0; to: 0.0; duration: 1050; easing.type: Easing.OutCubic }
  }

  function stopBloom() {
    greenBloomAnim.stop()
    root.greenBloomLevel = 0.0
  }

  function triggerBloom() {
    greenBloomAnim.stop()
    root.greenBloomLevel = 0.0
    if (root.motionMode === "full" && !root.hidden) greenBloomAnim.restart()
  }

  // ------------------------------------------------------------- tooltips ---

  property bool housingHovered: false
  property bool tooltipVisible: false
  property bool menuOpen: false
  property bool menuHovered: false

  Timer {
    id: tooltipDelay
    interval: 420
    repeat: false
    onTriggered: {
      if (root.housingHovered && !root.dragging && !root.menuOpen && !root.hidden) {
        root.tooltipVisible = true
      }
    }
  }

  function scheduleTooltip() {
    if (root.hidden || root.dragging || root.menuOpen) return
    tooltipDelay.restart()
  }

  function cancelTooltip() {
    tooltipDelay.stop()
  }

  function closeMenu() {
    if (!root.menuOpen) return
    // If the pointer left while a brightness preview was still uncommitted,
    // keep the value that was visible instead of silently reverting it.
    if (root.configReady) root.persistConfig()
    root.menuOpen = false
    root.menuHovered = false
    menuLeaveTimer.stop()
  }

  function openMenu() {
    if (root.hidden) return
    tooltipDelay.stop()
    root.tooltipVisible = false
    root.menuOpen = true
  }

  function toggleMenu() {
    if (root.menuOpen) root.closeMenu()
    else root.openMenu()
  }

  Timer {
    id: menuLeaveTimer
    interval: 520
    repeat: false
    onTriggered: {
      if (root.menuOpen && !root.menuHovered && !root.housingHovered) root.closeMenu()
    }
  }

  readonly property real tooltipX: {
    var rev = root.geometryRevision
    var sw = root.screenW
    if (sw <= 0) return 0
    var gap = 14
    var margin = 10
    var x = root.housingX + root.housingW + gap
    if (x + root.tooltipW > sw - margin) x = root.housingX - gap - root.tooltipW
    return Math.round(Math.max(margin, Math.min(x, sw - root.tooltipW - margin)))
  }

  readonly property real tooltipY: {
    var rev = root.geometryRevision
    var sh = root.screenH
    if (sh <= 0) return 0
    var margin = 12
    var y = root.housingY + root.housingH / 2 - root.tooltipH / 2
    return Math.round(Math.max(margin, Math.min(y, sh - root.tooltipH - margin)))
  }

  readonly property real menuX: {
    var rev = root.geometryRevision
    var sw = root.screenW
    if (sw <= 0) return 0
    var gap = 12
    var margin = 10
    var x = root.housingX + root.housingW + gap
    if (x + root.menuW > sw - margin) x = root.housingX - gap - root.menuW
    return Math.round(Math.max(margin, Math.min(x, sw - root.menuW - margin)))
  }

  readonly property real menuY: root.screenH <= 0 ? 0
    : Math.round(Math.max(10, Math.min(root.housingY, root.screenH - root.menuH - 10)))

  // ----------------------------------------------------------------- drag ---

  property bool dragging: false
  property bool dragMoved: false
  property real dragOffsetX: 0
  property real dragOffsetY: 0
  property real dragStartX: 0
  property real dragStartY: 0
  property bool dragFallback: false
  property bool dragGotPosition: false
  property real dragLastCursorAt: 0

  function beginDrag(mouse) {
    root.closeMenu()
    tooltipDelay.stop()
    root.tooltipVisible = false
    root.dragging = true
    root.dragMoved = false
    root.dragFallback = false
    root.dragGotPosition = false
    root.dragLastCursorAt = Date.now()
    // The grab offset is the press point inside the housing (MouseArea-local).
    // Both drag paths reduce to "pointer position minus grab point":
    // the Hyprland path subtracts it from the global cursor, the fallback path
    // from the pointer's local coordinates.
    root.dragOffsetX = mouse.x
    root.dragOffsetY = mouse.y
    root.dragStartX = root.housingX
    root.dragStartY = root.housingY
    dragWaitTimer.restart()
    dragCursorTimer.restart()
  }

  function endDrag() {
    if (!root.dragging) return
    root.dragging = false
    dragCursorTimer.stop()
    dragWaitTimer.stop()
    if (root.dragMoved) {
      root.rememberPosition(root.positionMonitor || (root.targetScreen ? root.targetScreen.name : ""), root.housingX, root.housingY)
    }
    if (root.housingHovered && !root.menuOpen) root.scheduleTooltip()
  }

  function requestHyprCursor() {
    if (root.shuttingDown || !root.dragging || root.dragFallback) return
    if (cursorProc.running) return
    cursorProc.running = true
  }

  function applyCursorPosition(line) {
    if (!root.dragging) return
    var match = /^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)/.exec(String(line || ""))
    if (!match) return
    var screen = root.targetScreen
    if (!root.validScreen(screen)) return
    var cursorX = parseFloat(match[1])
    var cursorY = parseFloat(match[2])
    var localX = cursorX - Number(screen.x || 0)
    var localY = cursorY - Number(screen.y || 0)
    var clamped = root.clampHousing(localX - root.dragOffsetX, localY - root.dragOffsetY, screen)
    if (Math.abs(clamped.x - root.dragStartX) > 2 || Math.abs(clamped.y - root.dragStartY) > 2) root.dragMoved = true
    if (clamped.x !== root.housingX || clamped.y !== root.housingY) {
      root.housingX = clamped.x
      root.housingY = clamped.y
    }
  }

  function handleHyprLine(line) {
    if (!root.dragging || root.dragFallback) return
    root.dragGotPosition = true
    root.dragLastCursorAt = Date.now()
    root.applyCursorPosition(line)
  }

  function activateDragFallback() {
    if (root.dragFallback) return
    root.dragFallback = true
    // The Hyprland request socket stalled; surface-local pointer deltas take
    // over. The grab offset (pointer - housing at press) is recomputed from
    // mapToGlobal on every event, so earlier surface moves cannot skew it.
  }

  function fallbackDragTo(mouse) {
    if (!root.dragging || !root.dragFallback) return
    var screen = root.targetScreen
    if (!root.validScreen(screen)) return
    // Surface-local pointer deltas. A frame where the compositor has not yet
    // applied our own move can briefly overshoot, but each event recomputes
    // from the current pointer position, so the error never accumulates.
    var clamped = root.clampHousing(
      root.housingX + (mouse.x - root.dragOffsetX),
      root.housingY + (mouse.y - root.dragOffsetY),
      screen
    )
    if (Math.abs(clamped.x - root.dragStartX) > 2 || Math.abs(clamped.y - root.dragStartY) > 2) root.dragMoved = true
    if (clamped.x !== root.housingX || clamped.y !== root.housingY) {
      root.housingX = clamped.x
      root.housingY = clamped.y
    }
  }

  Timer {
    id: dragWaitTimer
    interval: 150
    repeat: true
    onTriggered: {
      if (!root.dragging || root.dragFallback) return
      // No cursor replies at all (not on Hyprland): fall back after one beat.
      // Replies that stall mid-drag (hyprctl failing) get a little longer.
      var grace = root.dragGotPosition ? 350 : 150
      if (Date.now() - root.dragLastCursorAt >= grace) root.activateDragFallback()
    }
  }

  Timer {
    id: dragCursorTimer
    interval: 16
    repeat: true
    onTriggered: {
      if (!root.dragging || root.dragFallback) {
        dragCursorTimer.stop()
        return
      }
      root.requestHyprCursor()
    }
  }

  // Hyprland's request socket closes after each command, so the drag poll
  // runs `hyprctl cursorpos` (one short-lived connection per tick) and reads
  // its "x, y" reply. This gives exact global pointer coordinates while the
  // layer surface itself moves underneath the cursor, without holding any
  // socket open. When hyprctl is unavailable (other compositors), the drag
  // wait timer falls back to surface-local pointer deltas.
  Process {
    id: cursorProc
    command: root.hyprSignature.length > 0
      ? ["hyprctl", "-i", root.hyprSignature, "cursorpos"]
      : ["hyprctl", "cursorpos"]
    stdout: SplitParser {
      onRead: function(line) { root.handleHyprLine(line) }
    }
  }

  // ------------------------------------------------------------- lifecycle ---

  function hideWidget() {
    if (root.hidden) return
    root.endDrag()
    root.closeMenu()
    tooltipDelay.stop()
    root.tooltipVisible = false
    root.hidden = true
  }

  function showWidget() {
    if (!root.hidden) return
    root.hidden = false
  }

  function toggleWidget() {
    if (root.hidden) root.showWidget()
    else root.hideWidget()
  }

  function quitApp() {
    if (root.shuttingDown) return
    root.shuttingDown = true
    root.closeMenu()
    tooltipDelay.stop()
    root.tooltipVisible = false
    root.endDrag()
    reconnectTimer.stop()
    snapshotTimeout.stop()
    Qt.callLater(function() { Qt.quit() })
  }

  function statusObject() {
    var sessions = root.snapshot ? root.snapshot.sessions : { total: 0, working: 0, waiting: 0 }
    var pending = root.snapshot ? root.snapshot.pending : { permissions: 0, forms: 0 }
    return {
      running: true,
      pid: (typeof Quickshell.processId !== "undefined" && Quickshell.processId !== null) ? Quickshell.processId : null,
      hidden: root.hidden,
      visible: !root.hidden,
      monitor: root.targetScreen ? root.targetScreen.name : null,
      screen: root.targetScreen ? {
        width: Number(root.targetScreen.width),
        height: Number(root.targetScreen.height),
        x: Number(root.targetScreen.x || 0),
        y: Number(root.targetScreen.y || 0)
      } : null,
      position: {
        x: Math.round(root.housingX),
        y: Math.round(root.housingY),
        width: root.housingW,
        height: root.housingH,
        pad: root.pad
      },
      size: root.sizeMode,
      motion: root.motionMode,
      brightness: root.brightness,
      alwaysOnTop: root.alwaysOnTop,
      autostart: root.autostart,
      config: {
        size: root.sizeMode,
        motion: root.motionMode,
        brightness: root.brightness,
        alwaysOnTop: root.alwaysOnTop,
        autostart: root.autostart
      },
      state: root.liveState,
      status: root.adapterOnline ? root.liveState : "offline",
      online: root.adapterOnline,
      message: root.displayMessage,
      adapter: {
        online: root.adapterOnline,
        socket: root.socketPath,
        boot: root.lastBoot,
        seq: root.lastSeq,
        pluginVersion: root.pluginVersion,
        appVersion: root.appVersion
      },
      sessions: sessions,
      pending: pending,
      menuOpen: root.menuOpen,
      tooltipVisible: root.tooltipVisible
    }
  }

  Component.onCompleted: {
    root.ensurePosition()
    root.connectAdapter()
  }

  // ------------------------------------------------------------------ IPC ---

  IpcHandler {
    target: "aiTrafficLight"

    function ping(): string { return "pong" }
    function show(): string { root.showWidget(); return root.hidden ? "hidden" : "shown" }
    function hide(): string { root.hideWidget(); return root.hidden ? "hidden" : "shown" }
    function toggle(): string { root.toggleWidget(); return root.hidden ? "hidden" : "shown" }
    function status(): string { return JSON.stringify(root.statusObject()) }
    function setSize(value: string): bool { return root.setSize(value) }
    function setMotion(value: string): bool { return root.setMotion(value) }
    function setBrightness(value: string): bool { return root.setBrightness(value) }
    function setAlwaysOnTop(value: string): bool { return root.setAlwaysOnTop(value) }
    function setAutostart(value: string): bool { return root.setAutostart(value) }
    function reloadConfig(): bool { configFile.reload(); return true }
    function openMenu(): string { root.openMenu(); return root.menuOpen ? "open" : "closed" }
    function closeMenu(): string { root.closeMenu(); return root.menuOpen ? "open" : "closed" }
    function quit(): string { root.quitApp(); return "quitting" }
  }

  // --------------------------------------------------------------- artwork ---

  function asset(name) {
    return Qt.resolvedUrl("assets/" + (root.compact ? "compact" : "large") + "/" + name)
  }

  // ---------------------------------------------------------- inline UI -----

  component SegmentedControl: Rectangle {
    id: seg
    property var options: []
    property string current: ""
    signal picked(string value)
    height: 32
    radius: 9
    color: "#0c1218"
    border.width: 1
    border.color: "#26323f"

    Row {
      anchors.fill: parent
      anchors.margins: 3
      spacing: 2

      Repeater {
        model: seg.options

        Rectangle {
          id: option
          required property var modelData
          required property int index
          readonly property bool selected: seg.current === modelData.value
          width: (seg.width - 6 - 2 * (seg.options.length - 1)) / Math.max(1, seg.options.length)
          height: seg.height - 6
          radius: 6
          color: selected ? "#2c3949" : (optionHover.hovered ? "#18212b" : "transparent")
          border.width: selected ? 1 : 0
          border.color: "#4a5b6e"

          Text {
            anchors.centerIn: parent
            text: option.modelData.label
            color: option.selected ? "#f5f9fd" : "#93a4b5"
            font.family: root.fontFamily
            font.pixelSize: 12
            font.weight: option.selected ? Font.DemiBold : Font.Medium
          }

          HoverHandler {
            id: optionHover
            cursorShape: optionHover.hovered ? Qt.PointingHandCursor : Qt.ArrowCursor
          }

          MouseArea {
            anchors.fill: parent
            onClicked: seg.picked(option.modelData.value)
          }
        }
      }
    }
  }

  component ToggleSwitch: Rectangle {
    id: toggle
    property bool checked: false
    signal toggled()
    width: 38
    height: 22
    radius: 11
    color: toggle.checked ? "#2fbd78" : "#19222c"
    border.width: 1
    border.color: toggle.checked ? "#5ae0a0" : "#344253"

    Behavior on color {
      enabled: root.motionMode !== "off"
      ColorAnimation { duration: 120 }
    }

    Rectangle {
      width: 16
      height: 16
      radius: 8
      y: 2
      x: toggle.checked ? toggle.width - 19 : 3
      color: "#f5f9fd"

      Behavior on x {
        enabled: root.motionMode !== "off"
        NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
      }
    }

    HoverHandler {
      id: toggleHover
      cursorShape: toggleHover.hovered ? Qt.PointingHandCursor : Qt.ArrowCursor
    }

    MouseArea {
      anchors.fill: parent
      onClicked: toggle.toggled()
    }
  }

  component MenuButton: Rectangle {
    id: button
    property string label: ""
    property bool danger: false
    signal clicked()
    width: 100
    height: 34
    radius: 9
    color: button.danger
      ? (buttonHover.hovered ? "#492126" : "#30191d")
      : (buttonHover.hovered ? "#24303e" : "#17212b")
    border.width: 1
    border.color: button.danger
      ? (buttonHover.hovered ? "#7a373d" : "#55282d")
      : (buttonHover.hovered ? "#3c4e62" : "#283543")

    Behavior on color {
      enabled: root.motionMode !== "off"
      ColorAnimation { duration: 100 }
    }

    Text {
      anchors.centerIn: parent
      text: button.label
      color: button.danger ? "#ffb5ad" : "#dbe6f1"
      font.family: root.fontFamily
      font.pixelSize: 12
      font.weight: Font.DemiBold
    }

    HoverHandler {
      id: buttonHover
      cursorShape: buttonHover.hovered ? Qt.PointingHandCursor : Qt.ArrowCursor
    }

    MouseArea {
      anchors.fill: parent
      onClicked: button.clicked()
    }
  }

  component BrightnessSlider: Item {
    id: slider
    property real value: 1.0
    signal moved(real value)
    signal committed(real value)
    height: 26

    readonly property real knobSize: 14
    readonly property real usable: Math.max(1, width - knobSize)

    function valueFromX(px) {
      var t = Math.max(0, Math.min(1, (Number(px) - knobSize / 2) / usable))
      return Math.round((0.5 + t * 0.5) * 100) / 100
    }

    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      width: parent.width
      height: 4
      radius: 2
      color: "#22303d"
    }

    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      width: slider.knobSize / 2 + ((slider.value - 0.5) / 0.5) * slider.usable
      height: 4
      radius: 2
      color: "#d8e3f0"
    }

    Rectangle {
      width: slider.knobSize
      height: slider.knobSize
      radius: slider.knobSize / 2
      y: (slider.height - height) / 2
      x: slider.knobSize / 2 + ((slider.value - 0.5) / 0.5) * slider.usable - width / 2
      color: sliderMouse.pressed ? "#ffffff" : "#f2f7fd"
      border.width: 1
      border.color: "#93a8bd"
    }

    HoverHandler {
      id: sliderHover
      cursorShape: sliderHover.hovered ? Qt.PointingHandCursor : Qt.ArrowCursor
    }

    MouseArea {
      id: sliderMouse
      anchors.fill: parent
      preventStealing: true
      onPressed: function(mouse) { slider.moved(slider.valueFromX(mouse.x)) }
      onPositionChanged: function(mouse) {
        if (pressed) slider.moved(slider.valueFromX(mouse.x))
      }
      onReleased: function(mouse) {
        var next = slider.valueFromX(mouse.x)
        slider.moved(next)
        slider.committed(next)
      }
      onCanceled: slider.committed(slider.value)
    }
  }

  // ------------------------------------------------------------ main window ---

  PanelWindow {
    id: mainWindow

    visible: !root.hidden && root.targetScreen !== null
    screen: root.targetScreen
    color: "transparent"
    surfaceFormat.opaque: false

    anchors {
      top: true
      left: true
    }

    margins {
      top: Math.round(root.housingY - root.pad)
      left: Math.round(root.housingX - root.pad)
    }

    implicitWidth: root.canvasW
    implicitHeight: root.canvasH

    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "ai-traffic-light"
    WlrLayershell.layer: root.alwaysOnTop ? WlrLayer.Overlay : WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    mask: Region {
      item: housingHit
    }

    Item {
      id: visualStack
      x: 0
      y: 0
      width: root.canvasW
      height: root.canvasH

      Image {
        anchors.fill: parent
        source: root.asset("body.png")
        fillMode: Image.Stretch
        asynchronous: false
        cache: true
        smooth: true
        mipmap: true
      }

      Item {
        id: redLayer
        anchors.fill: parent
        opacity: root.liveState === "working" ? 1.0 : 0.0

        Behavior on opacity {
          enabled: root.motionMode !== "off"
          NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
        }

        Image {
          anchors.fill: parent
          source: root.asset("red.png")
          fillMode: Image.Stretch
          asynchronous: false
          cache: true
          smooth: true
          mipmap: true
          opacity: Math.min(1.0, root.brightness * (root.motionMode === "full" ? root.redPulse : 1.0))
        }
      }

      Item {
        id: yellowLayer
        anchors.fill: parent
        opacity: root.liveState === "waiting" ? 1.0 : 0.0

        Behavior on opacity {
          enabled: root.motionMode !== "off"
          NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
        }

        Image {
          anchors.fill: parent
          source: root.asset("yellow.png")
          fillMode: Image.Stretch
          asynchronous: false
          cache: true
          smooth: true
          mipmap: true
          opacity: Math.min(1.0, root.brightness * (root.motionMode === "full" ? root.yellowPulse : 1.0))
        }
      }

      Item {
        id: greenLayer
        anchors.fill: parent
        opacity: root.liveState === "ready" ? 1.0 : 0.0

        Behavior on opacity {
          enabled: root.motionMode !== "off"
          NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
        }

        Image {
          anchors.fill: parent
          source: root.asset("green.png")
          fillMode: Image.Stretch
          asynchronous: false
          cache: true
          smooth: true
          mipmap: true
          opacity: Math.min(1.0, root.brightness * (root.adapterOnline ? 1.0 : 0.42))
        }
      }

      Image {
        anchors.fill: parent
        source: root.asset("green-bloom.png")
        fillMode: Image.Stretch
        asynchronous: false
        cache: true
        smooth: true
        mipmap: true
        visible: root.greenBloomLevel > 0.001
        opacity: Math.min(1.0, root.brightness * root.greenBloomLevel)
      }
    }

    Item {
      id: housingHit
      x: root.pad
      y: root.pad
      width: root.housingW
      height: root.housingH

      MouseArea {
        id: housingMouse
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        hoverEnabled: true
        preventStealing: true
        cursorShape: root.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor

        onEntered: {
          root.housingHovered = true
          if (root.menuOpen) menuLeaveTimer.stop()
          else root.scheduleTooltip()
        }

        onExited: {
          root.housingHovered = false
          tooltipDelay.stop()
          if (root.menuOpen) {
            if (!root.menuHovered) menuLeaveTimer.restart()
          } else {
            root.tooltipVisible = false
          }
        }

        onPressed: function(mouse) {
          if (mouse.button === Qt.LeftButton) {
            root.beginDrag(mouse)
          } else if (mouse.button === Qt.RightButton) {
            root.toggleMenu()
          }
        }

        onPositionChanged: function(mouse) {
          if (root.dragging && root.dragFallback) root.fallbackDragTo(mouse)
        }

        onReleased: function(mouse) {
          if (mouse.button === Qt.LeftButton) root.endDrag()
        }

        onCanceled: root.endDrag()
      }
    }
  }

  // --------------------------------------------------------- tooltip window ---

  PanelWindow {
    id: tooltipWindow

    visible: root.targetScreen !== null
    screen: root.targetScreen
    color: "transparent"
    surfaceFormat.opaque: false

    anchors {
      top: true
      left: true
    }

    margins {
      top: Math.round(root.tooltipY - root.cardPadTop)
      left: Math.round(root.tooltipX - root.cardPadX)
    }

    implicitWidth: root.tooltipCanvasW
    implicitHeight: root.tooltipCanvasH

    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "ai-traffic-light-tooltip"
    WlrLayershell.layer: root.alwaysOnTop ? WlrLayer.Overlay : WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    // Always click-through: the tooltip never takes pointer input.
    mask: Region {}

    Item {
      id: tooltipContent
      anchors.fill: parent
      opacity: root.tooltipVisible && !root.hidden && !root.menuOpen ? 1.0 : 0.0

      Behavior on opacity {
        enabled: root.motionMode !== "off"
        NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
      }

      Image {
        anchors.fill: parent
        source: Qt.resolvedUrl("assets/card-tooltip.png")
        fillMode: Image.Stretch
        asynchronous: false
        cache: true
        smooth: true
        mipmap: true
      }

      Item {
        id: tooltipCard
        x: root.cardPadX
        y: root.cardPadTop
        width: root.tooltipW
        height: root.tooltipH

        Rectangle {
          x: 18
          y: 21
          width: 7
          height: 7
          radius: 3.5
          color: root.statusColor
        }

        Text {
          x: 31
          y: 16
          text: root.adapterOnline ? root.statusLabel : "ADAPTER OFFLINE"
          color: root.statusColor
          font.family: root.fontFamily
          font.pixelSize: 11
          font.weight: Font.Bold
          font.letterSpacing: 1.2
        }

        Text {
          anchors.right: parent.right
          anchors.rightMargin: 18
          y: 16
          text: root.adapterOnline && root.appVersion.length > 0 ? "OpenCode " + root.appVersion : "OpenCode"
          color: "#7f91a4"
          font.family: root.fontFamily
          font.pixelSize: 11
          font.weight: Font.Medium
        }

        Rectangle {
          x: 18
          y: 42
          width: parent.width - 36
          height: 1
          color: "#ffffff"
          opacity: 0.08
        }

        Text {
          x: 18
          y: 52
          width: parent.width - 36
          height: 52
          text: root.displayMessage
          color: "#f1f6fc"
          font.family: root.fontFamily
          font.pixelSize: 14
          font.weight: Font.DemiBold
          lineHeight: 1.12
          wrapMode: Text.WordWrap
          maximumLineCount: 3
          elide: Text.ElideRight
          verticalAlignment: Text.AlignVCenter
        }

        Text {
          x: 18
          y: 113
          width: 178
          height: 18
          text: root.detailLine
          color: "#8294a7"
          font.family: root.fontFamily
          font.pixelSize: 11
          font.weight: Font.Medium
          elide: Text.ElideRight
          verticalAlignment: Text.AlignVCenter
        }

        Item {
          anchors.right: parent.right
          anchors.rightMargin: 18
          y: 113
          width: liveRow.width
          height: 18

          Row {
            id: liveRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: 5

            Rectangle {
              width: 6
              height: 6
              radius: 3
              color: root.adapterOnline ? "#3ee68b" : "#7b8c9d"
              anchors.verticalCenter: parent.verticalCenter
            }

            Text {
              text: root.adapterOnline ? "LIVE" : "OFFLINE"
              color: root.adapterOnline ? "#86a999" : "#7b8c9d"
              font.family: root.fontFamily
              font.pixelSize: 10
              font.weight: Font.Bold
              font.letterSpacing: 1.0
            }
          }
        }
      }
    }
  }

  // ------------------------------------------------------------ menu window ---

  PanelWindow {
    id: menuWindow

    visible: root.targetScreen !== null
    screen: root.targetScreen
    color: "transparent"
    surfaceFormat.opaque: false

    anchors {
      top: true
      left: true
    }

    margins {
      top: Math.round(root.menuY - root.cardPadTop)
      left: Math.round(root.menuX - root.cardPadX)
    }

    implicitWidth: root.menuCanvasW
    implicitHeight: root.menuCanvasH

    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "ai-traffic-light-menu"
    WlrLayershell.layer: root.alwaysOnTop ? WlrLayer.Overlay : WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    mask: Region {
      item: root.menuOpen ? menuHit : null
    }

    Item {
      id: menuContent
      anchors.fill: parent
      opacity: root.menuOpen ? 1.0 : 0.0

      Behavior on opacity {
        enabled: root.motionMode !== "off"
        NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
      }

      Image {
        anchors.fill: parent
        source: Qt.resolvedUrl("assets/card-menu.png")
        fillMode: Image.Stretch
        asynchronous: false
        cache: true
        smooth: true
        mipmap: true
      }

      Item {
        id: menuHit
        x: root.cardPadX
        y: root.cardPadTop
        width: root.menuW
        height: root.menuH

        HoverHandler {
          id: menuHoverHandler
          onHoveredChanged: {
            root.menuHovered = hovered
            if (hovered) {
              menuLeaveTimer.stop()
            } else if (root.menuOpen && !root.housingHovered) {
              menuLeaveTimer.restart()
            }
          }
        }

        // Consume clicks on the card surface so nothing falls through.
        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          onClicked: function(mouse) { mouse.accepted = true }
        }

        // Header
        Text {
          x: 20
          y: 15
          text: "AI TRAFFIC LIGHT"
          color: "#edf3fa"
          font.family: root.fontFamily
          font.pixelSize: 12
          font.weight: Font.Bold
          font.letterSpacing: 1.5
        }

        Rectangle {
          x: parent.width - 20 - 8
          y: 20
          width: 8
          height: 8
          radius: 4
          color: root.statusColor
        }

        Text {
          anchors.right: parent.right
          anchors.rightMargin: 20 + 8 + 6
          y: 15
          text: root.statusLabel
          color: root.statusColor
          font.family: root.fontFamily
          font.pixelSize: 10
          font.weight: Font.Bold
          font.letterSpacing: 0.9
        }

        Rectangle { x: 20; y: 48; width: parent.width - 40; height: 1; color: "#ffffff"; opacity: 0.08 }

        // Size
        Text {
          x: 20
          y: 60
          text: "Size"
          color: "#91a3b5"
          font.family: root.fontFamily
          font.pixelSize: 11
          font.weight: Font.Medium
          font.letterSpacing: 0.2
        }

        SegmentedControl {
          x: 20
          y: 79
          width: parent.width - 40
          options: [
            { label: "Compact", value: "compact" },
            { label: "Large", value: "large" }
          ]
          current: root.sizeMode
          onPicked: function(value) { root.setSize(value); root.closeMenu() }
        }

        // Motion
        Text {
          x: 20
          y: 123
          text: "Motion"
          color: "#91a3b5"
          font.family: root.fontFamily
          font.pixelSize: 11
          font.weight: Font.Medium
          font.letterSpacing: 0.2
        }

        SegmentedControl {
          x: 20
          y: 142
          width: parent.width - 40
          options: [
            { label: "Full", value: "full" },
            { label: "Reduced", value: "reduced" },
            { label: "Off", value: "off" }
          ]
          current: root.motionMode
          onPicked: function(value) { root.setMotion(value); root.closeMenu() }
        }

        // Brightness
        Text {
          x: 20
          y: 186
          text: "Brightness"
          color: "#91a3b5"
          font.family: root.fontFamily
          font.pixelSize: 11
          font.weight: Font.Medium
          font.letterSpacing: 0.2
        }

        Text {
          anchors.right: parent.right
          anchors.rightMargin: 20
          y: 185
          text: Math.round(root.brightness * 100) + "%"
          color: "#e2ebf5"
          font.family: root.fontFamily
          font.pixelSize: 11
          font.weight: Font.DemiBold
        }

        BrightnessSlider {
          x: 20
          y: 203
          width: parent.width - 40
          height: 26
          value: root.brightness
          onMoved: function(value) { root.previewBrightness(value) }
          onCommitted: function(value) { root.setBrightness(value); root.closeMenu() }
        }

        // Always on top
        Item {
          x: 20
          y: 240
          width: parent.width - 40
          height: 32

          MouseArea {
            anchors.fill: parent
            onClicked: { root.setAlwaysOnTop(!root.alwaysOnTop); root.closeMenu() }
          }

          Text {
            anchors.left: parent.left
            anchors.leftMargin: 0
            anchors.verticalCenter: parent.verticalCenter
            text: "Always on top"
            color: "#dce6f0"
            font.family: root.fontFamily
            font.pixelSize: 12
            font.weight: Font.Medium
          }

          ToggleSwitch {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            checked: root.alwaysOnTop
            onToggled: { root.setAlwaysOnTop(!root.alwaysOnTop); root.closeMenu() }
          }
        }

        // Autostart
        Item {
          x: 20
          y: 278
          width: parent.width - 40
          height: 32

          MouseArea {
            anchors.fill: parent
            onClicked: { root.setAutostart(!root.autostart); root.closeMenu() }
          }

          Text {
            anchors.left: parent.left
            anchors.leftMargin: 0
            anchors.verticalCenter: parent.verticalCenter
            text: "Start at login"
            color: "#dce6f0"
            font.family: root.fontFamily
            font.pixelSize: 12
            font.weight: Font.Medium
          }

          ToggleSwitch {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            checked: root.autostart
            onToggled: { root.setAutostart(!root.autostart); root.closeMenu() }
          }
        }

        Rectangle { x: 20; y: 322; width: parent.width - 40; height: 1; color: "#ffffff"; opacity: 0.08 }

        MenuButton {
          x: 20
          y: 334
          width: (parent.width - 40 - 10) / 2
          height: 34
          label: "Hide"
          onClicked: root.hideWidget()
        }

        MenuButton {
          x: 20 + (parent.width - 40 - 10) / 2 + 10
          y: 334
          width: (parent.width - 40 - 10) / 2
          height: 34
          label: "Quit"
          danger: true
          onClicked: root.quitApp()
        }
      }
    }
  }
}

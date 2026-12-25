import SwiftUI
import AppKit
import UserNotifications

// The usage-check command is this same program, so agents and the app follow the same rules.
if CommandLine.arguments.dropFirst().first == "usage-check" { signal(SIGPIPE, SIG_IGN); exit(usageCheck(Array(CommandLine.arguments.dropFirst(2)))) }

#if UITEST
let center: UNUserNotificationCenter? = nil   // the test copy never alerts
#else
let center: UNUserNotificationCenter? = separate ? nil : .current()
#endif

struct Saved: Codable { var expanded = false; var x: Double?; var top: Double?; var used: [String: Int] = [:]; var shown: [String] = []; var levels: [String: Int] = [:]; var installed = Date(); var welcomed = false; var signInAlerted = false; var paidTold: String?
  // Added later, so optional: an older saved file must still load.
  var remind: [String: [String]]? = nil; var remindHour: Int? = nil; var widgetHidden: Bool? = nil; var loginAsked: Bool? = nil; var menuBarOff: Bool? = nil; var menuNarrow: Bool? = nil; var sprintsTold: [String]? = nil; var oldTold: [String]? = nil }

final class Model: ObservableObject {
  @Published var claude: ClaudeReading?; @Published var codex: CodexReading?
  @Published var claudeFail: ReadError?; @Published var codexFail: ReadError?
  @Published var busy = false; @Published var now = Date(); @Published var showAll = false; @Published var datesBroken = false
  @Published var menuHidden = false; var moveMenu: (() -> Void)?, typing: (() -> Void)?
  @Published var alertsOff = false; @Published var undo: String?
  @Published var saved = Saved()
  @Published var rawPolicy: [String: Any]?; @Published var policyError: String?; @Published var checks: [Check] = []; @Published var history: [String: [Point]] = [:]
  @Published var atLogin = FileManager.default.fileExists(atPath: Model.loginFile.path); var showWidget: ((Bool) -> Void)?
  var dates: [DateFile] = [], tried: Date?   // when usage was last asked for
  /// Only the tools that are installed are read and shown.
  @Published var hasClaude = tool("claude") != nil; @Published var hasCodex = tool("codex") != nil
  private let file = dataDir.appendingPathComponent("state.json")
  static let freshFor = 25.0 * 60

  init() {
    try? FileManager.default.createDirectory(at: quiet, withIntermediateDirectories: true)
    if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s } else { save() }
    try? firstRun()
    let dates = folder.appendingPathComponent("dates.json"); if !FileManager.default.fileExists(atPath: dates.path) { try? saveDates([], dates) }
    reloadDates(); reloadPolicy()
  }
  func save() { if let d = try? JSONEncoder().encode(saved) { try? d.write(to: file, options: .atomic) } }
  // Shared with usage-check, so if either one stops Claude checks, both do.
  var claudeStopped: Bool { FileManager.default.fileExists(atPath: stopFile.path) }
  func resumeClaude() { try? FileManager.default.removeItem(at: stopFile); claudeFail = nil }
  func reloadDates() { do { dates = try loadDates(folder.appendingPathComponent("dates.json")); datesBroken = false } catch { datesBroken = true } }

  // A reading counts as current only while recent and before its own reset.
  func ok(_ at: Date, _ m: Meter) -> Bool { now.timeIntervalSince(at) < Self.freshFor && (m.resets.map { $0 > now } ?? true) }
  var claudeNow: ClaudeReading? { claude.flatMap { ok($0.at, $0.week) ? $0 : nil } }
  var codexNow: CodexReading? { codex.flatMap { ok($0.at, $0.week) ? $0 : nil } }
  var allItems: [Item] { buildItems(dates, used: saved.used, claude: claude, codex: codex, remind: saved.remind ?? [:], hour: hour) }
  var items: [Item] { allItems.filter { $0.due > now } }

  func refresh(fresh: Bool = false) {
    #if UITEST
    return   // the test copy sets its own readings
    #else
    guard !busy else { return }; busy = true; reloadDates(); reloadPolicy(); hasClaude = tool("claude") != nil; hasCodex = tool("codex") != nil
    let wantClaude = hasClaude, wantCodex = hasCodex
    DispatchQueue.global(qos: .utility).async {
      var c: Result<ClaudeReading, Error>?; let g = DispatchGroup()
      if wantClaude { g.enter(); DispatchQueue.global(qos: .utility).async { c = Result { try claudeReading(fresh: fresh) }; g.leave() } }
      let x = wantCodex ? Result { try codexReading(fresh: fresh) } : nil; g.wait()
      DispatchQueue.main.async { self.now = Date(); self.tried = self.now; self.busy = false
        switch c { case .success(let r)?: self.claude = r; self.claudeFail = self.now.timeIntervalSince(r.at) < Self.freshFor ? nil : .other("Claude Code has no new figures."); self.saved.signInAlerted = false
          case .failure(let e)?: self.claudeFail = e as? ReadError ?? .other("Claude Code could not be started."); self.claude = lastClaude()
          case nil: self.claudeFail = nil; self.claude = nil }
        switch x { case .success(let r)?: self.codex = r; self.codexFail = nil; case .failure(let e)?: self.codexFail = e as? ReadError ?? .other("Codex could not be started."); self.codex = lastCodex() ?? self.codex; case nil: self.codex = nil; self.codexFail = nil }
        self.reloadPolicy(); self.save(); self.alerts() } }
    #endif
  }

  func markUsed(_ i: Item) { saved.used[i.id, default: 0] += 1; undo = i.id; save(); DispatchQueue.main.asyncAfter(deadline: .now() + 10) { if self.undo == i.id { self.undo = nil } } }
  func undoMark() { if let u = undo { saved.used[u] = max(0, (saved.used[u] ?? 0) - 1); undo = nil; save() } }

  // MARK: Alerts
  func tick() { now = Date(); reloadPolicy(); alerts() }
  func alerts() {
    guard let c = center else { return }
    c.getNotificationSettings { s in DispatchQueue.main.async {
      self.alertsOff = s.authorizationStatus != .authorized
      guard s.authorizationStatus == .authorized else { return }   // nothing is marked as shown until it can be shown
      if !self.saved.welcomed { self.saved.welcomed = true; self.post("Quartermaster alerts are on", "This is a test. You will get alerts here for deadlines and low usage.") }
      for a in dueAlerts(self.allItems, now: self.now, installed: self.saved.installed, shown: Set(self.saved.shown)) { self.post(a.title, a.body); self.saved.shown += a.ids }
      if let raw = self.rawPolicy { let l = sprints(raw); for a in sprintNews(l, told: self.saved.sprintsTold ?? []) { self.post(a.title, a.body) }; self.saved.sprintsTold = l.filter { $0.by != nil }.map(\.mark) }
      func level(_ kind: String, _ label: String, _ m: Meter?) { guard let m else { return }; var l = self.saved.levels[kind] ?? 0
        if let a = levelAlert(kind: kind, label: label, meter: m, level: &l, items: self.items, now: self.now) { self.post(a.title, a.body) }; self.saved.levels[kind] = l }
      level("claude", "Claude", self.claudeNow?.week); for x in self.claudeNow?.models ?? [] { level(x.key, x.name, x.meter) }; level("codex", "Codex", self.codexNow?.week)
      if case .signIn? = self.claudeFail, !self.saved.signInAlerted { self.saved.signInAlerted = true; self.post("Sign in to Claude Code again", "Its sign-in ended, so Claude usage can't be read.") }
      // An hour without a new reading is worth knowing about, although agents carry on.
      let old = self.installed.filter { p in guard let at = p == "claude" ? self.claude?.at : self.codex?.at, let t = self.tried else { return false }; return t.timeIntervalSince(at) > 3600 }
      for p in old where self.saved.oldTold?.contains(p) != true { let free = self.basePolicy.map { x in p == "claude" ? !self.claudeStopped && paidRisk(p, extra: self.claude?.extra(self.now), x) == nil : !self.creditsWaiting } ?? false, ends = free ? self.guess(p)?.until : nil; self.post("No new \(providerName(p)) reading for an hour", ends.map { "Agents keep working from an estimate, until \(stamp($0, "EEE h:mm a")) at most." } ?? "Agents that check are told to stop.") }
      self.saved.oldTold = old
      let paid = paidNews(self); if let n = paid, n.key != self.saved.paidTold { self.post(n.title, n.body) }; self.saved.paidTold = paid?.key
      self.save() } } }
  func post(_ t: String, _ b: String) { let n = UNMutableNotificationContent(); n.title = t; n.body = b; n.sound = .default
    center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: n, trigger: nil)) }

  // MARK: What to say first
  struct Banner { var title: String; var text: String; var tone: Color; var icon: String }
  var banner: Banner? {
    if !hasClaude && !hasCodex { return Banner(title: "Nothing to read yet", text: "Install Claude Code or Codex and sign in.", tone: .warn, icon: "questionmark.circle.fill") }
    let meters: [(String, String, Meter?)] = [("claude", "Claude", claudeNow?.week)] + (claudeNow?.models ?? []).map { ($0.key, $0.name, $0.meter) } + [("codex", "Codex", codexNow?.week)]
    for (k, n, m) in meters where m?.left == 0 {
      return Banner(title: "\(n) limit reached", text: limitAdvice(k, items, now: now) ?? m!.resets.map { "Resets \(stamp($0, "EEE MMM d, h:mm a"))." } ?? "No reset is available.", tone: .bad, icon: "exclamationmark.triangle.fill") }
    if claudeNow == nil, let f = claudeFail { switch f {
      case .signIn: return Banner(title: "Sign in to Claude Code again", text: "Its sign-in ended, so Claude usage can’t be read.", tone: .warn, icon: "person.crop.circle.badge.exclamationmark")
      case .spent: return Banner(title: "Claude checks stopped", text: "A check used some of your allowance. After updating Claude Code, choose Resume Claude Checks from the ••• menu.", tone: .warn, icon: "hand.raised.fill")
      case .other(let w): return Banner(title: "Can’t read Claude usage", text: w + " Trying again every 10 minutes.", tone: .warn, icon: "exclamationmark.circle.fill") } }
    if codexNow == nil, let f = codexFail { var w = "Codex could not report usage."; if case .other(let x) = f { w = x }
      return Banner(title: "Can’t read Codex usage", text: w + " Trying again every 10 minutes.", tone: .warn, icon: "exclamationmark.circle.fill") }
    if datesBroken { return Banner(title: "Can’t read the dates file", text: "Check dates.json. Settings shows where it is.", tone: .warn, icon: "calendar.badge.exclamationmark") }
    guard let i = items.first else { return nil }
    let today = Calendar.current.isDate(i.due, inSameDayAs: now)
    let tail = i.note == nil ? " \(i.verb) \(stamp(i.due, "h:mm a")), in \(countdown(i.due, now))." : ""
    return Banner(title: "Next: " + (today ? "today" : stamp(i.due, "EEE MMM d")), text: i.action + tail, tone: today ? .warn : .calm, icon: "calendar") }
  var dot: Color? { guard let b = banner, b.tone != .calm else { return alertsOff ? .warn : nil }; return b.tone }
}

/// Tells the owner once when money could be spent, or when paid usage has been allowed.
func paidNews(_ m: Model) -> (key: String, title: String, body: String)? { guard let p = m.basePolicy else { return nil }
  if let u = p.paidUntil { return ("allowed \(u)", "Paid usage is allowed", "Until \(stamp(u, "EEE h:mm a")). If you didn't choose this, turn on Block Paid Usage on the Limits page.") }
  if m.claudeNow?.extra == true { return ("extra", "Claude's paid extra usage is on", "Agents that check are told to stop. Turn it off in Claude's settings, under Usage.") }
  if m.creditsWaiting { return ("credits \(m.codexNow?.credits ?? "")", "Your Codex credits changed", "Agents that check are told to stop using Codex. If you didn't buy or spend credits, look into it.") }
  return nil }

extension Color { static let calm = Color(red: 0.42, green: 0.72, blue: 1), warn = Color(red: 1, green: 0.74, blue: 0.27), bad = Color(red: 1, green: 0.45, blue: 0.41) }
func tone(_ l: Int) -> Color { l == 0 ? .bad : l <= 20 ? .warn : .calm }

struct Bar: View { let l: Int?; let h: CGFloat
  var body: some View { GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.2)); if let l, l > 0 { Capsule().fill(tone(l)).frame(width: max(h, g.size.width * CGFloat(l) / 100)) } } }.frame(height: h).accessibilityHidden(true) } }

struct Cell: View { let n: String; let l: Int?
  var body: some View { VStack(spacing: 4) { HStack(alignment: .firstTextBaseline, spacing: 3) { Text(n).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.88)); Spacer(minLength: 0)
      Text(l.map { "\($0)%" } ?? "–").font(.system(size: 13.5, weight: .semibold)).monospacedDigit().foregroundStyle(l == nil ? .warn : l! <= 20 ? tone(l!) : .white) }.lineLimit(1).fixedSize(horizontal: false, vertical: true)
    Bar(l: l, h: 3.5) }.accessibilityElement(children: .ignore).accessibilityLabel("\(n) \(l.map { "\($0) percent left" } ?? "can’t read")") } }

struct Row: View { let n: String; let l: Int?; let waiting: Bool
  var body: some View { VStack(spacing: 4) { HStack(alignment: .firstTextBaseline) { Text(n).font(.system(size: 12)).foregroundStyle(.white.opacity(0.88)); Spacer()
      if let l { HStack(alignment: .firstTextBaseline, spacing: 3) { Text("\(l)%").font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(l <= 20 ? tone(l) : .white); Text("left").font(.system(size: 11)).foregroundStyle(.white.opacity(0.75)) } }
      else { Text(waiting ? "checking…" : "can’t read").font(.system(size: 12, weight: .medium)).foregroundStyle(waiting ? .white.opacity(0.75) : Color.warn) } }
    Bar(l: l, h: 6) }.accessibilityElement(children: .combine) } }

struct Root: View { @ObservedObject var m: Model; let size: (CGSize) -> Void; let toggle: () -> Void; let menu: () -> Void; let reminders: () -> Void
  let dim = Color.white.opacity(0.74)
  var body: some View { Group { if m.saved.expanded { full } else { thin } }.frame(width: 318).fixedSize().environment(\.colorScheme, .dark)
      .onGeometryChange(for: CGSize.self) { $0.size } action: { size($0) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }

  var thin: some View { Button(action: toggle) { HStack(spacing: 14) {
      if m.hasClaude || !m.hasCodex { Cell(n: "Claude", l: m.claudeNow?.week.left) }
      if let x = m.claudeNow?.models.first { Cell(n: x.name, l: x.meter.left) }; if m.hasCodex { Cell(n: "Codex", l: m.codexNow?.week.left) }
      Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.88)).overlay(alignment: .topTrailing) { if let d = m.dot { Circle().fill(d).frame(width: 7, height: 7).offset(x: 6, y: -8) } } }
      .padding(.horizontal, 14).padding(.vertical, 9).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityHint("Shows details") }

  func head(_ n: String, _ at: Date?, _ w: Meter?) -> some View { HStack(alignment: .firstTextBaseline) { Text(n).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white); Spacer()
      Text(w?.resets.map { "resets \(hourText($0)) · \(countdown($0, m.now))" } ?? (w == nil ? at.map { "last read \(stamp($0, Calendar.current.isDate($0, inSameDayAs: m.now) ? "h:mm a" : "MMM d, h:mm a"))" } ?? "" : "")).font(.system(size: 11)).foregroundStyle(dim) } }
  var line: some View { Rectangle().fill(.white.opacity(0.15)).frame(height: 1) }
  var updated: String { let t = [m.claudeNow?.at, m.codexNow?.at].compactMap { $0 }.min(); return m.busy ? "Checking…" : t.map { "Updated \(stamp($0, "h:mm a"))" } ?? "Not updated" }

  var full: some View { VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 2) { Text("AI usage").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.8)); Spacer(); Text(updated).font(.system(size: 11)).foregroundStyle(dim)
        icon("arrow.clockwise", "Check now") { m.refresh() }.disabled(m.busy).opacity(m.busy ? 0.4 : 1); icon("ellipsis", "Menu", menu); icon("chevron.up", "Show less", toggle) }.padding(.trailing, -7).padding(.vertical, -5)
      let c = m.claudeNow, x = m.codexNow
      if m.hasClaude { VStack(spacing: 8) { head("Claude", m.claude?.at, c?.week); if let s = c?.session { Row(n: "This session", l: s.left, waiting: false) }
        Row(n: "All models", l: c?.week.left, waiting: m.busy && m.claudeFail == nil); ForEach(c?.models ?? [], id: \.name) { Row(n: $0.name, l: $0.meter.left, waiting: false) } } }
      if m.hasClaude && m.hasCodex { line }
      if m.hasCodex { VStack(spacing: 8) { head("Codex", m.codex?.at, x?.week); if let s = x?.short { Row(n: "Short window", l: s.left, waiting: false) }; Row(n: "Weekly", l: x?.week.left, waiting: m.busy && m.codexFail == nil) } }
      let up = m.items; if m.banner != nil || !up.isEmpty || m.undo != nil { line }
      if let b = m.banner { HStack(alignment: .top, spacing: 9) { Image(systemName: b.icon).font(.system(size: 15, weight: .medium)).foregroundStyle(b.tone).frame(width: 18).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) { Text(b.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white); Text(b.text).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.86)).fixedSize(horizontal: false, vertical: true) }; Spacer(minLength: 0) }
          .padding(10).background(b.tone.opacity(0.17), in: RoundedRectangle(cornerRadius: 10)) }
      if !up.isEmpty || m.undo != nil {
        VStack(spacing: 7) { ForEach(m.showAll ? up : Array(up.prefix(4)), id: \.id) { i in item(i) }
          if m.undo != nil { HStack { Text("Marked as used").font(.system(size: 11.5)).foregroundStyle(dim); Spacer(); pill("Undo") { m.undoMark() } } }
          HStack { if up.count > 4 { Button { m.showAll.toggle() } label: { HStack { Text(m.showAll ? "Show fewer" : "\(up.count - 4) more").font(.system(size: 11)); Image(systemName: m.showAll ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .semibold)) }.foregroundStyle(dim).contentShape(Rectangle()) }.buttonStyle(.plain) }; Spacer(); pill("Reminders…", reminders) } } }
      if m.alertsOff { Text("Alerts are off. Allow them in System Settings > Notifications > Quartermaster.").font(.system(size: 11)).foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true) }
    }.padding(15) }
  func item(_ i: Item) -> some View { HStack(spacing: 6) { Text(stamp(i.due, "MMM d")).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(dim).frame(width: 42, alignment: .leading)
      Text(i.name).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.95)).lineLimit(1); Spacer(minLength: 2); if i.canMark { pill("Mark used") { m.markUsed(i) } }
      Text(i.note ?? countdown(i.due, m.now)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(dim).lineLimit(1).frame(width: 46, alignment: .trailing) } }
  func pill(_ t: String, _ a: @escaping () -> Void) -> some View { Button(action: a) { Text(t).font(.system(size: 10, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2.5).background(.white.opacity(0.18), in: Capsule()).contentShape(Capsule()) }.buttonStyle(.plain) }
  func icon(_ n: String, _ label: String, _ a: @escaping () -> Void) -> some View { Button(action: a) { Image(systemName: n).font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.85)).frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help(label).accessibilityLabel(label) }
}

final class Host: NSHostingView<Root> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }

/// Sits just above the desktop icons, under every window. Drag anywhere to move; a drag never counts as a click.
final class Panel: NSPanel {
  var moved: (() -> Void)?, menuFor: (() -> NSMenu)?
  private var start: NSPoint?, origin = NSPoint.zero, dragging = false, swallow = false
  private func showMenu(_ e: NSEvent) { if let m = menuFor?(), let v = contentView { NSMenu.popUpContextMenu(m, with: e, for: v) } }
  override var canBecomeKey: Bool { false }
  override func sendEvent(_ e: NSEvent) {
    switch e.type {
    case .leftMouseDown where e.modifierFlags.contains(.control): start = nil; showMenu(e); swallow = true   // Control-click is a right-click
    case .leftMouseDown: swallow = false; start = convertPoint(toScreen: e.locationInWindow); origin = frame.origin; dragging = false; super.sendEvent(e)
    case .leftMouseDragged: guard let s = start else { return }; let p = convertPoint(toScreen: e.locationInWindow), dx = p.x - s.x, dy = p.y - s.y
      if dragging || hypot(dx, dy) > 4 { dragging = true; setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy)) }
    case .leftMouseUp where swallow: swallow = false
    case .leftMouseUp: start = nil
      if dragging { dragging = false   // release outside the window, so the button underneath does not fire
        if let away = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -9999, y: -9999), modifierFlags: [], timestamp: e.timestamp, windowNumber: windowNumber, context: nil, eventNumber: e.eventNumber, clickCount: 1, pressure: 0) { super.sendEvent(away) }; moved?()
      } else { super.sendEvent(e) }
    case .rightMouseDown: showMenu(e)
    default: super.sendEvent(e) } } }

final class App: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  let m = Model(), main = MainWindow(); var bar: MenuBar!; var panel: Panel!; let glass = NSVisualEffectView(); var size = CGSize(width: 318, height: 41)
  func applicationDidFinishLaunching(_ n: Notification) {
    center?.delegate = self
    panel = Panel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1); panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false; panel.title = "Quartermaster"; panel.appearance = NSAppearance(named: .darkAqua)
    glass.material = .hudWindow; glass.blendingMode = .behindWindow; glass.state = .active
    let shade = NSView(); shade.wantsLayer = true; shade.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.38).cgColor
    let host = Host(rootView: Root(m: m, size: { [weak self] s in DispatchQueue.main.async { self?.size = s; self?.place() } }, toggle: { [weak self] in self?.toggle() }, menu: { [weak self] in self?.menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }, reminders: { [weak self] in self?.remind() })); host.sizingOptions = []
    for v in [shade, host] as [NSView] { v.frame = glass.bounds; v.autoresizingMask = [.width, .height]; glass.addSubview(v) }
    panel.contentView = glass; panel.menuFor = { [weak self] in self!.menu() }
    panel.moved = { [weak self] in guard let s = self else { return }; s.m.saved.x = s.panel.frame.minX; s.m.saved.top = s.panel.frame.maxY; s.m.save(); s.place() }
    place(); m.showWidget = { [weak self] in $0 ? self?.panel.orderFrontRegardless() : self?.panel.orderOut(nil) }; if m.widgetOn { panel.orderFrontRegardless() }
    NSApp.mainMenu = mainMenu(); bar = MenuBar(m, open: { [weak self] p in guard let s = self else { return }; s.main.show(s.m, p) }, menu: { [weak self] in self!.menu() })
    if !separate && m.saved.loginAsked != true { m.setLogin(true); m.saved.loginAsked = true; m.save() }   // on from the first run; Settings turns it off
    if !CommandLine.arguments.contains("--background") { main.show(m, nil) }
    center?.requestAuthorization(options: [.alert, .sound]) { ok, e in
      try? "\(Date()) allowed: \(ok) \(e.map { "\($0)" } ?? "")\n".write(to: dataDir.appendingPathComponent("alerts-status.txt"), atomically: true, encoding: .utf8)
      DispatchQueue.main.async { self.m.alerts() } }
    m.refresh()
    Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in self.m.refresh() }
    Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in self.m.tick() }
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in self.m.tick(); DispatchQueue.main.asyncAfter(deadline: .now() + 15) { self.m.refresh() } }
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in self.place() }
  }
  /// Opening the app again brings up its window.
  func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { main.show(m, nil); return false }
  /// Keeps the top left corner where it was put, and the whole widget on screen.
  func place() {
    let main = NSScreen.screens.first?.visibleFrame ?? .zero; var x = m.saved.x ?? Double(main.minX) + 172, top = m.saved.top ?? Double(main.maxY) - 33
    let v = (NSScreen.screens.first { $0.frame.insetBy(dx: -20, dy: -20).contains(NSPoint(x: x + 159, y: top - 20)) } ?? NSScreen.screens.first)?.visibleFrame ?? main
    x = min(max(x, v.minX + 4), v.maxX - size.width - 4); top = max(min(top, v.maxY - 4), v.minY + size.height + 4)
    let r: CGFloat = m.saved.expanded ? 20 : 14; glass.maskImage = { let i = NSImage(size: NSSize(width: 2 * r + 1, height: 2 * r + 1), flipped: false) { NSColor.black.setFill(); NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill(); return true }; i.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r); i.resizingMode = .stretch; return i }()
    panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true); panel.invalidateShadow()
  }
  func toggle() { m.saved.expanded.toggle(); if !m.saved.expanded { m.showAll = false }; m.save() }
  func menu() -> NSMenu { let n = NSMenu(); n.autoenablesItems = false
    func add(_ t: String, _ s: Selector) { let i = NSMenuItem(title: t, action: s, keyEquivalent: ""); i.target = self; n.addItem(i) }
    add("Open Quartermaster", #selector(openApp)); n.addItem(.separator()); add("Check Now", #selector(check)); if m.claudeStopped { add("Resume Claude Checks", #selector(resume)) }; add(m.saved.expanded ? "Show Less" : "Show Details", #selector(flip)); add("Reminders…", #selector(remind)); add("Send a Test Alert", #selector(test)); n.addItem(.separator()); add(m.atLogin ? "Quit Until Next Login" : "Quit", #selector(quit)); return n }
  @objc func check() { m.refresh(fresh: true) }; @objc func flip() { toggle() }; @objc func quit() { NSApp.terminate(nil) }; @objc func openApp() { main.show(m, nil) }
  @objc func resume() { m.resumeClaude(); m.refresh(fresh: true) }
  @objc func remind() { main.show(m, .reminders) }
  @objc func test() { m.post("Quartermaster test alert", "Alerts are working.") }
  func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler h: @escaping (UNNotificationPresentationOptions) -> Void) { h([.banner, .sound, .list]) }
}

#if UITEST
if let i = CommandLine.arguments.firstIndex(of: "--selftest") { exit(selftest(CommandLine.arguments.dropFirst(i + 1).first) ? 0 : 1) }
#endif
signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared; app.setActivationPolicy(.accessory); let delegate = App(); app.delegate = delegate
#if UITEST
uitest(delegate)
#endif
app.run()

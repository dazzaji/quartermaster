import SwiftUI
import AppKit
import Combine

/// What is left, always in the menu bar. Orange means an allowance is dropping fast, nearly gone or can't be read.
final class MenuBar: NSObject, NSPopoverDelegate { let m: Model, sprints = SprintDraft(), open: (Page?) -> Void, menu: () -> NSMenu; private(set) var item: NSStatusItem?; let popover = NSPopover(); private var watch: AnyCancellable?, before: NSRunningApplication?
  init(_ m: Model, open: @escaping (Page?) -> Void, menu: @escaping () -> NSMenu) { self.m = m; self.open = open; self.menu = menu; super.init()
    popover.behavior = .transient; popover.appearance = NSAppearance(named: .darkAqua)
    let h = NSHostingController(rootView: MenuView(m: m, d: sprints, open: { [weak self] p in self?.popover.close(); self?.open(p) })); h.sizingOptions = .preferredContentSize; popover.contentViewController = h
    watch = m.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }; update(); m.moveMenu = { [weak self] in self?.move() }; m.typing = { [weak self] in self?.typing() }; popover.delegate = self; look() }
  /// Typing needs the app in front. Closing the panel gives the front back to the app that had it.
  private func typing() { guard popover.isShown else { return }; if !NSApp.isActive { before = NSWorkspace.shared.frontmostApplication; NSApp.activate(ignoringOtherApps: true) }; popover.contentViewController?.view.window?.makeKey() }
  func popoverDidClose(_ n: Notification) { if let b = before, NSApp.isActive, NSApp.activationPolicy() == .accessory { b.activate() }; before = nil }
  // A full menu bar pushes items under the camera notch, where macOS draws them but nobody can see them.
  private func look(after s: Double = 4) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in self?.check() } }
  var tucked: Bool { guard let w = item?.button?.window, let x = (w.screen ?? NSScreen.main)?.auxiliaryTopRightArea else { return false }; return underNotch(w.frame.minX, seen: w.occlusionState.contains(.visible), notchEnds: x.minX) }
  func check() { let t = tucked
    if t, m.saved.menuNarrow != true { m.saved.menuNarrow = true; m.save(); update(); look(); return }   // the narrow form may be enough
    if m.menuHidden != t { m.menuHidden = t }; look(after: 60) }
  /// Puts the item to the right of the notch. It can push another icon out of sight, so only the owner asks for this.
  func move(_ n: Int = 0) { guard n < 4, let x = NSScreen.main, let r = x.auxiliaryTopRightArea else { return }
    if let i = item { popover.close(); NSStatusBar.system.removeStatusItem(i); item = nil }
    if !separate { UserDefaults.standard.set(Double(x.frame.maxX - r.minX) - 60 - 40 * Double(n), forKey: "NSStatusItem Preferred Position " + place) }; m.saved.menuNarrow = true; m.save(); update()
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in guard let s = self else { return }; if s.tucked, !separate { s.move(n + 1) } else { s.m.menuHidden = s.tucked } } }
  func update() {
    guard m.menuBarOn else { if let i = item { popover.close(); NSStatusBar.system.removeStatusItem(i); item = nil }; return }
    if item == nil { let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); if !separate { i.autosaveName = place }; i.button?.target = self; i.button?.action = #selector(click); i.button?.sendAction(on: [.leftMouseUp, .rightMouseUp]); item = i }
    let l = m.menuLines; item!.button?.image = menuImage(l); item!.button?.setAccessibilityLabel("Quartermaster. " + l.map(\.spoken).joined(separator: ". ")); item!.button?.toolTip = l.map(\.spoken).joined(separator: "\n") }
  @objc func click() { guard let b = item?.button else { return }
    if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true { menu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b); return }
    if popover.isShown { popover.close() } else { m.tick(); m.refresh(); popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); popover.contentViewController?.view.window?.makeKey() } } }

let place = "usage"
/// Macs with a camera notch have a taller menu bar. The smaller text is used if any screen has the ordinary one.
var tallMenuBar: Bool { !NSScreen.screens.isEmpty && NSScreen.screens.allSatisfy { $0.frame.maxY - $0.visibleFrame.maxY >= 30 } }
func underNotch(_ x: CGFloat, seen: Bool, notchEnds: CGFloat) -> Bool { !seen && x < notchEnds + 36 }

struct MenuLine { var name: String; var left: Int?; var warn: Bool; var fast: Bool; var spoken: String }
/// Two lines side by side with the icons. Condensed letters are a third taller than ordinary ones of the same width.
func menuImage(_ l: [MenuLine], tall: Bool = tallMenuBar) -> NSImage {
  let size: CGFloat = l.count > 1 ? (tall ? 13.5 : 12) : 15, plain = !l.contains(where: \.warn), unit = l.contains { $0.name.count == 2 } ? "" : "%"   // no room for it in the narrow form
  func text(_ x: MenuLine) -> NSAttributedString { let c: NSColor = plain ? .black : x.warn ? .systemOrange : .labelColor
    let s = NSMutableAttributedString(string: x.name + " ", attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold, width: .condensed), .foregroundColor: c])
    s.append(NSAttributedString(string: (x.left.map { "\($0)\(unit)" } ?? "–") + (x.fast ? " ↓" : ""), attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold, width: .condensed), .foregroundColor: c])); return s }
  let t = l.map(text), w = (t.map { $0.size().width }.max() ?? 10).rounded(.up), h: CGFloat = tall ? 27 : 22, cap = NSFont.systemFont(ofSize: size, weight: .bold, width: .condensed)
  let i = NSImage(size: NSSize(width: w, height: h), flipped: true) { _ in let gap = (h - cap.capHeight * CGFloat(t.count)) / CGFloat(t.count + (t.count > 1 ? 0 : 1))   // half a gap above and below two lines, a whole one between them
    for (k, s) in t.enumerated() { let base = (t.count > 1 ? gap / 2 : gap) + CGFloat(k) * (cap.capHeight + gap) + cap.capHeight; s.draw(at: NSPoint(x: 0, y: base - cap.ascender)) }; return true }
  i.isTemplate = plain; return i }

extension Model {
  var menuBarOn: Bool { get { saved.menuBarOff != true } set { saved.menuBarOff = !newValue; saved.menuNarrow = nil; menuHidden = false; save(); objectWillChange.send() } }
  var installed: [String] { providers.filter { $0 == "claude" ? hasClaude : hasCodex } }
  func weekNow(_ p: String) -> Meter? { p == "claude" ? claudeNow?.week : codexNow?.week }
  func readAt(_ p: String) -> Date? { p == "claude" ? claudeNow?.at : codexNow?.at }
  func pace(_ p: String) -> Pace? { guard let w = weekNow(p), let at = readAt(p) else { return nil }; return usagePace(history[p] ?? [], used: w.used, now: at) }
  var menuLines: [MenuLine] { let l = installed.map { p -> MenuLine in let n = providerName(p), left = weekNow(p)?.left, x = pace(p), fast = x?.fast == true
      return MenuLine(name: saved.menuNarrow == true ? (p == "claude" ? "Cl" : "Cx") : n, left: left, warn: fast || (p == "claude" && claudeNow?.extra == true && basePolicy?.paid != true) || (p == "codex" && creditsWaiting) || left.map { $0 <= 20 } ?? !busy, fast: fast, spoken: left.map { "\(n): \($0)% left" + (x.map { ". \($0.text)" } ?? "") } ?? "\(n) \(busy ? "is being checked" : "can’t be read")") }
    return l.isEmpty ? [MenuLine(name: "Usage", left: nil, warn: true, fast: false, spoken: "Nothing to read yet")] : l }
}
func usagePace(_ l: [Point], used: Double, now: Date) -> Pace? { pace(l, used: used, now: now) }
func providerName(_ p: String) -> String { p == "claude" ? "Claude" : "Codex" }

struct MenuView: View { @ObservedObject var m: Model; @ObservedObject var d: SprintDraft; let open: (Page?) -> Void
  private let dim = Color(white: 0.72)
  private func t(_ s: String, _ z: CGFloat = 12, _ w: Font.Weight = .regular, _ c: Color = .white) -> Text { Text(s).font(.system(size: z, weight: w)).foregroundColor(c) }
  var body: some View { VStack(alignment: .leading, spacing: 13) {
      ForEach(m.installed, id: \.self) { p in let w = m.weekNow(p), x = m.pace(p)
        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .firstTextBaseline, spacing: 4) { t(providerName(p), 14, .semibold); Spacer(); if let w { t("\(w.left)%", 19, .bold, w.left <= 20 ? tone(w.left) : .white).monospacedDigit(); t("left", 12, .regular, dim) } else { t(m.busy ? "checking…" : "can’t read", 13, .medium, .warn) } }
          Bar(l: w?.left, h: 6)
          HStack { if let x { t(x.fast ? "Dropping fast: \(pct(x.used))% in \(x.minutes >= 60 ? "an hour" : "\(x.minutes) min")" : x.text, 12, x.fast ? .semibold : .regular, x.fast ? .warn : dim) } else if w != nil { t("Watching for changes", 12, .regular, dim) }
            Spacer(); if let r = w?.resets { t("resets in \(countdown(r, m.now))", 12, .regular, dim) } }
          ForEach(p == "claude" ? m.claudeNow?.models ?? [] : [], id: \.name) { z in HStack { t(z.name, 12, .regular, dim); Spacer(); t("\(z.meter.left)% left", 12, .medium, z.meter.left <= 20 ? tone(z.meter.left) : .white).monospacedDigit() } } }.accessibilityElement(children: .combine) }
      if m.installed.isEmpty { t("Install Claude Code or Codex and sign in.", 13) }
      if m.policy != nil { Divider(); SprintMenu(m: m, d: d, all: { open(.sprints) }) }
      if d.open == nil { Divider()   // makes room for the form
      VStack(alignment: .leading, spacing: 6) { t("Agents that checked", 12, .semibold); let l = m.checks.suffix(4).reversed().filter { m.now.timeIntervalSince($0.at) < 86400 }
        if l.isEmpty { t("None in the last day. Agents that don’t check can’t be shown.", 12, .regular, dim).fixedSize(horizontal: false, vertical: true) }
        ForEach(Array(l.enumerated()), id: \.offset) { _, c in HStack(spacing: 6) { t(stamp(c.at, "h:mm a"), 12, .regular, dim).monospacedDigit().frame(width: 58, alignment: .leading); t([c.agent ?? "Someone", c.task].compactMap { $0 }.joined(separator: " · ")).lineLimit(1); Spacer(); t(c.ok ? "OK" : "Hold", 12, .bold, c.ok ? Color(red: 0.42, green: 0.82, blue: 0.52) : .warn) } } } }
      Divider()
      let st = m.status; HStack(alignment: .top, spacing: 8) { Image(systemName: st.ok ? "checkmark.circle.fill" : "hand.raised.fill").foregroundStyle(st.ok ? Color(red: 0.42, green: 0.82, blue: 0.52) : Color.warn).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) { t(st.title, 12.5, .semibold); t(st.text, 11.5, .regular, dim).fixedSize(horizontal: false, vertical: true) } }
      HStack { Button("Open") { open(nil) }; Spacer(); Button("Check Now") { m.refresh(fresh: true) }.disabled(m.busy)
        if let p = m.policy { Button(p.hold ? "Allow New Work" : "Hold New Work") { m.change { $0["hold"] = !p.hold } } } }
    }.padding(16).frame(width: 320).environment(\.colorScheme, .dark) } }

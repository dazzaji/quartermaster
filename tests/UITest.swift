#if UITEST
import AppKit
/// Drives a separate copy of the widget with real mouse events and saves pictures of each state.
func uitest(_ a: App) {
  let out = ProcessInfo.processInfo.environment["SHOTS"]!; var bad = 0
  func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
  func t(_ n: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", n); if !ok { bad += 1 } }
  func ev(_ k: NSEvent.EventType, _ p: NSPoint) { let e = NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: a.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!; a.panel.sendEvent(e) }
  /// x from the left, y from the top
  func click(_ x: CGFloat, _ y: CGFloat) { let p = NSPoint(x: x, y: a.panel.frame.height - y); ev(.leftMouseDown, p); wait(0.05); ev(.leftMouseUp, p); wait(0.5) }
  func drag(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat) { let p = NSPoint(x: x, y: a.panel.frame.height - y); ev(.leftMouseDown, p); for _ in 0..<10 { ev(.leftMouseDragged, NSPoint(x: p.x + dx / 10, y: p.y - dy / 10)); wait(0.01) }; ev(.leftMouseUp, p); wait(0.5) }
  func shot(_ n: String) { wait(0.3); let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(a.panel.windowNumber)", "\(out)/\(n).png"]; try! p.run(); p.waitUntilExit() }
  Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { _ in let m = a.m; setvbuf(stdout, nil, _IOLBF, 0)
    m.hasClaude = true; m.hasCodex = true
    let now = Date(), r = now.addingTimeInterval(6 * 86400 + 9 * 3600)
    m.claude = ClaudeReading(at: now, week: Meter(used: 2, resets: r), models: [ModelLimit(name: "Fable", meter: Meter(used: 3, resets: r))], session: nil, signInBy: now.addingTimeInterval(3 * 86400))
    m.codex = CodexReading(at: now, week: Meter(used: 35, resets: now.addingTimeInterval(5 * 86400 + 2000)), short: nil, resets: 1, resetExpires: now.addingTimeInterval(4 * 86400 + 7 * 3600)); wait(0.4)
    if CommandLine.arguments.contains("clicks") {
    let thin = a.panel.frame; t("starts thin", thin.height < 50); shot("thin")
    click(150, 20); let big = a.panel.frame; t("click opens it", m.saved.expanded && big.height > 300); t("top left corner stays put", big.minX == thin.minX && big.maxY == thin.maxY); shot("open")
    print("size", big.size)
    var opened = 0; let tok = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in opened += 1; let mn = n.object as! NSMenu
      if opened == 1 { RunLoop.main.add(Timer(timeInterval: 0.4, repeats: false) { _ in let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); let f = a.panel.frame; p.arguments = ["-x", "-R\(f.minX - 10),\(NSScreen.screens[0].frame.height - f.maxY - 10),620,460", "\(out)/menu.png"]; try! p.run(); p.waitUntilExit() }, forMode: .common) }
      RunLoop.main.add(Timer(timeInterval: 1, repeats: false) { _ in mn.cancelTracking() }, forMode: .common) }
    func menuClick(_ k: NSEvent.EventType, _ up: NSEvent.EventType, _ f: NSEvent.ModifierFlags) { for x in [k, up] { a.panel.sendEvent(NSEvent.mouseEvent(with: x, location: NSPoint(x: 150, y: a.panel.frame.height - 20), modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: a.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }; wait(0.4) }
    click(271, 22); t("menu button opens the menu", opened == 1 && m.saved.expanded)
    menuClick(.leftMouseDown, .leftMouseUp, .control); t("Control-click opens the menu, open view", opened == 2 && m.saved.expanded)
    click(296, 22); t("arrow closes it", !m.saved.expanded && a.panel.frame == thin)
    menuClick(.leftMouseDown, .leftMouseUp, .control); t("Control-click opens the menu, thin strip", opened == 3 && !m.saved.expanded)
    menuClick(.rightMouseDown, .rightMouseUp, []); t("right-click opens the menu, thin strip", opened == 4 && !m.saved.expanded); NotificationCenter.default.removeObserver(tok)
    drag(150, 20, 120, 90); let mv = a.panel.frame; t("drag moves it", abs(mv.minX - thin.minX - 120) < 2 && abs(thin.maxY - mv.maxY - 90) < 2); t("a drag is not a click", !m.saved.expanded)
    drag(150, 20, 0, 2000); let low = a.panel.frame; t("cannot be lost off screen", low.minY >= NSScreen.screens[0].visibleFrame.minY)
    click(150, 20); t("opens fully on screen from the bottom", a.panel.frame.minY >= NSScreen.screens[0].visibleFrame.minY && a.panel.frame.height > 300)
    let top = a.panel.frame.height; let n = m.items.count
    let i = m.items.firstIndex { $0.id == "weekly-reset" }!, y = top - 15 - (n > 4 ? 20 : 0) - CGFloat(min(4, n) - i) * 21 + 10   // the row's button
    click(246, y); t("Mark used removes it", m.saved.used["weekly-reset"] == 1 && !m.items.contains { $0.id == "weekly-reset" }); shot("marked")
    m.undoMark(); wait(0.4); t("Undo brings it back", m.items.contains { $0.id == "weekly-reset" })
    click(40, a.panel.frame.height - 22); t("\"more\" shows every date", m.showAll); shot("all")
    } else if CommandLine.arguments.contains("reminders") {
      func remindKey(_ k: String) -> Item { m.allItems.first { $0.key == k }! }
      func file() -> String { (try? String(contentsOf: folder.appendingPathComponent("dates.json"), encoding: .utf8)) ?? "" }
      m.saved.expanded = true; wait(0.4); click(270, a.panel.frame.height - 24); wait(0.6)
      let w = a.reminders.window; t("Reminders button opens the window", w?.isVisible == true && m.saved.expanded); guard let w else { print("FAILED"); exit(1) }
      func snap(_ n: String) { wait(0.4); let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", "\(out)/\(n).png"]; try! p.run(); p.waitUntilExit() }
      snap("reminders")
      let c0 = remindKey("weekly-reset").remind, y = w.frame.height - 184   // the times in the second row, the Claude reset
      var hits: Set<String> = []; for x in stride(from: 30.0, to: 640.0, by: 24) { let b = Set(remindKey("weekly-reset").remind); let p = NSPoint(x: x, y: y)
        for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); wait(0.05) }
        hits.formUnion(b.symmetricDifference(Set(remindKey("weekly-reset").remind))) }
      print("clicked", hits.sorted()); t("clicking a time turns it on or off", hits.contains("6h") && hits.contains("12h")); t("times already gone cannot be clicked", !hits.contains("5d") && !hits.contains("7d"))
      m.saved.remind = nil; m.saved.shown = []; t("back to the usual times", remindKey("weekly-reset").remind == c0)
      let v = RemindersView(m: m, d: a.reminders.draft), it = remindKey("weekly-reset"); func enter(_ n: String, _ u: String = "h") -> Bool { v.d.otherFor = it.id; v.d.number = n; v.d.unit = u; v.addOther(remindKey("weekly-reset")); return v.d.otherFor == nil }
      v.d.otherFor = it.id; v.d.number = "33"; v.d.unit = "h"; snap("other")
      t("33 hours before", enter("33") && remindKey("weekly-reset").alerts.contains { $0.at == it.due.addingTimeInterval(-33 * 3600) } && remindKey("weekly-reset").remind.count == c0.count + 1)
      let ds = dueAlerts(m.allItems, now: it.due.addingTimeInterval(-33 * 3600), installed: Date(), shown: Set(m.allItems.flatMap { $0.alerts }.filter { $0.at < it.due.addingTimeInterval(-33 * 3600) }.map(\.id))); t("it goes off at that moment", ds.count == 1 && ds[0].title == "Use weekly reset")
      snap("other-added"); t("the same time is not added twice", enter("33") && remindKey("weekly-reset").remind.count == c0.count + 1)
      t("bad or passed times are refused", !enter("abc") && !enter("0") && !enter("-4") && !enter("1000") && !enter("900") && remindKey("weekly-reset").remind.count == c0.count + 1); v.d.otherFor = nil
      m.toggleReminder(remindKey("weekly-reset"), "3h"); t("it stays when other times change", remindKey("weekly-reset").remind.contains("33h"))
      m.toggleReminder(remindKey("weekly-reset"), "33h"); t("clicking it removes it", !remindKey("weekly-reset").remind.contains("33h"))
      m.toggleReminder(remindKey("codex-reset"), "6h"); t("the Codex choice is kept for later resets", m.saved.remind?["codex-reset"]?.contains("6h") == true)
      let before = m.saved.shown.count; m.setHour(18); t("the hour changes every day reminder", Calendar.current.component(.hour, from: remindKey("credit").alerts[0].at) == 18); m.setHour(10)
      t("times gone by are not sent late", dueAlerts(m.allItems, now: Date(), installed: .distantPast, shown: Set(m.saved.shown)).isEmpty && m.saved.shown.count >= before)
      m.addOwn("New bonus credit", Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date().addingTimeInterval(9 * 86400))!); let own = m.items.first { $0.own }!; t("adding an item", own.name == "New bonus credit" && own.alerts.count == 5 && file().contains("New bonus credit"))
      m.setDue(remindKey("credit"), Date().addingTimeInterval(20 * 86400)); let again = try! loadDates(folder.appendingPathComponent("dates.json")); t("a changed date is saved, the rest is untouched", again.count == 5 && abs(again.first { $0.id == "credit" }!.due.timeIntervalSinceNow - 20 * 86400) < 5 && again[0].tip != nil && again.first { $0.id == "model-resets" }!.count == 3)
      a.reminders.draft.adding = true; snap("reminders-add")
      m.removeOwn(own); t("removing it", !m.items.contains { $0.own } && !file().contains("New bonus credit"))
      try! "not json".write(to: folder.appendingPathComponent("dates.json"), atomically: true, encoding: .utf8); m.addOwn("x", Date().addingTimeInterval(86400 * 3)); t("an unreadable dates file is never overwritten", file() == "not json")
    } else {
    m.claude = ClaudeReading(at: now, week: Meter(used: 84, resets: r), models: [ModelLimit(name: "Fable", meter: Meter(used: 100, resets: r))], session: nil, signInBy: nil); m.saved.expanded = true; wait(0.4); shot("limit-open"); m.saved.expanded = false; wait(0.3); shot("limit-thin")
    m.claude!.at = now.addingTimeInterval(-1800); m.claudeFail = .signIn; wait(0.3); t("old reading is not shown as current", m.claudeNow == nil); shot("signin-thin"); m.saved.expanded = true; wait(0.3); shot("signin-open")
    m.claudeFail = nil; m.claude = ClaudeReading(at: now, week: Meter(used: 2, resets: r), session: nil, signInBy: nil); m.hasCodex = false; m.codex = nil; wait(0.4); let one = a.panel.frame.height; shot("claude-only"); m.saved.expanded = false; wait(0.3); shot("claude-only-strip")
    m.hasCodex = true; m.saved.expanded = true; wait(0.4); t("only the installed programs take up room", one < a.panel.frame.height - 40)
    m.stopClaude(true); m.claudeFail = .spent; m.claude = nil; wait(0.3); t("stopped checks can be resumed from the menu", m.banner?.title == "Claude checks stopped" && a.menu().items.contains { $0.title == "Resume Claude Checks" }); shot("stopped")
    a.resume(); wait(0.2); t("resuming clears it", !m.claudeStopped && !a.menu().items.contains { $0.title == "Resume Claude Checks" } && m.claudeFail == nil)
    m.hasClaude = false; m.hasCodex = false; m.claude = nil; wait(0.3); t("nothing installed is explained", m.banner?.title == "Nothing to read yet"); shot("nothing") }
    print(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1) } }
#endif

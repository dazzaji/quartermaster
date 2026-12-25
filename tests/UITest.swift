#if UITEST
import AppKit
import SwiftUI
/// Draws a view into a picture. It never records the screen, so macOS has nothing to ask permission for.
func picture(_ v: NSView, _ path: String) { guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }; NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); NSColor(white: 0.25, alpha: 1).setFill(); NSBezierPath(roundedRect: v.bounds, xRadius: 12, yRadius: 12).fill(); NSGraphicsContext.restoreGraphicsState()
  v.cacheDisplay(in: v.bounds, to: r)
  for d in views(v, NSScrollView.self).compactMap(\.documentView) { let see = d.visibleRect; guard !see.isEmpty, let p = d.bitmapImageRepForCachingDisplay(in: see) else { continue }   // scrolling content is drawn on its own
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: p); NSColor(white: 0.155, alpha: 1).setFill(); NSRect(origin: .zero, size: p.size).fill(); NSGraphicsContext.restoreGraphicsState()
    d.cacheDisplay(in: see, to: p); var at = d.convert(see, to: v); if v.isFlipped { at.origin.y = v.bounds.height - at.maxY }
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); NSColor(white: 0.155, alpha: 1).setFill(); at.fill(); p.draw(in: at); NSGraphicsContext.restoreGraphicsState() }
  try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }

func views<T: NSView>(_ v: NSView, _ t: T.Type) -> [T] { v.subviews.flatMap { ($0 as? T).map { [$0] } ?? views($0, t) } }

/// Drives a separate copy of the widget with real mouse events and saves pictures of each state.
func uitest(_ a: App) {
  let out = ProcessInfo.processInfo.environment["SHOTS"]!; var bad = 0
  func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
  func t(_ n: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", n); if !ok { bad += 1 } }
  func ev(_ k: NSEvent.EventType, _ p: NSPoint) { let e = NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: a.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!; a.panel.sendEvent(e) }
  /// x from the left, y from the top
  func click(_ x: CGFloat, _ y: CGFloat) { let p = NSPoint(x: x, y: a.panel.frame.height - y); ev(.leftMouseDown, p); wait(0.05); ev(.leftMouseUp, p); wait(0.5) }
  func drag(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat) { let p = NSPoint(x: x, y: a.panel.frame.height - y); ev(.leftMouseDown, p); for _ in 0..<10 { ev(.leftMouseDragged, NSPoint(x: p.x + dx / 10, y: p.y - dy / 10)); wait(0.01) }; ev(.leftMouseUp, p); wait(0.5) }
  func shot(_ n: String) { wait(0.3); picture(a.panel.contentView!, "\(out)/\(n).png") }
  Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { _ in let m = a.m; setvbuf(stdout, nil, _IOLBF, 0)
    m.hasClaude = true; m.hasCodex = true
    let now = Date(), r = now.addingTimeInterval(6 * 86400 + 9 * 3600)
    m.claude = ClaudeReading(at: now, week: Meter(used: 2, resets: r), models: [ModelLimit(name: "Fable", meter: Meter(used: 3, resets: r))], session: nil, signInBy: now.addingTimeInterval(3 * 86400), extra: false)
    m.codex = CodexReading(at: now, week: Meter(used: 35, resets: now.addingTimeInterval(5 * 86400 + 2000)), short: nil, resets: 1, resetExpires: now.addingTimeInterval(4 * 86400 + 7 * 3600)); wait(0.4)
    if CommandLine.arguments.contains("clicks") {
    let thin = a.panel.frame; t("starts thin", thin.height < 50); shot("thin")
    click(150, 20); let big = a.panel.frame; t("click opens it", m.saved.expanded && big.height > 300); t("top left corner stays put", big.minX == thin.minX && big.maxY == thin.maxY); shot("open")
    print("size", big.size)
    var opened = 0; let tok = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in opened += 1; let mn = n.object as! NSMenu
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
    } else if CommandLine.arguments.contains("window") {
      // the next time the clock shows this hour, that many days from now
      func ahead(_ days: Double, _ hour: Int) -> Date { Calendar.current.nextDate(after: now.addingTimeInterval(days * 86400), matching: DateComponents(hour: hour, minute: 0), matchingPolicy: .nextTime)! }
      m.claude = ClaudeReading(at: now, week: Meter(used: 29, resets: ahead(4, 9)), models: [ModelLimit(name: "Fable", meter: Meter(used: 12, resets: r))], session: nil, signInBy: nil, extra: false)
      m.codex = CodexReading(at: now, week: Meter(used: 42, resets: ahead(3, 15)), short: nil, resets: 0, resetExpires: nil, credits: "5")
      t("nothing but the widget shows at first", a.main.window == nil && NSApp.activationPolicy() == .accessory)
      _ = a.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false); wait(0.8); let w = a.main.window!, s = a.main.screen
      t("opening the app again shows the window", w.isVisible && NSApp.activationPolicy() == .regular)
      func snap(_ n: String) { wait(0.5); picture(w.contentView!.superview!, "\(out)/\(n).png") }
      func send(_ k: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) { w.sendEvent(NSEvent.mouseEvent(with: k, location: NSPoint(x: x, y: w.contentView!.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); wait(0.05) }
      func press(_ x: CGFloat, _ y: CGFloat) { send(.leftMouseDown, x, y); send(.leftMouseUp, x, y); wait(0.3) }
      func pull(_ x: CGFloat, _ y: CGFloat, to z: CGFloat) { send(.leftMouseDown, x, y); for i in 1...5 { send(.leftMouseDragged, x, y + (z - y) * CGFloat(i) / 5) }; send(.leftMouseUp, x, z); wait(0.3) }
      func file() -> [String: Any] { (try? readPolicy()) ?? [:] }
      t("first limits are ready", m.policy?.limits == ["claude": 80, "codex": 80] && m.status.ok); m.setPlan("claude", evenPace); m.setFlat("codex", 60); m.setModel("fable", 30); t("today follows the plan", m.policy?.day["claude"] == 3 && m.policy?.limits["claude"] == 45 && m.status.ok); snap("usage")
      m.change { $0["hold"] = true }; t("hold new work", !m.status.ok && file()["hold"] as? Bool == true); snap("hold"); m.change { $0["hold"] = false }
      m.claude!.week.used = 45; t("the app gives the same answer as the command", !m.status.ok && m.status.title == "Claude work is on hold"); m.claude!.week.used = 29
      m.claude!.models[0].meter.used = 31; t("one model at its limit", m.status.ok && m.status.text.contains("Fable")); m.claude!.models[0].meter.used = 12
      noteCredits("0", Date()); noteCredits("4", Date()); t("a changed credit balance is shown", m.creditsWaiting && !m.status.ok); m.codex!.credits = "0"; m.acceptBalance(); t("a balance the window hasn’t shown is not accepted", m.creditsWaiting); m.codex!.credits = "4"; m.acceptBalance(); t("and can be accepted", !m.creditsWaiting && m.status.ok)
      m.claude!.extra = true; t("paid extra usage puts Claude on hold and turns the menu bar orange", m.status.title == "Claude work is on hold" && m.status.text.contains("paid extra usage is on") && m.menuLines[0].warn && !m.menuLines[1].warn && m.paidLine("claude")?.warn == true && paidNews(m)?.key == "extra"); snap("paid-on")
      m.allowPaid(true); t("the owner can allow it for a day", m.status.ok && !m.menuLines[0].warn && (86000...86400).contains(m.policy!.paidUntil!.timeIntervalSince(Date())) && paidNews(m)?.title == "Paid usage is allowed"); m.allowPaid(false); t("and block it again", !m.status.ok && file()["paid_usage_until_utc"] == nil)
      m.claude!.extra = nil; t("not knowing also holds", m.status.text.contains("Can’t confirm") && !m.status.ok); m.claude!.extra = false; t("and off is fine", m.status.ok && paidNews(m) == nil)
      let read = m.claude!; m.claude!.at = m.now.addingTimeInterval(-3600); t("no new reading for an hour: agents go by an estimate, and it says so", m.status.ok && m.claudeNow == nil && m.status.text.contains("There is no new Claude reading since") && m.status.text.contains("about \(show(read.week.used + 2))% used"))
      m.claude!.extra = true; t("an estimate never hides paid usage", !m.status.ok); m.claude = read; m.claude!.at = m.now.addingTimeInterval(-13 * 3600); t("and it runs out", !m.status.ok && m.status.text.contains("no new Claude reading for 13 hours")); m.claude = read; t("a new reading puts it right", m.status.ok && !m.status.text.contains("estimate"))
      let side: CGFloat = 115   // the first page in the sidebar, from the top
      for (i, p) in Page.allCases.enumerated() { press(90, side + CGFloat(i) * 35); t("the \(p.rawValue) page opens", s.page == p) }
      press(90, side + 35); snap("limits")
      // The plan's bars: seven across the page, 200 points tall.
      let left: CGFloat = 190 + 22 + 16, each = (w.contentView!.frame.width - left - 22 - 16 + 14) / 7; func x(_ d: Int) -> CGFloat { left + each * CGFloat(d) + (each - 14) / 2 }
      let base: CGFloat = 369
      pull(x(3), base - 120, to: base - 160); var l = m.policy!.week("claude"); print(l); t("dragging a day up carries later days along", l[3] >= 75 && l[3] <= 85 && l[4] >= l[3] && l[2] == 45 && l == l.sorted())
      pull(x(3), base - 100, to: base - 40); l = m.policy!.week("claude"); print(l); t("dragging it down carries earlier days along", l[3] <= 25 && l[2] <= l[3] && l == l.sorted())
      m.setFlat("claude", 80); wait(0.2); pull(x(1), base - 160, to: base - 100); t("with one limit, any bar moves every day", m.policy!.daily["claude"] == nil && (45...55).contains(m.policy!.flat["claude"]!)); snap("limits-flat")
      m.setPlan("claude", bigDay(1)); t("a big day, then holding", m.policy!.week("claude") == [15, 60, 60, 60, 75, 85, 95]); m.setPlan("claude", evenPace)
      // The budget: 29% used by the third day, 6% of it today.
      let st = dayStarts(m.claude!.week.resets!); try? FileManager.default.removeItem(at: dataDir.appendingPathComponent("history-claude.json"))
      for (h, u) in [(6.0, 4.0), (16, 9), (23, 11), (32, 17), (42, 22), (47.9, 23)] { remember("claude", st[0].addingTimeInterval(h * 3600), u) }; remember("claude", min(Date().addingTimeInterval(-60), st[2].addingTimeInterval(300)), 23);   // the app reads soon after a day begins, whatever the time is now
      m.tick(); s.provider = "claude"; press(90, side + 2 * 35); snap("budget")
      let g = m.budget("claude")!; print(g); t("today and the past are told apart", g.day == 2 && g.past == [11, 12] && abs(g.today - 6) < 0.01); t("an even share", abs(g.days[2] - 77 / 5) < 0.01 && abs(g.days[6] - 77 / 5) < 0.01)
      func bars() -> [NSRect] { views(w.contentView!, Grab.Pad.self).map { p in var f = p.convert(p.bounds, to: nil); f.origin.y = w.contentView!.frame.height - f.maxY; return f }.sorted { $0.minX < $1.minX } }   // measured from the top
      let day = bars(); t("only today and later days can be dragged", day.count == 5 && day.allSatisfy { $0.height == 170 }); let bottom = day[0].maxY, top = 30.0
      pull(x(0), bottom - 40, to: bottom - 120); t("the past can't be changed", m.policy!.chosen("claude", m.claude!.week.resets).isEmpty)
      pull(day[2].midX, bottom - 170 * 15 / top, to: bottom - 170 * 25 / top); var b = m.budget("claude")!; print(b.days); t("giving one day more takes from the others", (24...26).contains(b.days[4]) && abs(b.days[2] - (77 - b.days[4]) / 4) < 0.01 && abs(b.days[2...].reduce(0, +) - 77) < 0.01); snap("budget-set")
      pull(day[2].midX, bottom - 60, to: bottom - 3000); b = m.budget("claude")!; t("no more than there is", b.days[4] == 71 && b.today <= 6.01 && b.days[6] >= 0 && b.days[2...].reduce(0, +) <= 77.01); m.clearShares("claude"); t("and split evenly again", abs(m.budget("claude")!.days[4] - 77 / 5) < 0.01)
      m.setShare("claude", 2, 7); m.change { r in var b = r["budget"] as! [String: Any]; b["enforce"] = true; r["budget"] = b }; t("today's budget can be a limit", m.policy!.limits["claude"] == 30 && !m.status.ok && m.policy!.whole["claude"] == 45); m.change { $0["budget"] = nil }; t("and off again", m.status.ok)
      m.setShare("claude", 5, 20); m.claude!.week.used = 45; b = m.budget("claude")!; t("going over takes from later days, and set days keep theirs", b.days[5] == 20 && abs(b.days[6] - (55 - 20) / 3) < 0.01); snap("budget-over"); m.claude!.week.used = 29; m.clearShares("claude")
      // The menu bar
      t("nothing unusual is plain", !m.menuLines.contains { $0.warn } && a.bar.item?.button?.image?.isTemplate == true && m.menuLines.map(\.left) == [71, 58])
      remember("claude", Date().addingTimeInterval(-1500), 24); m.tick(); m.claude!.at = Date(); wait(0.2); t("a fast drop is marked", m.menuLines[0].fast && m.menuLines[0].spoken.contains("5% used in the last 25 min") && a.bar.item?.button?.image?.isTemplate == false); let mb = NSImageView(image: a.bar.item!.button!.image!); mb.frame = NSRect(origin: .zero, size: mb.image!.size); picture(mb, "\(out)/menubar.png")
      record(Check(at: Date().addingTimeInterval(-600), agent: "Codex", provider: "codex", task: nil, ok: true, used: 42, limit: 60, why: "x")); m.tick(); let pv = NSHostingView(rootView: MenuView(m: m, d: SprintDraft(), open: { _ in })); pv.setFrameSize(pv.fittingSize); let pw = NSWindow(contentRect: pv.frame, styleMask: .borderless, backing: .buffered, defer: false); pw.isReleasedWhenClosed = false; pw.appearance = NSAppearance(named: .darkAqua); pw.contentView = pv; wait(0.3); picture(pv, "\(out)/menu.png"); s.page = .usage; snap("usage-fast")
      m.saved.menuNarrow = nil; a.bar.update(); let wide = a.bar.item!.button!.image!.size.width; m.saved.menuNarrow = true; a.bar.update(); t("a full menu bar gets a narrower item", a.bar.item!.button!.image!.size.width < wide - 20 && m.menuLines[0].spoken.hasPrefix("Claude"))
      for (n, tall) in [("tall", true), ("short", false)] { let i = menuImage(m.menuLines, tall: tall);  let iv = NSImageView(image: i); iv.frame = NSRect(origin: .zero, size: i.size); picture(iv, "\(out)/menubar-\(n).png") }; t("the taller text takes little more room than the first version’s 29 points", menuImage(m.menuLines.map { MenuLine(name: $0.name, left: 43, warn: false, fast: false, spoken: "") }, tall: true).size.width <= 31)
      t("an item under the notch counts as hidden", underNotch(767, seen: false, notchEnds: 825) && underNotch(842, seen: false, notchEnds: 825) && !underNotch(867, seen: true, notchEnds: 825) && !underNotch(1200, seen: false, notchEnds: 825))
      m.menuHidden = true; a.main.show(m, .settings); m.menuHidden = true; snap("settings-hidden"); m.menuHidden = false
      m.menuBarOn = false; wait(0.2); t("the menu bar can be turned off", a.bar.item == nil); m.menuBarOn = true; wait(0.2); t("and on again", a.bar.item != nil)
      try? FileManager.default.removeItem(at: dataDir.appendingPathComponent("checks.json")); m.checks = []
      s.page = .sprints; snap("sprints-empty"); let v = MainView(m: m, s: s), d = s.sprint; d.begin(nil); t("nothing to save yet", d.problem(m) == ""); d.name = "Launch Sprint!"; t("it needs a percentage", d.problem(m) != nil)
      for bad in ["101", "2", "lots", "-5"] { d.amount["claude"] = bad; t("\(bad) is refused", d.problem(m) != nil) }; d.amount = ["claude": "75", "fable": " 90% "]; d.describing = true; d.about = "The launch app and its website. Not the blog."; t("and then it can be saved", d.problem(m) == nil); snap("sprints-form")
      d.end = d.start.addingTimeInterval(8 * 86400); t("no longer than seven days", d.problem(m) != nil); d.end = d.start.addingTimeInterval(2 * 86400); d.save(m); let e = try? effective(file(), task: "launch-sprint")
      t("a sprint gets its own limits", d.open == nil && e?.limits["claude"] == 75 && e?.models["fable"] == 90 && e?.limits["codex"] == 60 && m.policy?.limits["claude"] == 45 && m.policy?.models["fable"] == 30); d.begin(nil); d.name = "launch sprint"; d.amount["codex"] = "70"; t("a name is used once", d.problem(m) != nil)
      d.begin(m.sprintList[0]); t("what was saved comes back", d.amount == ["claude": "75", "fable": "90"] && d.about.hasPrefix("The launch app")); d.name = "Spring Release"; d.save(m); t("a new name keeps the old one", m.sprintList.count == 1 && m.sprintList[0].name == "spring-release" && taskKey(file(), "launch-sprint") == "spring-release"); d.begin(nil); d.name = "launch sprint"; d.amount["codex"] = "70"; t("an earlier name can't mean something else", d.problem(m)?.contains("spring-release") == true)
      d.begin(m.sprintList[0]); d.name = "launch-sprint"; d.save(m); t("and back", m.sprintList[0].name == "launch-sprint" && m.sprintList[0].was == ["spring-release"])
      var old = m.sprintList[0]; old.name = "long-one"; old.was = []; old.start = Date().addingTimeInterval(-6 * 86400); old.end = Date().addingTimeInterval(86400); old.by = "Codex"; try! saveSprint(old); m.tick(); d.begin(m.sprintList.first { $0.name == "long-one" }); d.end = Date().addingTimeInterval(5 * 86400); d.save(m); t("a running sprint can be extended", d.open == nil && m.sprintList.first { $0.name == "long-one" }.map { $0.end > Date().addingTimeInterval(4.9 * 86400) && $0.by == nil } == true)
      t("the owner is told of a sprint an agent set, once", sprintNews([old], told: []).first?.body.contains("Set by Codex") == true && sprintNews([old], told: [old.mark]).isEmpty && sprintNews(m.sprintList, told: []).isEmpty); m.remove(m.sprintList.first { $0.name == "long-one" }!); t("one can be removed", m.sprintList.count == 1)
      // The same sprints from the menu bar, typed into with real key presses
      func key(_ x: NSWindow, _ c: String) { for k in [NSEvent.EventType.keyDown, .keyUp] { x.sendEvent(NSEvent.keyEvent(with: k, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: x.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!) }; wait(0.02) }
      a.bar.click(); wait(0.6); let pop = a.bar.popover, md = a.bar.sprints; t("the menu opens", pop.isShown); func menuShot(_ n: String) { wait(0.6); if let c = pop.contentViewController?.view { picture(c, "\(out)/\(n).png") } }
      menuShot("menu-closed"); md.listed = true; menuShot("menu-list"); let small = pop.contentSize.height; md.begin(nil); m.typing?(); wait(0.8); let pop2 = pop.contentViewController!.view.window!; t("the name is ready to type in", pop2.firstResponder is NSTextView)
      if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.loginwindow" { print("SKIPPED the panel comes to the front for typing: the screen is locked") } else { t("the panel comes to the front for typing", pop2.isKeyWindow && NSApp.isActive) }
      for c in "docs week" { key(pop2, String(c)) }; wait(0.3); t("typing reaches the name", md.name == "docs week"); key(pop2, "\t"); wait(0.2); for c in "70" { key(pop2, String(c)) }; wait(0.3); print("amounts", md.amount, "first", String(describing: pop2.firstResponder)); t("Tab goes to the first percentage", md.amount["claude"] == "70")
      md.describing = true; md.about = "Everything under docs."; md.amount["codex"] = "65"; menuShot("menu-add"); t("the panel grows to fit and stays on the screen", pop.contentSize.height > small && pop2.frame.minY >= NSScreen.screens[0].visibleFrame.minY); md.save(m); wait(0.3); t("saved from the menu", md.open == nil && m.sprintList.contains { $0.name == "docs-week" && $0.limits == ["claude": 70, "codex": 65] && $0.about == "Everything under docs." })
      md.begin(m.sprintList.first { $0.name == "launch-sprint" }); menuShot("menu-edit"); md.close(); m.remove(m.sprintList.first { $0.name == "docs-week" }!); a.bar.click(); wait(1.5); t("a second click closes the menu", !pop.isShown)
      v.openCap(); s.name = "nightly review"; s.value["claude"] = 30; v.addCap(); t("a cap holds a task to less", m.capList.first?.1 == ["claude": 30] && (try? effective(file(), task: "nightly-review", resets: ["claude": m.claude!.week.resets!]))?.limits["claude"] == 30); v.openCap(); s.name = "launch-sprint"; t("a cap can't take a sprint's name", v.capProblem != nil); s.adding = false; snap("sprints")
      t("an unchecked sprint never looks connected", !m.checks.contains { $0.task == "launch-sprint" }); let told = m.answers("launch-sprint"); t("what an agent would be told now", told.count == 1 && told[0].0 == "claude" && told[0].1.ok && told[0].1.why.contains("stops at 73%"))
      let paste = sprintPrompt("launch-sprint", ["claude"], until: m.sprintList[0].end, about: "The launch app"); print(paste); t("the text to paste says it all", paste.contains("What it covers: The launch app") && paste.contains("--check claude --model FULL_MODEL_NAME --task launch-sprint") && paste.contains(folder.path) && !paste.contains("--check codex"))
      s.page = .agents; snap("agents-new"); t("no agent yet", !m.anyAgent); record(Check(at: Date().addingTimeInterval(-90000), agent: "Claude Code", provider: "claude", task: nil, ok: false, used: 28, limit: 30, why: "x")); record(Check(at: Date(), agent: "Claude Code", provider: "claude", task: "launch-sprint", ok: true, used: 29, limit: 75, why: "x")); m.tick(); t("a check is listed", m.anyAgent && m.checks.count == 2); snap("agents"); s.page = .sprints; snap("sprints-seen")
      s.page = .reminders; snap("reminders"); s.page = .settings; snap("settings")
      m.widgetOn = false; wait(0.2); t("the widget can be hidden", !a.panel.isVisible); m.widgetOn = true; wait(0.2); t("and shown again", a.panel.isVisible)
      m.setLogin(true); let plist = NSDictionary(contentsOf: Model.loginFile); t("start at login", m.atLogin && Model.loginFile.path.hasPrefix(folder.path) && (plist?["ProgramArguments"] as? [String])?.last == "--background"); m.setLogin(false); t("and off again", !m.atLogin && !FileManager.default.fileExists(atPath: Model.loginFile.path))
      try! "not json".write(to: policyFile, atomically: true, encoding: .utf8); m.tick(); s.page = .limits; t("unreadable limits are explained", m.policy == nil && !m.status.ok); snap("broken"); t("and never written over", !m.change { $0["claude"] = 5 } && (try? String(contentsOf: policyFile, encoding: .utf8)) == "not json")
      w.performClose(nil); wait(0.3); t("closing the window leaves the widget", !w.isVisible && a.panel.isVisible && NSApp.activationPolicy() == .accessory)
    } else if CommandLine.arguments.contains("reminders") {
      func remindKey(_ k: String) -> Item { m.allItems.first { $0.key == k }! }
      func file() -> String { (try? String(contentsOf: folder.appendingPathComponent("dates.json"), encoding: .utf8)) ?? "" }
      m.saved.expanded = true; wait(0.4); click(270, a.panel.frame.height - 24); wait(0.6)
      let w = a.main.window, draft = a.main.screen.reminders; t("Reminders button opens the page", w?.isVisible == true && a.main.screen.page == .reminders && m.saved.expanded); guard let w else { print("FAILED"); exit(1) }
      func snap(_ n: String) { wait(0.4); picture(w.contentView!.superview!, "\(out)/\(n).png") }
      snap("reminders")
      let c0 = remindKey("weekly-reset").remind, y = w.frame.height - 245   // the times in the second row, the Claude reset
      var hits: Set<String> = []; for x in stride(from: 235.0, to: 870.0, by: 24) { let b = Set(remindKey("weekly-reset").remind); let p = NSPoint(x: x, y: y)
        for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); wait(0.05) }
        hits.formUnion(b.symmetricDifference(Set(remindKey("weekly-reset").remind))) }
      print("clicked", hits.sorted()); t("clicking a time turns it on or off", hits.contains("6h") && hits.contains("12h")); t("times already gone cannot be clicked", !hits.contains("5d") && !hits.contains("7d"))
      m.saved.remind = nil; m.saved.shown = []; t("back to the usual times", remindKey("weekly-reset").remind == c0)
      let v = RemindersView(m: m, d: draft), it = remindKey("weekly-reset"); func enter(_ n: String, _ u: String = "h") -> Bool { v.d.otherFor = it.id; v.d.number = n; v.d.unit = u; v.addOther(remindKey("weekly-reset")); return v.d.otherFor == nil }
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
      draft.adding = true; snap("reminders-add")
      m.removeOwn(own); t("removing it", !m.items.contains { $0.own } && !file().contains("New bonus credit"))
      try! "not json".write(to: folder.appendingPathComponent("dates.json"), atomically: true, encoding: .utf8); m.addOwn("x", Date().addingTimeInterval(86400 * 3)); t("an unreadable dates file is never overwritten", file() == "not json")
    } else {
    m.claude = ClaudeReading(at: now, week: Meter(used: 84, resets: r), models: [ModelLimit(name: "Fable", meter: Meter(used: 100, resets: r))], session: nil, signInBy: nil, extra: false); m.saved.expanded = true; wait(0.4); shot("limit-open"); m.saved.expanded = false; wait(0.3); shot("limit-thin")
    m.claude!.at = now.addingTimeInterval(-1800); m.claudeFail = .signIn; wait(0.3); t("old reading is not shown as current", m.claudeNow == nil); shot("signin-thin"); m.saved.expanded = true; wait(0.3); shot("signin-open")
    m.claudeFail = nil; m.claude = ClaudeReading(at: now, week: Meter(used: 2, resets: r), session: nil, signInBy: nil, extra: false); m.hasCodex = false; m.codex = nil; wait(0.4); let one = a.panel.frame.height; shot("claude-only"); m.saved.expanded = false; wait(0.3); shot("claude-only-strip")
    m.hasCodex = true; m.saved.expanded = true; wait(0.4); t("only the installed programs take up room", one < a.panel.frame.height - 40)
    try! Data().write(to: stopFile); m.claudeFail = .spent; m.claude = nil; wait(0.3); t("stopped checks can be resumed from the menu", m.banner?.title == "Claude checks stopped" && a.menu().items.contains { $0.title == "Resume Claude Checks" }); shot("stopped")
    a.resume(); wait(0.2); t("resuming clears it", !m.claudeStopped && !a.menu().items.contains { $0.title == "Resume Claude Checks" } && m.claudeFail == nil)
    m.hasClaude = false; m.hasCodex = false; m.claude = nil; wait(0.3); t("nothing installed is explained", m.banner?.title == "Nothing to read yet"); shot("nothing") }
    print(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1) } }
#endif

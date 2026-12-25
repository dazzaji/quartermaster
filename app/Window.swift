import SwiftUI
import AppKit

enum Page: String, CaseIterable { case usage = "Usage", limits = "Limits", budget = "Budget", sprints = "Sprints", reminders = "Reminders", agents = "Agents", settings = "Settings"
  var icon: String { switch self { case .usage: "gauge.with.needle"; case .limits: "slider.horizontal.3"; case .budget: "calendar"; case .sprints: "flag"; case .reminders: "bell"; case .agents: "sparkles"; case .settings: "gearshape" } } }

/// What the window is showing. Limits themselves live in the policy file.
final class Screen: ObservableObject {
  @Published var page = Page.usage; @Published var provider = "claude"; @Published var dragging: [Double]?; @Published var giving: (day: Int, to: Double, top: Double)?; @Published var shownAgent = "claude-code"
  @Published var adding = false; @Published var name = ""; @Published var on: [String: Bool] = [:]; @Published var value: [String: Double] = [:]   // a cap being added
  let reminders = Draft(), sprint = SprintDraft() }

private let back = Color(white: 0.155), side = Color(white: 0.195), card = Color(white: 0.215), dim = Color(white: 0.7), good = Color(red: 0.42, green: 0.82, blue: 0.52)
private func label(_ s: String, _ size: CGFloat = 13, _ w: Font.Weight = .regular, _ c: Color = .white) -> Text { Text(s).font(.system(size: size, weight: w)).foregroundColor(c) }
private func title(_ p: String) -> String { p == "claude" ? "Claude" : "Codex" }

private struct Card<C: View>: View { @ViewBuilder let c: C
  var body: some View { VStack(alignment: .leading, spacing: 12) { c }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(card, in: RoundedRectangle(cornerRadius: 12)) } }
private struct Line: View { let t: String; let s: String; var body: some View { VStack(alignment: .leading, spacing: 2) { label(t, 14, .medium); label(s, 12, .regular, dim).fixedSize(horizontal: false, vertical: true) } } }
private struct Setting: View { let t: String; let s: String; let on: Bool; let set: (Bool) -> Void
  var body: some View { HStack(spacing: 14) { Line(t: t, s: s); Spacer(); Toggle(t, isOn: Binding(get: { on }, set: set)).toggleStyle(.switch).labelsHidden() } } }

/// Follows a press and drag, as a height from the top. A SwiftUI drag gesture is not dependable inside a scrolling page.
struct Grab: NSViewRepresentable { let move: (CGFloat) -> Void, end: (CGFloat) -> Void
  final class Pad: NSView { var move: (CGFloat) -> Void = { _ in }, end: (CGFloat) -> Void = { _ in }
    override var isFlipped: Bool { true }; override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    private func y(_ e: NSEvent) -> CGFloat { convert(e.locationInWindow, from: nil).y }
    override func mouseDown(with e: NSEvent) { move(y(e)) }; override func mouseDragged(with e: NSEvent) { move(y(e)) }; override func mouseUp(with e: NSEvent) { end(y(e)) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) } }
  func makeNSView(context: Context) -> Pad { Pad() }
  func updateNSView(_ v: Pad, context: Context) { v.move = move; v.end = end } }

let appIcon = Bundle.main.url(forResource: "icon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage!

struct MainView: View { @ObservedObject var m: Model; @ObservedObject var s: Screen
  var body: some View { HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 9) { Image(nsImage: appIcon).resizable().frame(width: 34, height: 34).accessibilityHidden(true); label("Quartermaster", 15, .bold).lineLimit(1).fixedSize() }.padding(.leading, 3).padding(.bottom, 12).accessibilityElement(children: .combine)
        ForEach(Page.allCases, id: \.self) { p in let on = p == s.page
          Button { s.page = p } label: { HStack(spacing: 9) { Image(systemName: p.icon).font(.system(size: 14)).frame(width: 20).foregroundStyle(on ? .white : Color.calm); label(p.rawValue, 14, on ? .semibold : .regular); Spacer()
              if p == .agents && !m.anyAgent { Circle().fill(Color.warn).frame(width: 7, height: 7).accessibilityLabel("Not set up yet") } }
            .padding(.horizontal, 9).frame(height: 32).background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []) }
        Spacer()
        HStack { label("Desktop widget").lineLimit(1).fixedSize(); Spacer(); Toggle("Desktop widget", isOn: Binding(get: { m.widgetOn }, set: { m.widgetOn = $0 })).toggleStyle(.switch).controlSize(.mini).labelsHidden() }.padding(.horizontal, 8)
      }.padding(14).padding(.top, 36).frame(width: 190).background(side)
      ScrollView { VStack(alignment: .leading, spacing: 14) { VStack(alignment: .leading, spacing: 3) { label(s.page.rawValue, 24, .bold).accessibilityAddTraits(.isHeader); label(subtitle, 13, .regular, dim) }
          if m.policy == nil && s.page != .reminders && s.page != .settings { broken }
          switch s.page { case .usage: usage; case .limits: limitsPage; case .budget: budgetPage; case .sprints: SprintsPage(m: m, s: s, d: s.sprint, page: self); case .reminders: RemindersView(m: m, d: s.reminders).background(card, in: RoundedRectangle(cornerRadius: 12)); case .agents: agentsPage; case .settings: settings }
        }.padding(22).padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading) }
    }.background(back).ignoresSafeArea().frame(minWidth: 860, minHeight: 560) }

  var subtitle: String { switch s.page {
    case .usage: return m.busy ? "Checking…" : [m.claudeNow?.at, m.codexNow?.at].compactMap { $0 }.min().map { "Updated \(stamp($0, "h:mm a"))" } ?? "Not updated"
    case .limits: return "How much of the week may be used by the end of each day"
    case .budget: return "Share what is left across the days until the reset"
    case .sprints: return "Give one piece of work its own limit"
    case .reminders: return "Be warned before something expires"
    case .agents: return "Have your agents check your limits before they start work"
    case .settings: return "Quartermaster \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")" } }
  var broken: some View { HStack(spacing: 12) { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warn).font(.system(size: 18)); Line(t: "Your limits can’t be read, so every check answers hold", s: (m.policyError ?? "").prefix(1).uppercased() + (m.policyError ?? "").dropFirst() + "."); Spacer(); Button("Show File") { NSWorkspace.shared.activateFileViewerSelecting([policyFile]) } }
    .padding(14).background(Color.warn.opacity(0.17), in: RoundedRectangle(cornerRadius: 12)) }

  // MARK: Usage
  /// The menu bar item exists but can't be seen.
  var hiddenItem: some View { HStack { Line(t: "The menu bar item is hidden", s: "Your menu bar is full, so macOS put it behind the camera notch. Showing it may hide another icon."); Spacer(); Button("Show It") { m.moveMenu?() } } }
  @ViewBuilder var usage: some View { if m.menuBarOn && m.menuHidden { Card { hiddenItem } }
    if m.hasClaude { let c = m.claudeNow
      Card { head("Claude", c?.week); if let x = c?.session { row("This session", x, nil) }; row("All models", c?.week, m.policy?.limits["claude"], m.claudeFail, "claude")
        ForEach(c?.models ?? [], id: \.name) { x in row(x.name, x.meter, m.policy.map { $0.models[x.key] ?? $0.whole["claude"]! }) }; about("claude") } }
    if m.hasCodex { let x = m.codexNow; Card { head("Codex", x?.week); if let w = x?.short { row("Short window", w, nil) }; row("Weekly", x?.week, m.policy?.limits["codex"], m.codexFail, "codex"); about("codex") } }
    if !m.hasClaude && !m.hasCodex { Card { Line(t: "Nothing to read yet", s: "Install Claude Code or Codex and sign in. Then choose Check Now.") } }
    let st = m.status
    HStack(spacing: 12) { Image(systemName: st.ok ? "checkmark.circle.fill" : "hand.raised.fill").foregroundStyle(st.ok ? good : Color.warn).font(.system(size: 18)).accessibilityHidden(true); Line(t: st.title, s: st.text); Spacer()
      if m.creditsWaiting { Button("Accept New Balance") { m.acceptBalance() } }
      if m.claudeStopped { Button("Resume Claude Checks") { m.resumeClaude(); m.refresh(fresh: true) } }
      if let p = m.policy { Button { m.change { $0["hold"] = !p.hold } } label: { Label(p.hold ? "Allow New Work" : "Hold New Work", systemImage: p.hold ? "play.fill" : "hand.raised.fill") } } }
      .controlSize(.large).padding(14).background(st.ok ? Color(red: 0.17, green: 0.27, blue: 0.2) : Color.warn.opacity(0.17), in: RoundedRectangle(cornerRadius: 12))
    HStack { Spacer(); Button("Check Now") { m.refresh(fresh: true) }.disabled(m.busy) } }
  func head(_ n: String, _ w: Meter?) -> some View { HStack(alignment: .firstTextBaseline) { label(n, 17, .bold); Spacer(); label(w?.resets.map { "Weekly reset \(stamp($0, "EEE h:mm a")) · \(countdown($0, m.now))" } ?? "", 13, .regular, dim) } }
  /// Where the reading came from, and any full reset the owner may choose to use.
  @ViewBuilder func about(_ p: String) -> some View { let app = p == "claude" ? "Claude Code" : "Codex"
    ForEach(m.items.filter { $0.resetFor == p }, id: \.id) { i in Divider(); HStack(spacing: 9) { Image(systemName: "arrow.counterclockwise.circle").foregroundStyle(Color.calm).font(.system(size: 15)).accessibilityHidden(true)
      Line(t: "\(i.remaining) full reset\(i.remaining == 1 ? "" : "s") you can choose to use", s: "Expires \(stamp(i.due, "EEE MMM d, h:mm a")). Nothing uses it for you. It is separate from the weekly reset, which happens by itself." + (i.live ? "" : " You entered this date.")) } }
    if let x = m.paidLine(p) { label(x.text, 12, x.warn ? .semibold : .regular, x.warn ? .warn : dim).fixedSize(horizontal: false, vertical: true) }
    if let at = m.readAt(p) { label("Reported by \(app) at \(stamp(at, "h:mm a")).", 12, .regular, dim) } }
  func row(_ n: String, _ x: Meter?, _ stop: Double?, _ fail: ReadError? = nil, _ p: String? = nil) -> some View { let on = m.policy?.enabled == true, x1 = p.flatMap { m.pace($0) }
    return VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 5) { label(n, 14, .medium); Spacer(); if let x { label("\(x.left)%", 22, .bold, x.left <= 20 ? tone(x.left) : .white).monospacedDigit(); label("left", 13, .regular, dim) } else { label(m.busy && fail == nil ? "checking…" : "can’t read", 14, .medium, .warn) } }
      GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color(white: 0.36)).frame(height: 10); if let l = x?.left, l > 0 { Capsule().fill(tone(l)).frame(width: max(10, g.size.width * CGFloat(l) / 100), height: 10) }
          if on, let stop, x != nil { RoundedRectangle(cornerRadius: 1.5).fill(Color.warn).frame(width: 3, height: 20).offset(x: g.size.width * (100 - stop) / 100 - 1.5) } }.frame(height: 20) }.frame(height: 20).accessibilityHidden(true)
      if let x, let stop { label((on ? "Agents stop at \(show(stop))% used. " : "Your limits are off. ") + "You are at \(show(x.used))%." + (p.map { m.policy?.byBudget.contains($0) == true ? " That is today’s budget." : "" } ?? ""), 12, .regular, dim) }
      if let x1, x1.used > 0 { label((x1.fast ? "Dropping fast. " : "") + x1.text + ".", 12, x1.fast ? .semibold : .regular, x1.fast ? .warn : dim) }
      else if x == nil, let fail { label(explain(fail, n).prefix(1).uppercased() + explain(fail, n).dropFirst() + ".", 12, .regular, dim) } }.accessibilityElement(children: .combine) }

  // MARK: Limits
  @ViewBuilder var limitsPage: some View { if let p = m.basePolicy { let who = s.provider, plan = s.dragging ?? p.week(who), flat = p.daily[who] == nil, today = dayIndex(m.reset(who), now: m.now)
    HStack(spacing: 8) { Picker("Provider", selection: Binding(get: { who }, set: { s.dragging = nil; s.provider = $0 })) { ForEach(providers, id: \.self) { Text(title($0)).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize(); Spacer()
      Button("Even Pace") { m.setPlan(who, evenPace) }
      Menu("Big Day") { ForEach(0..<6, id: \.self) { d in Button(dayName(who, d, full: true)) { m.setPlan(who, bigDay(d)) } } }.fixedSize()
      Button("One Weekly Ceiling") { m.setFlat(who, p.limits[who]!) }.disabled(flat) }.controlSize(.large)
    Card { HStack(alignment: .bottom, spacing: 14) { ForEach(0..<7, id: \.self) { d in bar(d, plan, d == today, flat, who, p.reserve) } }
      label((flat ? "One ceiling for the whole week: agents stop once \(show(plan[0]))% of the week is used, whatever the day. It isn’t a fresh \(show(plan[0]))% each day, so every bar moves together." : "Each bar is the most that may be used by the end of that day, counted from the start of the week. Drag one to change it. These never fall during the week, so a change can carry other days along.") + startsAt(who), 12, .regular, dim).fixedSize(horizontal: false, vertical: true) }
    HStack(spacing: 10) { Line(t: "Want to see how much each day gets?", s: "Budget divides what is left across the days until the reset."); Spacer(); Button("Open Budget") { s.page = .budget } }.padding(.horizontal, 16)
    Card { Setting(t: "Use my limits", s: p.enabled ? "Agents that check are held to the limits above." : "Off. Only the provider’s own limits apply.", on: p.enabled) { v in m.change { $0["enabled"] = v } }
      Divider(); Setting(t: "Keep \(show(p.reserve > 0 ? p.reserve : 2))% back to finish work", s: "New work stops a little early, so agents can wrap up.", on: p.reserve > 0) { v in m.change { $0["reserve"] = v ? 2 : 0 } }
      Divider(); Setting(t: "Block paid usage", s: p.paidUntil.map { "Allowed until \(stamp($0, "EEE h:mm a")). Agents could spend real money." } ?? "Agents are told to stop if Claude’s extra usage is on, an API key is in use or Codex credits are being spent.", on: !p.paid) { v in if v { m.allowPaid(false) } else { m.askPaid() } }
      if who == "claude" { ForEach(m.modelNames, id: \.self) { n in Divider(); let k = n.lowercased(), v = p.models[k]
        HStack(spacing: 14) { Setting(t: "Separate limit for \(n)", s: v.map { "Stop \(n) at \(show($0))% used." } ?? "\(n) follows the plan above.", on: v != nil) { on in m.setModel(k, on ? p.limits["claude"]! : nil) }
          if let v { Stepper("\(n) limit", value: Binding(get: { v }, set: { m.setModel(k, $0) }), in: lowest(p.reserve)...100, step: 5).labelsHidden() } } } } } } }
  func lowest(_ reserve: Double) -> Double { max(5, ((reserve + 1) / 5).rounded(.up) * 5) }
  func dayName(_ who: String, _ d: Int, full: Bool = false) -> String { m.reset(who).map { stamp(dayStarts($0)[d], full ? "EEEE" : "EEE") } ?? "Day \(d + 1)" }
  func startsAt(_ who: String) -> String { guard let r = m.reset(who), Calendar.current.component(.hour, from: r) + Calendar.current.component(.minute, from: r) > 0 else { return "" }; return " Each day starts at \(stamp(r, "h:mm a")), the time your week resets." }
  func bar(_ d: Int, _ plan: [Double], _ today: Bool, _ flat: Bool, _ who: String, _ reserve: Double) -> some View { let v = plan[d], h: CGFloat = 200
    func at(_ y: CGFloat) -> [Double] { let x = min(100, max(lowest(reserve), ((h - y) / h * 20).rounded() * 5)); return flat ? Array(repeating: x, count: 7) : moved(plan, day: d, to: x) }
    func save(_ l: [Double]) { if flat { m.setFlat(who, l[d]) } else { m.setPlan(who, l) } }
    return VStack(spacing: 7) { label("\(show(v))%", 14, today ? .bold : .medium).monospacedDigit()
      ZStack(alignment: .bottom) { RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.29)); RoundedRectangle(cornerRadius: 7).fill(today ? Color.calm : Color.calm.opacity(0.42)).frame(height: h * v / 100).overlay(alignment: .top) { Capsule().fill(.white.opacity(0.85)).frame(width: 24, height: 4).padding(.top, 5) } }
        .frame(height: h).overlay(Grab(move: { s.dragging = at($0) }, end: { save(at($0)); s.dragging = nil }))
      label(today ? "Today" : dayName(who, d), 13, today ? .bold : .regular, today ? .white : dim) }
      .accessibilityElement(children: .ignore).accessibilityLabel("\(today ? "Today" : dayName(who, d, full: true)) limit").accessibilityValue("\(show(v)) percent used")
      .accessibilityAdjustableAction { save(at(h - h * (v + ($0 == .increment ? 5 : -5)) / 100)) } }

  // MARK: Budget
  @ViewBuilder var budgetPage: some View { let who = s.provider, w = m.weekNow(who)
    HStack(spacing: 8) { Picker("Provider", selection: Binding(get: { who }, set: { s.giving = nil; s.provider = $0 })) { ForEach(providers, id: \.self) { Text(title($0)).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize(); Spacer()
      Button("Split Evenly") { m.clearShares(who) }.disabled(m.policy?.chosen(who, w?.resets).isEmpty != false).controlSize(.large) }
    if let p = m.policy, let w, let r = w.resets { let was = m.budget(who)!, now = s.giving.map { m.budget(who, day: $0.day, to: $0.to)! } ?? was, n = 7 - now.day
      Card { HStack(alignment: .firstTextBaseline, spacing: 6) { label("\(pct(now.left))%", 26, .bold).monospacedDigit(); label("left for \(n == 1 ? "today" : "\(n) days, counting today")", 14, .medium); Spacer(); label("until the weekly reset, \(stamp(r, "EEE h:mm a"))", 13, .regular, dim) }
        HStack(alignment: .bottom, spacing: 14) { ForEach(0..<7, id: \.self) { d in dayBar(d, now, was, who) } }
        label(s.giving.map { tradeOff(was, now, day: $0.day, name: $0.day == now.day ? "Today" : dayName(who, $0.day, full: true)) } ?? shared(now, who), 13, .medium).fixedSize(horizontal: false, vertical: true)
        label("Drag today or a later day to give it more or less. The other days share the rest evenly, except days you set." + startsAt(who), 12, .regular, dim).fixedSize(horizontal: false, vertical: true) }
      Card { Line(t: "Today: \(pct(now.today))% used of \(pct(now.days[now.day]))%", s: (now.today > now.days[now.day] + 0.05 ? "Today is over its budget, so the days after it get less." : "What you don’t use today goes to the days after it. If you go over, they get less.") + (now.since.map { " Today is counted from \(stamp($0, "h:mm a")), when readings began." } ?? ""))
        Divider(); Setting(t: "Hold agents to today’s budget", s: !p.enabled ? "Your limits are off, so this does nothing now." : p.budgetOn ? "Agents that check stop at \(show(p.limits[who]!))% used today. A sprint keeps its own limit." : "Off. The budget is a guide, and only your usual limits stop agents.", on: p.budgetOn) { v in m.change { r in var b = r["budget"] as? [String: Any] ?? [:]; b["enforce"] = v; r["budget"] = b } } } }
    else if m.policy != nil { Card { Line(t: m.busy && w == nil ? "Checking…" : "Nothing to share out yet", s: w == nil ? "\(title(who)) can’t be read right now. Choose Check Now on the Usage page." : "\(title(who)) hasn’t said when its week resets.") } } }
  func shared(_ b: Budget, _ who: String) -> String { let over = b.today > b.days[b.day] + 0.05, free = ((over ? b.day + 1 : b.day)..<7).filter { b.set[$0] == nil }, own = b.set.keys.sorted()
    if own.isEmpty { return b.day == 6 ? "All of it is for today." : over ? "Each day after today gets \(pct(b.days[6]))%." : "An even share is \(pct(b.days[b.day]))% a day, today included." }
    let names = own.map { $0 == b.day ? "today" : dayName(who, $0, full: true) }.joined(separator: ", "); return "You set \(names). " + (free.isEmpty ? b.spare >= 0.05 ? "\(pct(b.spare))% isn’t given to any day." : "" : "The other \(free.count == 1 ? "day gets" : "\(free.count) days get") \(pct(b.days[free.last!]))%\(free.count == 1 ? "" : " each").") }
  func dayBar(_ d: Int, _ b: Budget, _ was: Budget, _ who: String) -> some View { let h: CGFloat = 170, gone = d < b.day, v = gone ? b.past[d] : b.days[d]
    let top = s.giving?.top ?? max(20, ((was.past.compactMap { $0 } + was.days + [was.today]).max()! * 1.35 / 10).rounded(.up) * 10)
    func at(_ y: CGFloat) -> Double { min(was.highest(d), max(was.lowest(d), ((h - y) / h * top).rounded())) }
    func high(_ x: Double) -> CGFloat { h * min(1, x / top) }
    return VStack(spacing: 7) { HStack(spacing: 3) { if b.set[d] != nil { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Color.calm) }; label(v.map { pct($0) + "%" } ?? "–", 14, d == b.day ? .bold : .medium, gone ? dim : .white).monospacedDigit() }
      ZStack(alignment: .bottom) { RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.29))
        if gone { RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.45)).frame(height: high(v ?? 0)) }
        else { RoundedRectangle(cornerRadius: 7).fill(d == b.day ? Color.calm : Color.calm.opacity(0.42)).frame(height: high(v ?? 0)).overlay(alignment: .top) { if high(v ?? 0) > 14 { Capsule().fill(.white.opacity(0.85)).frame(width: 24, height: 4).padding(.top, 5) } }
          if d == b.day { RoundedRectangle(cornerRadius: 7).fill(b.today > b.days[d] + 0.05 ? Color.warn : Color(red: 0.16, green: 0.4, blue: 0.72)).frame(height: high(b.today)) } } }.clipShape(RoundedRectangle(cornerRadius: 7))
        .frame(height: h).overlay { if !gone { Grab(move: { s.giving = (d, at($0), top) }, end: { m.setShare(who, d, at($0)); s.giving = nil }) } }
      label(d == b.day ? "Today" : dayName(who, d), 13, d == b.day ? .bold : .regular, d == b.day ? .white : dim); label(gone ? "used" : d == b.day ? "\(pct(b.today))% used" : " ", 11, .regular, dim) }
      .accessibilityElement(children: .ignore).accessibilityLabel("\(d == b.day ? "Today" : dayName(who, d, full: true)) \(gone ? "used" : "budget")").accessibilityValue(v.map { "\(pct($0)) percent" } ?? "not known")
      .accessibilityAdjustableAction { k in if !gone { m.setShare(who, d, min(was.highest(d), max(was.lowest(d), b.days[d].rounded() + (k == .increment ? 1 : -1)))) } } }

  // MARK: Sprints
  @ViewBuilder func sprints(_ d: SprintDraft) -> some View { if m.policy != nil { let l = m.sprintList, caps = m.capList
    reach
    if l.isEmpty && caps.isEmpty && !s.adding && d.open == nil { Card { Line(t: "Nothing here yet", s: "A sprint can go past your usual limit until a time you choose, while all other work keeps the usual one. A cap holds one task to less.") } }
    if !l.isEmpty { Card { ForEach(Array(l.enumerated()), id: \.element.name) { i, x in if i > 0 { Divider() }
      let on = x.state(m.now) == "active"
      HStack(alignment: .top, spacing: 12) { Image(systemName: on ? "flag.fill" : "flag").foregroundStyle(on ? good : dim).font(.system(size: 17)).accessibilityHidden(true)
        Line(t: x.name, s: "\(amountText(x)) · \(whenText(x, m.now))" + (x.by.map { " · set by \($0)" } ?? "") + (x.was.isEmpty ? "" : "\nEarlier name: \(x.was.joined(separator: ", "))") + (x.about.isEmpty ? "" : "\n\(x.about)")); Spacer()
        if d.open != x.name { Button("Edit") { d.begin(x) }; CopyButton("Copy for Agent", sprintPrompt(x.name, x.covers, until: x.end, about: x.about)); Button("Remove") { m.remove(x) } } }
      if d.open == x.name { SprintForm(m: m, d: d, wide: true).padding(.leading, 29) } else if m.now < x.end { handoff(x.name, x.start, on) { x.called($0) } } } } }
    if !caps.isEmpty { Card { ForEach(Array(caps.enumerated()), id: \.element.0) { i, x in if i > 0 { Divider() }
      HStack(spacing: 12) { Image(systemName: "arrow.down.to.line").foregroundStyle(dim).font(.system(size: 16)).accessibilityHidden(true); Line(t: x.0, s: "\(amounts(x.1)) at most, always"); Spacer()
        CopyButton("Copy for Agent", sprintPrompt(x.0, Array(x.1.keys), until: nil)); Button("Remove") { m.change { r in var c = r["task_caps"] as? [String: Any] ?? [:]; c[x.0] = nil; r["task_caps"] = c } } }; handoff(x.0, .distantPast, true) { $0 == x.0 } } } }
    if d.open == "" { Card { label("New sprint", 15, .semibold); SprintForm(m: m, d: d, wide: true) } }
    if s.adding { form }
    if d.open != "" && !s.adding { HStack { Button("Add a Sprint…") { d.begin(nil) }; Button("Add a Cap…") { openCap() } }.controlSize(.large)
      Card { Line(t: "Or just ask your agent", s: "For example: “Set a sprint budget for the launch sprint. Claude 75%, Fable 90%, until Friday at 5 PM.” An agent you’ve set up knows how. You get an alert when it is done.") } } } }
  func amounts(_ l: [String: Double]) -> String { providers.compactMap { p in l[p].map { "\(title(p)) \(show($0))%" } }.joined(separator: ", ") }
  /// Whether an agent has really checked under this name, and what one would be told now.
  func handoff(_ n: String, _ from: Date, _ on: Bool, _ fits: (String?) -> Bool) -> some View { let seen = m.checks.last { fits($0.task) && $0.at >= from }, now = on ? m.answers(n) : []
    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 7) { Image(systemName: seen != nil ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(seen != nil ? good : Color.warn).font(.system(size: 12)).accessibilityHidden(true)
        label(seen.map { "Last checked \(day($0.at)) by \($0.agent ?? "an agent"), which was told \($0.ok ? "OK" : "to hold")." } ?? "No agent has checked for this yet. Choose Copy for Agent, then paste it into the agent’s chat. Nothing is sent by itself.", 12, .regular, seen != nil ? dim : .warn).fixedSize(horizontal: false, vertical: true) }
      ForEach(now, id: \.0) { p, v in HStack(alignment: .firstTextBaseline, spacing: 7) { Image(systemName: "text.bubble").foregroundStyle(dim).font(.system(size: 11)).frame(width: 12).accessibilityHidden(true); label("An agent using \(title(p)) would be told now: \(v.ok ? "OK" : "hold"). \(v.why).", 12, .regular, dim).fixedSize(horizontal: false, vertical: true) } } }.padding(.leading, 29) }
  /// Whether agents can reach these limits at all.
  @ViewBuilder var reach: some View { if separate { note("info.circle.fill", .calm, "This is a separate copy", "Its limits are its own. Only an agent you give this copy’s text to will follow them. Your other agents won’t see them.") }
    else if !commandReaches { note("exclamationmark.triangle.fill", .warn, "Agents can’t check yet", "The usage-check command doesn’t lead to this app. Run ./install.sh in the project folder again.") } }
  func note(_ i: String, _ c: Color, _ t: String, _ x: String) -> some View { HStack(spacing: 12) { Image(systemName: i).foregroundStyle(c).font(.system(size: 18)).accessibilityHidden(true); Line(t: t, s: x); Spacer(minLength: 0) }.padding(14).background(c.opacity(0.17), in: RoundedRectangle(cornerRadius: 12)) }
  func openCap() { s.name = ""; s.on = ["claude": m.hasClaude, "codex": m.hasCodex && !m.hasClaude]; s.value = Dictionary(uniqueKeysWithValues: providers.map { ($0, max(10, ((m.policy?.limits[$0] ?? 80) / 10).rounded() * 5)) }); s.adding = true }
  var capProblem: String? { let n = simpleName(s.name); if n.isEmpty { return "" }; if taskKey(m.rawPolicy ?? [:], n) != nil { return "That name is already used." }; return providers.contains { s.on[$0] == true } ? nil : "Choose Claude, Codex or both." }
  var form: some View { Card { label("New cap", 15, .semibold); TextField("Name, for example nightly review", text: $s.name).textFieldStyle(.roundedBorder).onSubmit(addCap)
    ForEach(providers, id: \.self) { p in HStack { Toggle(title(p), isOn: Binding(get: { s.on[p] == true }, set: { s.on[p] = $0 })).frame(width: 90, alignment: .leading)
      if s.on[p] == true { Stepper(value: Binding(get: { s.value[p] ?? 80 }, set: { s.value[p] = $0 }), in: lowest(m.policy?.reserve ?? 2)...100, step: 5) { Text("stop at \(show(s.value[p] ?? 80))% of the whole week").monospacedDigit() } } else { Text("keeps the usual limit").foregroundStyle(.secondary) } } }
    HStack { label(capProblem ?? "A cap can only lower the usual limit.", 12, .regular, dim); Spacer(); Button("Cancel") { s.adding = false }; Button("Add", action: addCap).keyboardShortcut(.defaultAction).disabled(capProblem != nil) } } }
  func addCap() { guard capProblem == nil else { return }; let n = simpleName(s.name), l = s.value.filter { s.on[$0.key] == true }.mapValues(tidy)
    if m.change({ r in var c = r["task_caps"] as? [String: Any] ?? [:]; c[n] = l; r["task_caps"] = c }) { s.adding = false } }

  // MARK: Agents
  @ViewBuilder var agentsPage: some View { let l = m.checks
    reach
    Card { ForEach(agents, id: \.id) { a in let last = l.last { $0.agent == a.name }; if a.id != agents[0].id { Divider() }
      HStack(spacing: 12) { Image(systemName: last != nil ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(last != nil ? good : Color.warn).font(.system(size: 20)).accessibilityHidden(true)
        Line(t: a.name, s: last.map { "Last checked \(day($0.at))." } ?? "Hasn’t checked yet. Copy the setup prompt and paste it into \(a.name)."); Spacer(); CopyButton(last == nil ? "Copy Setup Prompt" : "Copy Again", setupPrompt(a), main: last == nil) }.controlSize(.large) } }
    if let a = agents.first(where: { $0.id == s.shownAgent }) { Card { HStack { label("What gets copied", 14, .semibold); Spacer(); Picker("Agent", selection: $s.shownAgent) { ForEach(agents, id: \.id) { Text($0.name).tag($0.id) } }.pickerStyle(.segmented).labelsHidden().fixedSize() }
      ScrollView { label(setupPrompt(a), 12).lineSpacing(3).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 150).background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 8))
      label("You approve the change your agent makes. This relies on the agent following the rule. It can’t stop one that never checks.", 12, .regular, dim).fixedSize(horizontal: false, vertical: true)
      label("Limits are read from \(policyFile.path.replacingOccurrences(of: home, with: "~"))", 12, .regular, dim).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } }
    Card { label("Recent checks", 14, .semibold); if l.isEmpty { label("None yet.", 13, .regular, dim) }
      ForEach(Array(l.suffix(8).reversed().enumerated()), id: \.offset) { _, c in HStack { label(day(c.at), 13, .regular, dim).frame(width: 112, alignment: .leading); label([c.agent ?? "Someone", c.task].compactMap { $0 }.joined(separator: " · ")).lineLimit(1); Spacer()
        label(c.used.map { "\(title(c.provider)) \(show($0))% used" + (c.limit.map { ", limit \(show($0))%" } ?? "") } ?? "couldn’t read \(title(c.provider))", 13, .regular, dim).lineLimit(1); label(c.ok ? "OK" : "Hold", 13, .bold, c.ok ? good : .warn).frame(width: 44, alignment: .trailing) }.help(c.why) } } }
  func day(_ d: Date) -> String { Calendar.current.isDate(d, inSameDayAs: m.now) ? stamp(d, "h:mm a") : stamp(d, "MMM d, h:mm a") }

  // MARK: Settings
  @ViewBuilder var settings: some View {
    Card { Setting(t: "Start at login", s: separate ? "Not available in a separate copy." : "Opens quietly, with only the widget and menu bar showing.", on: m.atLogin) { m.setLogin($0) }.disabled(separate)
      Divider(); Setting(t: "Menu bar", s: "Shows what is left at the top of the screen. Orange means it is dropping fast or nearly gone." + (m.saved.menuNarrow == true ? " It is short of space there, so Cl is Claude and Cx is Codex." : ""), on: m.menuBarOn) { m.menuBarOn = $0 }
      if m.menuBarOn && m.menuHidden { hiddenItem }
      Divider(); Setting(t: "Desktop widget", s: "Alerts keep working while it is hidden.", on: m.widgetOn) { m.widgetOn = $0 } }
    Card { HStack { Line(t: "Alerts", s: separate ? "Not available in a separate copy." : m.alertsOff ? "Off. Allow them in System Settings > Notifications > Quartermaster." : "On. If they never appear, a Focus mode may be hiding them."); Spacer(); Button("Send a Test Alert") { m.post("Quartermaster test alert", "Alerts are working.") }.disabled(m.alertsOff || center == nil) } }
    Card { ForEach(agents, id: \.id) { a in HStack { label(a.name, 14, .medium); Spacer(); label(tool(a.provider) ?? "Not found on this Mac", 12, .regular, dim).textSelection(.enabled) } } }
    Card { HStack { Line(t: "Your files", s: "Limits, dates and readings stay in one folder on this Mac."); Spacer(); Button("Show in Finder") { NSWorkspace.shared.open(folder) } } } }
}

/// Redraws while a sprint is typed.
private struct SprintsPage: View { @ObservedObject var m: Model; @ObservedObject var s: Screen; @ObservedObject var d: SprintDraft; let page: MainView; var body: some View { page.sprints(d) } }

// MARK: What the window reads and changes

extension Model {
  /// The limits an agent would be held to now, with today's budget if that is turned on.
  var policy: Policy? { guard var p = basePolicy else { return nil }; for x in providers { if let w = weekNow(x) { p.keepToBudget(x, w, history[x] ?? [], now: now) } }; return p }
  /// What an agent would be told now for one sprint or cap.
  func answers(_ task: String) -> [(String, Verdict)] { guard let raw = rawPolicy, var p = try? effective(raw, task: task, resets: Dictionary(uniqueKeysWithValues: providers.compactMap { x in reset(x).map { (x, $0) } }), now: now) else { return [] }
    let x = sprints(raw).first { $0.name == task }, named = Set(x?.covers ?? Array(((raw["task_caps"] as? [String: Any])?[task] as? [String: Any] ?? [:]).keys)), models = Dictionary((claudeNow?.models ?? []).map { ($0.key, $0.meter.used) }) { max($0, $1) }
    return installed.filter(named.contains).compactMap { x in let g = guess(x, x == "claude" ? p.freedModels : [], task: task), now_ = weekNow(x); guard let w = now_ ?? g.map({ Meter(used: $0.week) }) else { return nil }; if now_ != nil { p.keepToBudget(x, w, history[x] ?? [], now: now) }
      var v = g?.v ?? verdict(title(x), week: w.used, session: x == "claude" ? claudeNow?.session?.used : codexNow?.short?.used, models: x == "claude" ? models : [:], words: x == "claude" ? p.freedModels : [], own: p.limits[x]!, whole: p.whole[x], payable: payable(x), p); if let r = paidRisk(x, extra: claude?.extra(now), p), v.ok || r.sure { v.ok = false; v.why = r.why }; if x == "claude", claudeStopped { v.ok = false; v.why = "Claude checks are stopped, because one used some of your allowance" }; if x == "codex", v.ok, creditsWaiting { v.ok = false; v.why = "the Codex credit balance changed" }
      if v.ok, g == nil { v.why += ", and new work stops at \(show(p.limits[x]! - p.reserve))%" }; return (x, v) } }
  /// The week shared out by day. `day` and `to` try a change without saving it.
  func budget(_ p: String, day: Int? = nil, to: Double? = nil) -> Budget? { guard let w = weekNow(p), let x = policy else { return nil }; var set = x.chosen(p, w.resets); if let day, let to { set[day] = to }; return makeBudget(history[p] ?? [], used: w.used, reset: w.resets, set: set, now: now) }
  func setShare(_ p: String, _ d: Int, _ v: Double) { guard let r = weekNow(p)?.resets, let was = policy?.chosen(p, r) else { return }; var l = was; l[d] = v
    change { raw in var b = raw["budget"] as? [String: Any] ?? [:]; b[p] = ["week_ends_utc": ISO8601DateFormatter().string(from: r), "days": Dictionary(uniqueKeysWithValues: l.map { ("\($0.key + 1)", tidy($0.value)) })] as [String: Any]; raw["budget"] = b } }
  func clearShares(_ p: String) { change { r in var b = r["budget"] as? [String: Any] ?? [:]; b[p] = nil; r["budget"] = b } }
  var basePolicy: Policy? { guard let raw = rawPolicy else { return nil }; return try? effective(raw, resets: Dictionary(uniqueKeysWithValues: providers.compactMap { p in reset(p).map { (p, $0) } }), now: now) }
  func reset(_ p: String) -> Date? { let r = p == "claude" ? claude?.week.resets : codex?.week.resets; return r.flatMap { $0 > now ? $0 : nil } }
  func reloadPolicy() { do { let r = try readPolicy(); _ = try effective(r); rawPolicy = r; policyError = nil } catch { rawPolicy = nil; policyError = explain(error, "") }; let c = readChecks(); if c.last?.at != checks.last?.at { checks = c }; history = Dictionary(uniqueKeysWithValues: providers.map { ($0, points($0)) }) }
  @discardableResult func change(_ f: (inout [String: Any]) throws -> Void) -> Bool { var ok = true; do { try changePolicy(f) } catch { ok = false; NSSound.beep() }; now = Date(); reloadPolicy(); return ok }
  func setPlan(_ p: String, _ l: [Double]) { change { r in var d = r["daily"] as? [String: Any] ?? [:]; d[p] = l.map(tidy); r["daily"] = d } }
  func setFlat(_ p: String, _ v: Double) { change { r in r[p] = tidy(v); if var d = r["daily"] as? [String: Any] { d[p] = nil; r["daily"] = d.isEmpty ? nil : d } } }
  func setModel(_ k: String, _ v: Double?) { change { r in var d = (r["model_limits"] as? [String: Any] ?? [:]).filter { $0.key.lowercased() != k }; if let v { d[k] = tidy(v) }; r["model_limits"] = d } }
  /// Models Claude measures separately, and any you already limit.
  var modelNames: [String] { let l = claude?.models.map(\.name) ?? []; return l + (policy?.models.keys.filter { k in !l.contains { $0.lowercased() == k } }.map(\.capitalized).sorted() ?? []) }
  var sprintList: [Sprint] { sprints(rawPolicy ?? [:]) }
  var capList: [(String, [String: Double])] { ((rawPolicy?["task_caps"] as? [String: Any]) ?? [:]).map { ($0.key, (($0.value as? [String: Any]) ?? [:]).compactMapValues(num)) }.sorted { $0.0 < $1.0 } }
  var anyAgent: Bool { checks.contains { c in agents.contains { $0.name == c.agent } } }
  func payable(_ p: String) -> Bool { p == "claude" ? claudeNow?.extra == true : codexNow?.hasCredits == true }
  var creditsWaiting: Bool { guard basePolicy?.paid != true, codex != nil else { return false }; do { return try creditsChanged() ?? false } catch { return true } }
  /// Paid usage goes back to blocked by itself, so it can't be left on by mistake.
  func allowPaid(_ on: Bool) { change { $0["paid_usage_until_utc"] = on ? ISO8601DateFormatter().string(from: Date().addingTimeInterval(86400)) : nil } }
  func askPaid() { let a = NSAlert(); a.alertStyle = .warning; a.messageText = "Allow paid usage for 24 hours?"
    a.informativeText = "Agents could spend real money on extra usage, Codex credits or an API key. Your usual limits still apply. After 24 hours it is blocked again."
    a.addButton(withTitle: "Keep Blocked"); a.addButton(withTitle: "Allow for 24 Hours"); if a.runModal() == .alertSecondButtonReturn { allowPaid(true) } else { objectWillChange.send() } }
  /// What Claude and Codex say about paying beyond the subscription.
  func paidLine(_ p: String) -> (text: String, warn: Bool)? { let allowed = basePolicy?.paid == true
    if p == "claude" { guard let c = claudeNow else { return nil }
      switch c.extra { case false?: return ("Paid extra usage is off.", false); case true?: return ("Paid extra usage is on. " + (allowed ? "You allowed it." : "Turn it off in Claude’s settings, under Usage."), !allowed); case nil: return ("Can’t tell whether paid extra usage is on.", !allowed) } }
    guard let x = codexNow, x.hasCredits, let n = x.credits.flatMap(Double.init) else { return nil }
    return ("You have \(Int(n).formatted()) credits. Codex spends them once your week is used up.", false) }
  /// Accepts only the balance the window knows. If Codex has told another since, it reads that first.
  func acceptBalance() { if let x = codexNow?.credits, x == creditsNow() { try? acceptCredits() } else { refresh(fresh: true) }; objectWillChange.send() }

  /// What agents go by while a provider gives no new reading. Nil when it does.
  func guess(_ p: String, _ words: Set<String> = [], task: String? = nil) -> Answer? { guard !busy, let raw = rawPolicy, let at = p == "claude" ? claude?.at : codex?.at, weekNow(p) == nil || (tried.map { $0.timeIntervalSince(at) > freshAge } ?? false) else { return nil }; let a: Answer?
    if p == "claude" { a = claude.flatMap { c in try? judge(p, c.week, at: c.at, session: c.session, models: Dictionary(c.models.map { ($0.key, $0.meter) }) { x, _ in x }, words: words, payable: c.extra == true, known: c.extraAt, raw, task: task, now: now) } } else { a = codex.flatMap { try? judge(p, $0.week, at: $0.at, session: $0.short, payable: $0.hasCredits, known: creditsConfirmed(), raw, task: task, now: now) } }
    return a?.estimated == true ? a : nil }

  /// The same answer an agent would get, in fewer words.
  var status: (ok: Bool, title: String, text: String) {
    guard let p = policy else { return (false, "New work is on hold", "Your limits can’t be read.") }
    if p.hold { return (false, "New work is on hold", "You turned this on. Agents that check are told to wait.") }
    var held: [String] = [], why: [String] = [], but: [String] = [], open: [String] = [], old: [String] = []
    func look(_ n: String, _ at: Verdict?) { let k = n.lowercased(), g = guess(k)
      if let g, g.v.ok, k == "codex" || claude?.extra(now) == false, let read = k == "claude" ? claude?.at : codex?.at { open.append(n); old.append("There is no new \(n) reading since \(stamp(read, Calendar.current.isDate(read, inSameDayAs: now) ? "h:mm a" : "EEE h:mm a")), so agents go by an estimate: about \(show(g.week))% used.")
        if k == "claude" { for x in claude?.models ?? [] { if let m = guess(k, [x.key]), !m.v.ok { but.append("\(x.name) is at about \(show(m.models[x.key] ?? 0))%, too close to its limit to go on.") } } }; return }
      if let g, !g.v.ok { held.append(n); let age = now.timeIntervalSince((k == "claude" ? claude?.at : codex?.at) ?? now)
        why.append(!g.v.finish ? "\(n) is at \(show(g.v.used ?? 0))% used. Its limit is \(show(g.v.limit ?? 100))%." : age > graceAge ? "There has been no new \(n) reading for \(ago(age))." : "There is no new \(n) reading, and by an estimate it is too close to its limit."); return }
      if let v = at { if v.ok { open.append(n) } else { held.append(n); why.append("\(n) is at \(show(v.used ?? 0))% used. Its limit is \(show(v.limit ?? 100))%.") } } else { held.append(n); why.append("\(n) can’t be read right now.") } }
    if hasClaude { let c = claudeNow; look("Claude", c.map { verdict("Claude", week: $0.week.used, session: $0.session?.used, own: p.limits["claude"]!, whole: p.whole["claude"], payable: payable("claude"), p) })
      if let c, let x = paidRisk("claude", extra: c.extra(now), p), x.sure || open.contains("Claude") { open.removeAll { $0 == "Claude" }; if !held.contains("Claude") { held.append("Claude") }; why.append(x.sure ? "Claude’s paid extra usage is on, and you haven’t allowed it." : "Can’t confirm that Claude’s paid extra usage is off.") }
      if claudeStopped { open.removeAll { $0 == "Claude" }; old = []; but = []; if !held.contains("Claude") { held.append("Claude") }; why.append("A Claude check used some of your allowance, so Claude checks are stopped.") }
      if open.contains("Claude"), old.isEmpty, let c { for x in c.models { let v = verdict("Claude", week: c.week.used, session: nil, models: [x.key: x.meter.used], words: [x.key], own: p.limits["claude"]!, whole: p.whole["claude"], p); if !v.ok { but.append("\(x.name) is at \(show(x.meter.used))%, and its limit is \(show(v.limit ?? 100))%.") } } } }
    if hasCodex { look("Codex", codexNow.map { verdict("Codex", week: $0.week.used, session: $0.short?.used, own: p.limits["codex"]!, payable: payable("codex"), p) })
      if creditsWaiting, let i = open.firstIndex(of: "Codex") { open.remove(at: i); old.removeAll { $0.contains("Codex") }; held.append("Codex"); why.append("The Codex credit balance changed.") } }
    if held.isEmpty && open.isEmpty { return (false, "Nothing to check yet", "Install Claude Code or Codex and sign in.") }
    if busy && claude == nil && codex == nil { return (false, "Checking…", "Reading your usage.") }
    if !held.isEmpty { return (false, open.isEmpty ? "New work is on hold" : "\(held[0]) work is on hold", (why + open.map { "\($0) can start new work." } + old).joined(separator: " ")) }
    if !but.isEmpty { return (true, "Agents can start new work, except with one model", (but + old).joined(separator: " ")) }
    if !old.isEmpty { return (true, "Agents can start new work", old.joined(separator: " ")) }
    return (true, "Agents can start new work", p.enabled ? "\(open.joined(separator: " and ")) \(open.count == 1 ? "is" : "are") under today’s limit." : "Your own limits are off.") }

  // MARK: Settings
  var widgetOn: Bool { get { saved.widgetHidden != true } set { saved.widgetHidden = !newValue; save(); showWidget?(newValue) } }
  static let loginFile = URL(fileURLWithPath: home + "/Library/LaunchAgents/local.quartermaster.plist")
  func setLogin(_ on: Bool) { if on {
      let p: [String: Any] = ["Label": "local.quartermaster", "ProgramArguments": ["/usr/bin/open", "-g", Bundle.main.bundlePath, "--args", "--background"], "RunAtLoad": true, "LimitLoadToSessionType": "Aqua", "AssociatedBundleIdentifiers": ["local.quartermaster.Quartermaster"]]
      try? FileManager.default.createDirectory(at: Self.loginFile.deletingLastPathComponent(), withIntermediateDirectories: true)
      if let d = try? PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0) { try? d.write(to: Self.loginFile, options: .atomic) }
    } else { try? FileManager.default.removeItem(at: Self.loginFile) }; atLogin = FileManager.default.fileExists(atPath: Self.loginFile.path) }
}

/// The app's window. While it is open the app has a Dock icon and a menu bar; otherwise only the desktop widget shows.
final class MainWindow: NSObject, NSWindowDelegate { private(set) var window: NSWindow?; let screen = Screen()
  func show(_ m: Model, _ page: Page?) { if let page { screen.page = page }
    if window == nil { let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 660), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
      w.title = "Quartermaster"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .darkAqua); w.delegate = self
      w.contentView = NSHostingView(rootView: MainView(m: m, s: screen)); w.setContentSize(NSSize(width: 900, height: 660)); w.center(); window = w }
    m.now = Date(); m.reloadPolicy(); NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true); window!.makeKeyAndOrderFront(nil) }
  func windowWillClose(_ n: Notification) { NSApp.setActivationPolicy(.accessory) } }

func mainMenu() -> NSMenu { let bar = NSMenu()
  func add(_ t: String, _ l: [(String, Selector, String)]) { let i = NSMenuItem(), n = NSMenu(title: t); for (x, s, k) in l { if x == "-" { n.addItem(.separator()) } else { n.addItem(NSMenuItem(title: x, action: s, keyEquivalent: k)) } }; i.submenu = n; bar.addItem(i) }
  let none = #selector(NSApplication.hide(_:))
  add("Quartermaster", [("About Quartermaster", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), ("-", none, ""), ("Hide Quartermaster", none, "h"), ("Quit Quartermaster", #selector(NSApplication.terminate(_:)), "q")])
  add("Edit", [("Undo", Selector(("undo:")), "z"), ("-", none, ""), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
  add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"), ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")]); return bar }

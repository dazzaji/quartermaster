import SwiftUI
import AppKit

// Sprint budgets: a limit of its own for one named piece of work. The menu bar and the window show the same form.

/// What is being typed. The menu and the window each have their own, so closing one loses nothing.
final class SprintDraft: ObservableObject {
  @Published var listed = false; @Published var open: String?   // the sprint being changed, or "" for a new one
  @Published var name = ""; @Published var about = ""; @Published var describing = false; @Published var start = Date(); @Published var end = Date(); @Published var amount: [String: String] = [:]; @Published var failed: String?
  private(set) var old: Sprint?
  func begin(_ s: Sprint?) { let now = Date(); old = s; name = s?.name ?? ""; about = s?.about ?? ""; describing = !about.isEmpty; amount = s?.all.mapValues(show) ?? [:]; failed = nil
    start = s.map { $0.end > now ? $0.start : now } ?? now; end = s.map { $0.end > now ? $0.end : now.addingTimeInterval(2 * 86400) } ?? now.addingTimeInterval(2 * 86400); open = s?.name ?? "" }
  func close() { open = nil; old = nil; failed = nil }

  func typed(_ k: String) -> String { (amount[k] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " %")) }
  /// A sprint being extended counts its seven days from now.
  private var from: Date { let now = Date(); return start <= now && (old == nil || end.timeIntervalSince(start) > 7 * 86400) ? now : start }
  /// Why it can't be saved yet. Empty while there is no name.
  func problem(_ m: Model) -> String? { let n = simpleName(name), low = m.policy?.reserve ?? 2; if n.isEmpty { return "" }
    if let k = taskKey(m.rawWithout(old?.name), n) { return k == n ? "That name is already used." : "That is an earlier name of \(k)." }
    let set = m.budgetRows(old).filter { !typed($0.key).isEmpty }; if set.isEmpty { return "Enter at least one percentage." }
    for r in set { guard let v = Double(typed(r.key)), v > low, v <= 100 else { return "\(r.title) needs a number above \(show(low)) and up to 100." } }
    if end <= max(from, Date()) { return "The end must be later than the start." }; if end.timeIntervalSince(from) > 7 * 86400 { return "A sprint can last seven days at most." }; return nil }
  func save(_ m: Model) { guard problem(m) == nil else { return }
    var s = old ?? Sprint(name: "", start: from, end: end); s.name = simpleName(name); s.start = from; s.end = end; s.about = about.trimmingCharacters(in: .whitespacesAndNewlines); s.limits = [:]; s.models = [:]; s.by = nil
    for r in m.budgetRows(old) { if let v = Double(typed(r.key)) { if providers.contains(r.key) { s.limits[r.key] = v } else { s.models[r.key] = v } } }
    s.approval = "Approved in the app on \(stamp(Date(), "MMM d, yyyy 'at' h:mm a"))"
    do { try saveSprint(s, old: old?.name); close() } catch { failed = explain(error, "") }; m.now = Date(); m.reloadPolicy() } }

struct BudgetRow { var key, title: String; var used, usual: Double? }
extension Model {
  func rawWithout(_ n: String?) -> [String: Any] { var r = rawPolicy ?? [:], l = r["exceptions"] as? [String: Any] ?? [:]; if let n { l[n] = nil }; r["exceptions"] = l; return r }
  /// Claude, each Claude model that is measured separately, then Codex.
  func budgetRows(_ s: Sprint? = nil) -> [BudgetRow] { var l: [BudgetRow] = [], extra = s?.models.keys.sorted() ?? []; let p = policy
    if hasClaude || s?.covers.contains("claude") == true { l.append(BudgetRow(key: "claude", title: "Claude", used: claudeNow?.week.used, usual: p?.limits["claude"]))
      for n in modelNames { let k = n.lowercased(); extra.removeAll { $0 == k }; l.append(BudgetRow(key: k, title: n, used: claudeNow?.models.first { $0.key == k }?.meter.used, usual: p?.models[k] ?? p?.whole["claude"])) }
      for k in extra { l.append(BudgetRow(key: k, title: k.capitalized, used: nil, usual: p?.whole["claude"])) } }
    if hasCodex || s?.limits["codex"] != nil { l.append(BudgetRow(key: "codex", title: "Codex", used: codexNow?.week.used, usual: p?.limits["codex"])) }; return l }
  func remove(_ s: Sprint) { do { try removeSprint(s.name) } catch { NSSound.beep() }; now = Date(); reloadPolicy() }
}
/// "Claude 75%, Fable 90%, Codex 60%"
func amountText(_ s: Sprint) -> String { (["claude"] + s.models.keys.sorted() + ["codex"]).compactMap { k in s.all[k].map { "\(k.capitalized) \(show($0))%" } }.joined(separator: ", ") }
func whenText(_ s: Sprint, _ now: Date) -> String { switch s.state(now) { case "active": "ends \(stamp(s.end, "EEE MMM d, h:mm a"))"; case "ended": "ended \(stamp(s.end, "EEE MMM d"))"; default: "starts \(stamp(s.start, "EEE MMM d, h:mm a"))" } }

/// An alert for each sprint an agent added or changed, so one never appears without the owner hearing of it.
func sprintNews(_ l: [Sprint], told: [String]) -> [Alert] { l.compactMap { s in guard let b = s.by, !told.contains(s.mark) else { return nil }
  return Alert(ids: [s.mark], title: "Sprint budget set: \(s.name)", body: "\(amountText(s)), \(whenText(s, Date())). Set by \(b). If you didn’t ask for this, remove it in Quartermaster.") } }
extension Sprint { var mark: String { "\(name) \(amountText(self)) \(Int(start.timeIntervalSince1970)) \(Int(end.timeIntervalSince1970))" } }

private final class Copied: ObservableObject { @Published var done = false }
struct CopyButton: View { let title: String; let text: String; var main = false; @StateObject private var c = Copied()
  init(_ t: String, _ x: String, main: Bool = false) { title = t; text = x; self.main = main }
  var body: some View { let b = Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); c.done = true; DispatchQueue.main.asyncAfter(deadline: .now() + 3) { c.done = false } } label: { Label(c.done ? "Copied" : title, systemImage: c.done ? "checkmark" : "doc.on.doc") }
    if main { b.buttonStyle(.borderedProminent) } else { b } } }

private let dim = Color(white: 0.72)
private func t(_ s: String, _ z: CGFloat = 12, _ w: Font.Weight = .regular, _ c: Color = .white) -> Text { Text(s).font(.system(size: z, weight: w)).foregroundColor(c) }

/// Name, description, percentages and end. A percentage left blank keeps the usual limit.
struct SprintForm: View { @ObservedObject var m: Model; @ObservedObject var d: SprintDraft; var wide = false; @FocusState private var naming: Bool
  var body: some View { let bad = d.problem(m), key = simpleName(d.name)
    VStack(alignment: .leading, spacing: 9) {
      TextField("Name, for example launch sprint", text: $d.name).textFieldStyle(.roundedBorder).focused($naming).onSubmit { d.save(m) }.accessibilityLabel("Sprint name")
      Button { d.describing.toggle() } label: { HStack(spacing: 5) { Image(systemName: d.describing ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold)).frame(width: 10); t("Describe it, so agents know which one it is", 12, .medium); Spacer() }.contentShape(Rectangle()) }.buttonStyle(.plain)
      if d.describing { ZStack(alignment: .topLeading) { TextEditor(text: $d.about).font(.system(size: 12)).scrollContentBackground(.hidden).padding(.horizontal, 2).padding(.vertical, 5).accessibilityLabel("Description")
          if d.about.isEmpty { t("What it covers, what it doesn’t, and any other names for it", 12, .regular, dim).padding(.leading, 7).padding(.top, 5).allowsHitTesting(false) } }
        .frame(height: 64).background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 6)) }
      t("Stop at this much of the week used", 12, .semibold).padding(.top, 2)
      ForEach(m.budgetRows(d.old), id: \.key) { r in let v = Double(d.typed(r.key))
        HStack(spacing: 5) { t(r.title, 13).frame(width: 62, alignment: .leading); TextField("", text: Binding(get: { d.amount[r.key] ?? "" }, set: { d.amount[r.key] = $0 })).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 52).onSubmit { d.save(m) }.accessibilityLabel("\(r.title) percent"); t("%", 13)
          Spacer(minLength: 4); let past = v.map { x in r.used.map { $0 >= x - (m.policy?.reserve ?? 2) } ?? false } ?? false
          t([d.typed(r.key).isEmpty ? r.usual.map { "usual \(show($0))%" } : nil, r.used.map { "\(show($0))% used" }].compactMap { $0 }.joined(separator: " · "), 11.5, .regular, past ? .warn : dim).monospacedDigit().lineLimit(1) } }
      if d.typed("claude").isEmpty, m.budgetRows(d.old).contains(where: { !providers.contains($0.key) && !d.typed($0.key).isEmpty }) { t("That model also counts toward Claude, so Claude’s usual limit still applies.", 11.5, .regular, dim).fixedSize(horizontal: false, vertical: true) }
      if wide { HStack { Text("From"); DatePicker("From", selection: $d.start, displayedComponents: [.date, .hourAndMinute]).labelsHidden().fixedSize(); Text("until"); DatePicker("Until", selection: $d.end, displayedComponents: [.date, .hourAndMinute]).labelsHidden().fixedSize() } }
      else { HStack { t("Ends", 13); Spacer(); Menu(stamp(d.end, "EEE MMM d, h:mm a")) { ForEach(1...7, id: \.self) { n in let e = m.now.addingTimeInterval(Double(n) * 86400); Button("In \(n) day\(n == 1 ? "" : "s"), \(stamp(e, "EEE h:mm a"))") { d.end = Date().addingTimeInterval(Double(n) * 86400) } } }.fixedSize() } }
      if let x = d.failed ?? bad, !x.isEmpty { t(x.prefix(1).uppercased() + x.dropFirst(), 11.5, .medium, .warn).fixedSize(horizontal: false, vertical: true) }
      else if !key.isEmpty, key != d.name { t("Agents use the name \(key).", 11.5, .regular, dim) }
      HStack { if let o = d.old, !wide { Button("Remove") { d.close(); m.remove(o) } }; Spacer(); Button("Cancel") { d.close() }; Button(d.old == nil ? "Add" : "Save") { d.save(m) }.buttonStyle(.borderedProminent).disabled(bad != nil) }
    }.onAppear { naming = d.old == nil } } }

/// The part of the menu bar panel that opens to show sprint budgets.
struct SprintMenu: View { @ObservedObject var m: Model; @ObservedObject var d: SprintDraft; let all: () -> Void
  var body: some View { let l = m.sprintList.filter { m.now < $0.end }.reversed() as [Sprint], on = l.filter { $0.state(m.now) == "active" }.count
    VStack(alignment: .leading, spacing: 10) {
      Button { d.listed.toggle(); if d.listed { m.typing?() } } label: { HStack(spacing: 6) { Image(systemName: d.listed ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .bold)).frame(width: 11); t("Sprint budgets", 13, .semibold); Spacer(); t(on > 0 ? "\(on) active" : l.isEmpty ? "none" : "\(l.count) coming up", 12, .regular, on > 0 ? Color(red: 0.42, green: 0.82, blue: 0.52) : dim) }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityValue(d.listed ? "open" : "closed")
      if d.listed { let shown = l.filter { d.open == nil || d.open == $0.name }.prefix(4)
        ForEach(shown, id: \.name) { s in let open = d.open == s.name
          VStack(alignment: .leading, spacing: 8) {
            Button { if open { d.close() } else { d.begin(s); m.typing?() } } label: { HStack(alignment: .firstTextBaseline, spacing: 6) { Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold)).frame(width: 11)
              VStack(alignment: .leading, spacing: 2) { t(s.name, 13, .medium); if !open { t(amountText(s), 12); t(whenText(s, m.now) + (s.by.map { " · set by \($0)" } ?? ""), 11.5, .regular, dim); if !s.about.isEmpty { t(s.about, 11.5, .regular, dim).lineLimit(1) } } }; Spacer(minLength: 0) }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityHint("Shows its description and percentages")
            if open { SprintForm(m: m, d: d); CopyButton("Copy for Agent", sprintPrompt(s.name, s.covers, until: s.end, about: s.about)) } } }
        if d.open == "" { SprintForm(m: m, d: d) } else if d.open == nil { if l.isEmpty { t("Give one named piece of work its own limit. All other work keeps the usual one.", 12, .regular, dim).fixedSize(horizontal: false, vertical: true) }
          HStack { Button("Add a Sprint") { d.begin(nil); m.typing?() }; Spacer(); Button(l.count > 4 ? "All \(l.count) Sprints" : "Open Sprints", action: all) } } } } } }

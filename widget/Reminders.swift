import SwiftUI
import AppKit

final class Draft: ObservableObject { @Published var adding = false; @Published var name = ""; @Published var due = Date()
  @Published var otherFor: String?; @Published var number = ""; @Published var unit = "h" }

/// An ordinary window for choosing when to be reminded, correcting dates and adding your own. Every change is saved at once.
struct RemindersView: View { @ObservedObject var m: Model; @ObservedObject var d: Draft
  static func newDue() -> Date { Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date().addingTimeInterval(7 * 86400))! }
  var body: some View { VStack(spacing: 0) {
      ScrollView { VStack(alignment: .leading, spacing: 0) {
        if m.items.isEmpty { Text("Nothing is due.").foregroundStyle(.secondary).padding(20) }
        ForEach(m.items, id: \.id) { i in row(i).padding(.horizontal, 20).padding(.vertical, 13); Divider().padding(.leading, 20) } } }
      Divider()
      VStack(alignment: .leading, spacing: 12) {
        if d.adding { HStack(spacing: 10) { TextField("What is it? For example, free Codex reset", text: $d.name).textFieldStyle(.roundedBorder).onSubmit(add)
            Text("Expires"); DatePicker("Expires", selection: $d.due, in: Date()..., displayedComponents: [.date, .hourAndMinute]).labelsHidden().fixedSize()
            Button("Cancel") { d.adding = false }; Button("Add", action: add).keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty) } }
        HStack { Text("Send day reminders at"); Picker("Send day reminders at", selection: Binding(get: { m.hour }, set: { m.setHour($0) })) { ForEach(6..<23) { h in Text(clock(h)).tag(h) } }.labelsHidden().fixedSize()
          Spacer(); if !d.adding { Button("Add an Item…") { d.name = ""; d.due = Self.newDue(); d.adding = true }.disabled(m.datesBroken) } }
      }.padding(.horizontal, 20).padding(.vertical, 14)
    }.font(.system(size: 13)).frame(minWidth: 680, minHeight: 420) }
  var trimmed: String { d.name.trimmingCharacters(in: .whitespacesAndNewlines) }
  func add() { guard !trimmed.isEmpty else { return }; m.addOwn(trimmed, d.due); d.adding = false }
  func clock(_ h: Int) -> String { h == 12 ? "noon" : h < 12 ? "\(h) AM" : "\(h - 12) PM" }

  func row(_ i: Item) -> some View { VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) { Text(i.name).font(.system(size: 13, weight: .semibold)); if i.own { Button("Remove") { m.removeOwn(i) }.controlSize(.small) }; Spacer()
        Text(i.note == nil ? i.verb : "May end").foregroundStyle(.secondary)
        if i.live { Text(stamp(i.due, i.note == nil ? "EEE MMM d, h:mm a" : "EEE MMM d")) }
        else { DatePicker("Date", selection: Binding(get: { i.due }, set: { m.setDue(i, $0) }), in: Date()..., displayedComponents: [.date, .hourAndMinute]).labelsHidden().fixedSize().disabled(m.datesBroken) } }
      HStack(spacing: 5) { ForEach(remindCodes, id: \.self) { c in chip(i, c); if c == "0d" { Spacer().frame(width: 8) } } }
      let mine = i.remind.filter { !remindCodes.contains($0) }
      if !mine.isEmpty { HStack(spacing: 5) { ForEach(mine, id: \.self) { chip(i, $0) } } }
      if d.otherFor == i.id { other(i) }
      HStack { Text(next(i)).font(.system(size: 11.5)).foregroundStyle(.secondary); Spacer()
        if d.otherFor != i.id { Button("Other Time…") { d.number = ""; d.unit = "h"; d.otherFor = i.id }.controlSize(.small) } } } }
  /// Any whole number of hours or days, with the resulting moment shown before it is added.
  var code: String? { Int(d.number.trimmingCharacters(in: .whitespaces)).flatMap { (1...999).contains($0) ? "\($0)\(d.unit)" : nil } }
  func other(_ i: Item) -> some View { let at = code.flatMap { remindAt($0, due: i.due, hour: m.hour) }, ok = at.map { $0 > m.now } ?? false
    return HStack(spacing: 8) { TextField("33", text: $d.number).textFieldStyle(.roundedBorder).frame(width: 52).onSubmit { addOther(i) }
      Picker("Unit", selection: $d.unit) { Text("hours").tag("h"); Text("days").tag("d") }.labelsHidden().fixedSize(); Text("before")
      Text(d.number.isEmpty ? "" : at == nil ? "Enter a whole number from 1 to 999." : ok ? "= \(stamp(at!, "EEE MMM d, h:mm a"))" : "That time has passed.").foregroundStyle(.secondary)
      Spacer(); Button("Cancel") { d.otherFor = nil }; Button("Add") { addOther(i) }.disabled(!ok) } }
  func addOther(_ i: Item) { m.now = Date(); guard let c = code, let at = remindAt(c, due: i.due, hour: m.hour), at > m.now else { return }
    if !i.remind.contains(c) { m.toggleReminder(i, c) }; d.otherFor = nil }
  func chip(_ i: Item, _ c: String) -> some View { let on = i.remind.contains(c), at = remindAt(c, due: i.due, hour: m.hour), past = at.map { $0 <= m.now } ?? true
    return Button { m.toggleReminder(i, c) } label: { Text(remindLabel(c)).font(.system(size: 11.5, weight: on ? .semibold : .regular)).padding(.horizontal, 9).padding(.vertical, 4)
        .foregroundStyle(on && !past ? Color.white : Color.primary).background(on && !past ? Color.accentColor : Color.primary.opacity(0.09), in: Capsule()).contentShape(Capsule()) }
      .buttonStyle(.plain).disabled(past).opacity(past ? 0.35 : 1).help(past ? "This time has passed" : stamp(at!, "EEE MMM d, h:mm a")).accessibilityAddTraits(on ? .isSelected : []) }
  func next(_ i: Item) -> String { let l = i.alerts.filter { $0.at > m.now }; guard let f = l.first else { return "No reminders left" }
    return "Next reminder: \(stamp(f.at, "EEE MMM d, h:mm a"))" + (l.count > 1 ? ", then \(l.count - 1) more" : "") }
}

extension Model {
  var hour: Int { saved.remindHour ?? 10 }
  func toggleReminder(_ i: Item, _ c: String) { var s = i.remind; if let k = s.firstIndex(of: c) { s.remove(at: k) } else { s.append(c) }
    var r = saved.remind ?? [:]; r[i.key] = s; saved.remind = r; settle(i.key) }
  func setHour(_ h: Int) { saved.remindHour = h; settle(nil) }
  func setDue(_ i: Item, _ d: Date) { edit { l in if let k = l.firstIndex(where: { $0.id == i.id }) { l[k].due = d } }; settle(i.key) }
  func addOwn(_ n: String, _ d: Date) { let id = "own-" + UUID().uuidString.prefix(8).lowercased()
    edit { $0.append(DateFile(id: id, name: n, canMark: true, due: d, action: n + ".", remind: earlyReminders)) }; settle(id) }
  func removeOwn(_ i: Item) { guard i.own else { return }; edit { $0.removeAll { $0.id == i.id } }; saved.remind?[i.key] = nil; save() }
  /// Reads the file again first, and never writes over one it could not read.
  private func edit(_ f: (inout [DateFile]) -> Void) { reloadDates(); guard !datesBroken else { return }; var l = dates; f(&l)
    do { try saveDates(l, folder.appendingPathComponent("dates.json")); dates = l; objectWillChange.send() } catch { NSSound.beep() } }
  /// After a change, times already gone by must not arrive as late alerts.
  private func settle(_ key: String?) { now = Date(); let gone = allItems.filter { key == nil || $0.key == key }.flatMap { i in i.alerts.filter { $0.at <= now }.map(\.id) }
    saved.shown += gone.filter { !saved.shown.contains($0) }; save() }
}

final class RemindersWindow { private var w: NSWindow?; let draft = Draft()
  func show(_ m: Model) {
    if w == nil { let n = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
      n.title = "Reminders"; n.isReleasedWhenClosed = false; n.contentView = NSHostingView(rootView: RemindersView(m: m, d: draft)); n.center(); w = n }
    m.now = Date(); NSApp.activate(ignoringOtherApps: true); w!.makeKeyAndOrderFront(nil) }
  var window: NSWindow? { w }
}

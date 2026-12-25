import Foundation

// What has been used over time, and what is left divided across the days until the reset.

// MARK: Readings over time

struct Point: Codable { var at: Date; var used: Double }
private func pointsFile(_ p: String) -> URL { dataDir.appendingPathComponent("history-\(p).json") }
func points(_ p: String) -> [Point] { (try? Data(contentsOf: pointsFile(p))).flatMap { try? JSONDecoder().decode([Point].self, from: $0) } ?? [] }
/// Keeps eight days. While nothing changes, only the first and last reading are kept. Call it while holding the provider's reading lock.
func remember(_ p: String, _ at: Date, _ used: Double) {
  if let last = points(p).last?.at, last > at, last < Date() { return }   // old figures again
  var l = points(p).filter { at.timeIntervalSince($0.at) < 8 * 86400 && $0.at < at }
  if l.count > 1, l[l.count - 1].used == used, l[l.count - 2].used == used { l.removeLast() }
  try? JSONEncoder().encode(l + [Point(at: at, used: used)]).write(to: pointsFile(p), options: .atomic) }

/// Another account's history says nothing about this one's pace.
func forget(_ p: String) { for f in (try? FileManager.default.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("history-\(p)") { try? FileManager.default.removeItem(at: f) } }

struct Pace { var used: Double; var minutes: Int
  /// An even week uses about 0.6% an hour. This is at least five times that.
  var fast: Bool { used >= 2 && used * 60 / Double(minutes) >= 3 }
  var text: String { let span = minutes >= 60 ? "hour" : "\(minutes) min"; return used < 0.05 ? "Nothing used in the last \(span)" : "\(pct(used))% used in the last \(span)" } }
/// Use over the last hour, or since readings began if that is at least ten minutes. Nil when it can't be told.
func pace(_ l: [Point], used: Double, now: Date) -> Pace? {
  let start = now.addingTimeInterval(-3600), l = l.filter { $0.at < now } + [Point(at: now, used: used)]
  func since(_ v: Double, _ m: Int) -> Pace { Pace(used: used >= v - 0.5 ? max(0, used - v) : used, minutes: m) }   // lower than before means a reset
  if let i = l.lastIndex(where: { $0.at <= start }), i + 1 < l.count, l[i + 1].used == l[i].used || l[i + 1].at.timeIntervalSince(l[i].at) <= 3600 { return since(l[i].used, 60) }
  guard let f = l.first(where: { $0.at > start }), now.timeIntervalSince(f.at) >= 600 else { return nil }
  return since(f.used, Int(now.timeIntervalSince(f.at) / 60)) }

// MARK: Going on without a new reading

/// The longest agents go by an estimate.
let graceAge = 12 * 3600.0
/// How much of the week to expect each hour: half as much again as in the three hours before the last reading, and 2% at least.
func climb(_ l: [Point], at: Date, used: Double, resets: Date? = nil) -> Double {
  var l = l.filter { $0.at < at } + [Point(at: at, used: used)]; if let s = resets?.addingTimeInterval(-7 * 86400), let i = l.firstIndex(where: { $0.at > s }), i > 0 { l.insert(Point(at: s, used: 0), at: i) }   // the week began at zero
  let from = l.lastIndex { $0.at <= at.addingTimeInterval(-3 * 3600) } ?? 0
  let rise = zip(l[from...], l[from...].dropFirst()).reduce(0.0) { $0 + ($1.1.used < $1.0.used - 0.5 ? $1.1.used : max(0, $1.1.used - $1.0.used)) }   // lower means a reset, so count from zero
  return max(2, 1.5 * rise / min(3, max(1, at.timeIntervalSince(l[from].at) / 3600))) }
extension ClaudeReading {
  /// Whether extra usage is on, as far as that still counts. "Off" stands for `graceAge`, "on" until it is seen off.
  func extra(_ now: Date) -> Bool? { extra == false && now.timeIntervalSince(extraAt ?? at) > graceAge ? nil : extra } }
/// Where a meter read at `at` probably is by `now`. After its reset it counts again from zero.
func later(_ m: Meter, at: Date, now: Date, hourly: Double) -> Meter {
  var m = m, from = at; if let r = m.resets, r <= now { m.used = 0; from = max(r, at); m.resets = r.addingTimeInterval(7 * 86400) }
  m.used = min(100, ((m.used + hourly * max(0, now.timeIntervalSince(from)) / 3600) * 10).rounded() / 10); return m }

// MARK: Sharing out what is left

func pct(_ d: Double) -> String { show((d * 10).rounded() / 10) }

struct Budget {
  var used: Double              // of the week, now
  var base: Double              // of the week, when today began
  var day: Int                  // 0 to 6
  var past: [Double?]           // what each earlier day used, where that is known
  var days: [Double]            // what today and each later day may use
  var set: [Int: Double]        // days the owner chose
  var spare: Double             // left over when every day is chosen
  var since: Date?              // when today's count began, if that was after the day did
  var today: Double { used - base }
  var left: Double { max(0, 100 - used) }
  /// The share of the week at which today's budget is spent.
  var stop: Double { min(100, base + days[day]) }
  func lowest(_ d: Int) -> Double { d == day ? today.rounded(.up) : 0 }
  /// The most this day can have without taking from days the owner chose.
  func highest(_ d: Int) -> Double { let others = set.filter { $0.key != d && $0.key >= day }
    let held = others.reduce(0) { $0 + ($1.key == day ? max(days[day], today) : $1.value) } + (d != day && set[day] == nil ? today : 0)
    return max(lowest(d), days[d].rounded(.down), (100 - base - held).rounded(.down)) } }

/// Divides `pool` over today and the days after it. Chosen days keep their number while there is enough, and the rest share evenly.
func share(_ pool: Double, spent: Double, day: Int, set: [Int: Double]) -> (days: [Double], spare: Double) {
  var out = [Double](repeating: 0, count: 7)
  func spread(_ total: Double, _ days: [Int]) -> Double {
    let chosen = days.reduce(0) { $0 + (set[$1] ?? 0) }, k = chosen > total ? total / chosen : 1, free = days.filter { set[$0] == nil }, rest = max(0, total - chosen * k)
    for d in days { out[d] = set[d].map { $0 * k } ?? rest / Double(free.count) }
    return free.isEmpty ? rest : 0 }
  var spare = spread(max(0, pool), Array(day..<7))
  if spent > out[day] + 0.0001 { let t = out[day]; spare = day < 6 ? spread(max(0, pool - spent), Array((day + 1)..<7)) : max(0, pool - spent); out[day] = t }   // going over comes out of the days after
  return (out, spare) }

func makeBudget(_ l: [Point], used: Double, reset: Date?, set: [Int: Double], now: Date) -> Budget {
  let starts = dayStarts(reset ?? now.addingTimeInterval(7 * 86400)), day = dayIndex(reset, now: now) ?? 0   // with no reset time, this could be the first day
  func dayOf(_ d: Date) -> Int { starts.lastIndex { $0 <= d } ?? 0 }
  var spent = [Double](repeating: 0, count: 7), known = [Bool](repeating: true, count: 7), last = Point(at: starts[0], used: 0), since: Date?
  for p in l.filter({ $0.at > starts[0] && $0.at < now }) + [Point(at: now, used: used)] { let a = dayOf(last.at), b = dayOf(p.at), more = p.used - last.used
    if more < -0.5 { spent[b] = p.used; since = b == day && p.at < now ? p.at : since }   // a full reset: count again from zero
    else if a == b || p.at.timeIntervalSince(last.at) <= 12 * 3600 { spent[b] += max(0, more) }
    else if more > 0 { for d in a..<b { known[d] = false }; if b == day { since = p.at } }   // used while nothing was reading, so on an unknown day
    last = p }
  let base = max(0, used - spent[day]), s = share(100 - base, spent: used - base, day: day, set: set.filter { $0.key >= day })
  return Budget(used: used, base: base, day: day, past: (0..<day).map { known[$0] ? spent[$0] : nil }, days: s.days, set: set.filter { $0.key >= day }, spare: s.spare, since: since) }

/// What changing one day does to the others, in a sentence.
func tradeOff(_ was: Budget, _ now: Budget, day d: Int, name: String) -> String {
  let more = now.days[d] - was.days[d], other = (now.day..<7).filter { $0 != d && now.set[$0] == nil && ($0 != now.day || now.today <= now.days[now.day]) }
  let first = "\(name) gets \(pct(now.days[d]))%, " + (abs(more) < 0.05 ? "as before." : "\(pct(abs(more)))% \(more > 0 ? "more" : "less").")
  guard let o = other.last else { return first + (now.spare >= 0.05 ? " \(pct(now.spare))% isn’t given to any day." : "") }
  return first + (other.count == 1 ? " The other day goes" : " The other \(other.count) days go") + " from \(pct(was.days[o]))% to \(pct(now.days[o]))%\(other.count == 1 ? "" : " each")." }

// MARK: As a limit, when the owner turns that on

extension Policy {
  /// Days chosen for the week that ends at `reset`. Choices for another week are ignored.
  func chosen(_ p: String, _ reset: Date?) -> [Int: Double] { guard let reset, let s = shares[p], abs(s.ends.timeIntervalSince(reset)) < 3600 else { return [:] }; return s.days }
  func budget(_ p: String, _ week: Meter, _ l: [Point], now: Date) -> Budget { makeBudget(l, used: week.used, reset: week.resets, set: chosen(p, week.resets), now: now) }
  /// Lowers a provider's limit to today's budget. A sprint's own limit is left alone.
  mutating func keepToBudget(_ p: String, _ week: Meter, _ l: [Point], now: Date) { guard enabled, budgetOn, !freed.contains(p) else { return }
    let stop = (budget(p, week, l, now: now).stop * 10).rounded(.down) / 10; if stop < limits[p]! { limits[p] = stop; byBudget.insert(p) } } }

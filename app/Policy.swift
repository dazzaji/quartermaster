import Foundation

// Your limits, and the answer an agent gets when it asks to start work. The app and the usage-check command share this code.

/// Something that must stop new work and be told to the owner.
struct Problem: Error { var text: String; init(_ t: String) { text = t } }

let providers = ["claude", "codex"]
let policyFile = folder.appendingPathComponent("usage-policy.json")

// MARK: The policy

// JSON's true and false must not pass for 1 and 0.
func num(_ v: Any?) -> Double? { guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }; return n.doubleValue }
func flag(_ v: Any?) -> Bool? { guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }; return n.boolValue }
func show(_ d: Double) -> String { d == d.rounded() ? "\(Int(d))" : "\(d)" }
func tidy(_ d: Double) -> Any { d == d.rounded() ? Int(d) as Any : d as Any }

func limit(_ v: Any?, _ name: String, over low: Double = 0) throws -> Double {
  guard let n = num(v), n > low, n <= 100 else { throw Problem("\(name) must be a number above \(show(low)) and up to 100") }; return n }

private func set(_ v: Any?, _ name: String) throws -> [String: Any] {
  guard let v else { return [:] }; guard let d = v as? [String: Any] else { throw Problem("\(name) must be a set of names") }; return d }

private func limits(_ v: Any?, _ name: String, _ reserve: Double) throws -> [String: Double] {
  guard let d = v as? [String: Any], !d.isEmpty, d.keys.allSatisfy(providers.contains) else { throw Problem("\(name) may only name claude and codex") }
  return try Dictionary(uniqueKeysWithValues: d.map { ($0.key, try limit($0.value, "\(name): \($0.key)", over: reserve)) }) }

func moment(_ v: Any?, _ name: String) throws -> Date {
  let a = ISO8601DateFormatter(), b = ISO8601DateFormatter(); b.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  guard let s = v as? String, let d = a.date(from: s) ?? b.date(from: s) else { throw Problem("\(name) must be a date and time with a time zone, such as 2030-01-07T09:00:00Z") }; return d }

/// The start of each of the seven days in the week that ends at `reset`. A day begins at the hour the week resets.
func dayStarts(_ reset: Date) -> [Date] { (0..<7).map { Calendar.current.date(byAdding: .day, value: $0 - 7, to: reset)! } }
/// 0 to 6, or nil when the week's reset is not known or has passed.
func dayIndex(_ reset: Date?, now: Date) -> Int? { guard let reset, reset > now else { return nil }; return dayStarts(reset).lastIndex { $0 <= now } ?? 0 }

struct Policy { var enabled = true, hold = false, reserve = 2.0
  var limits: [String: Double] = [:]          // in force now, for this work
  var flat: [String: Double] = [:], daily: [String: [Double]] = [:], day: [String: Int] = [:]
  var models: [String: Double] = [:]; var task: String?; var status = "general"
  var paidUntil: Date?, paid = false          // the owner allows paid usage until then
  var whole: [String: Double] = [:]           // the limits before today's budget
  var budgetOn = false, shares: [String: (ends: Date, days: [Int: Double])] = [:]
  var freed: Set<String> = [], freedModels: Set<String> = [], byBudget: Set<String> = []   // providers and models a sprint covers, and providers today's budget holds lower
  /// What each of the seven days allows, whether or not there is a day-by-day plan.
  func week(_ p: String) -> [Double] { daily[p] ?? Array(repeating: flat[p] ?? 80, count: 7) } }

/// The limits for general work, or for one named task. `resets` says when each provider's week ends, which gives the day of the plan.
func effective(_ raw: [String: Any], task: String? = nil, resets: [String: Date] = [:], now: Date = Date()) throws -> Policy {
  var p = Policy()
  guard let on = flag(raw["enabled"]) else { throw Problem("the policy needs \"enabled\": true or false") }; p.enabled = on
  if let h = raw["hold"] { guard let h = flag(h) else { throw Problem("hold must be true or false") }; p.hold = h }
  if let r = raw["reserve"] { guard let r = num(r), r >= 0, r < 50 else { throw Problem("reserve must be a number from 0 to 49") }; p.reserve = r }
  if let u = raw["paid_usage_until_utc"] { let d = try moment(u, "paid_usage_until_utc"); p.paid = now < d; p.paidUntil = p.paid ? d : nil }
  for x in providers { p.flat[x] = try limit(raw[x], x, over: p.reserve) }
  for (x, v) in try set(raw["daily"], "daily") {
    guard providers.contains(x), let l = v as? [Any], l.count == 7 else { throw Problem("daily needs seven numbers for claude or codex, one for each day after the reset") }
    p.daily[x] = try l.enumerated().map { try limit($1, "daily: \(x) day \($0 + 1)", over: p.reserve) } }
  p.limits = p.flat
  for (x, l) in p.daily { // when the day can't be told, the strictest one applies
    if let d = dayIndex(resets[x], now: now) { p.day[x] = d + 1; p.limits[x] = l[d] } else { p.limits[x] = l.min()! } }
  for (k, v) in try set(raw["model_limits"], "model_limits") { p.models[k.lowercased()] = try limit(v, "model_limits: \(k)", over: p.reserve) }
  for (x, v) in try set(raw["budget"], "budget") {
    if x == "enforce" { guard let on = flag(v) else { throw Problem("budget: enforce must be true or false") }; p.budgetOn = on; continue }
    guard providers.contains(x), let e = v as? [String: Any] else { throw Problem("budget may only have enforce, claude and codex") }
    var days: [Int: Double] = [:]
    for (k, n) in try set(e["days"], "budget: days") { guard let d = Int(k), (1...7).contains(d), let n = num(n), n >= 0, n <= 100 else { throw Problem("budget: \(x) days must be 1 to 7, each with a number from 0 to 100") }; days[d - 1] = n }
    p.shares[x] = (try moment(e["week_ends_utc"], "budget: week_ends_utc"), days) }
  p.whole = p.limits
  let caps = try set(raw["task_caps"], "task_caps"), extra = try set(raw["exceptions"], "exceptions")
  guard let asked = task else { return p }
  guard let task = taskKey(raw, asked) else { throw Problem("unknown task \"\(asked)\". Run usage-check --sprints to see the names, or leave out --task for general work") }
  p.task = task; p.status = "named task"
  if let c = caps[task] { for (x, v) in try limits(c, "task_caps: \(task)", p.reserve) { p.limits[x] = min(p.limits[x]!, v) } }   // a cap can only tighten
  if let e = extra[task] { // an approved exception replaces the limit, for a while
    let s = try sprint(task, e, p.reserve)
    if now >= s.start && now < s.end { p.limits.merge(s.limits) { $1 }; p.models.merge(s.models) { $1 }; p.freed = Set(s.limits.keys); p.freedModels = Set(s.models.keys); p.status = "exception until \(ISO8601DateFormatter().string(from: s.end))" }
    else { p.status = now >= s.end ? "exception expired" : "exception not started" } }
  p.whole = p.limits; return p
}

/// A sprint's own limits. `about` says what the work is, and `was` holds earlier names, so agents can tell which sprint is meant.
struct Sprint { var name: String; var start, end: Date; var limits: [String: Double] = [:]; var models: [String: Double] = [:]; var approval = ""; var about = ""; var was: [String] = []; var by: String? = nil
  var all: [String: Double] { limits.merging(models) { a, _ in a } }
  /// The programs an agent checks for this sprint. A model's limit is part of the Claude check.
  var covers: [String] { providers.filter { limits[$0] != nil || ($0 == "claude" && !models.isEmpty) } }
  func state(_ now: Date) -> String { now >= end ? "ended" : now >= start ? "active" : "not started" }
  func called(_ n: String?) -> Bool { n == name || n.map(was.contains) == true } }
func sprint(_ name: String, _ v: Any, _ reserve: Double) throws -> Sprint {
  guard let e = v as? [String: Any], let a = e["approval"] as? String, !a.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem("the exception for \(name) has no recorded approval") }
  let s = try moment(e["starts_utc"], "starts_utc"), x = try moment(e["expires_utc"], "expires_utc")
  guard x > s, x.timeIntervalSince(s) <= 7 * 86400 else { throw Problem("the exception for \(name) must end after it starts and last seven days at most") }
  var m: [String: Double] = [:]; for (k, n) in try set(e["model_limits"], "exceptions: \(name) model_limits") { m[k.lowercased()] = try limit(n, "exceptions: \(name) \(k)", over: reserve) }
  guard e["description"] == nil || e["description"] is String, e["also_known_as"] == nil || e["also_known_as"] is [String] else { throw Problem("the exception for \(name) needs text for its description, and a list of names for also_known_as") }
  return Sprint(name: name, start: s, end: x, limits: e["limits"] == nil && !m.isEmpty ? [:] : try limits(e["limits"], "exceptions: \(name)", reserve), models: m, approval: a, about: e["description"] as? String ?? "", was: e["also_known_as"] as? [String] ?? [], by: e["added_by"] as? String) }

/// A name without capitals, spaces or marks: "Launch Sprint!" is launch-sprint.
func simpleName(_ s: String) -> String { s.lowercased().components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-")).inverted).filter { !$0.isEmpty }.joined(separator: "-") }
private func entries(_ raw: [String: Any], _ kind: String) -> [String: Any] { raw[kind] as? [String: Any] ?? [:] }
/// The sprint or cap an agent means. Its current name comes first, then an earlier one. Two that fit are not a match.
func taskKey(_ raw: [String: Any], _ asked: String) -> String? { let extra = entries(raw, "exceptions"), l = Set(extra.keys).union(entries(raw, "task_caps").keys), n = simpleName(asked)
  if l.contains(asked) { return asked }; guard !n.isEmpty else { return nil }
  let now = l.filter { simpleName($0) == n }; if !now.isEmpty { return now.count == 1 ? now.first : nil }
  let was = extra.filter { (($0.value as? [String: Any])?["also_known_as"] as? [String] ?? []).contains { simpleName($0) == n } }; return was.count == 1 ? was.first!.key : nil }
/// Every sprint that can be read, the one ending last first.
func sprints(_ raw: [String: Any]) -> [Sprint] { entries(raw, "exceptions").compactMap { try? sprint($0.key, $0.value, 0) }.sorted { ($0.end, $0.name) > ($1.end, $1.name) } }

/// Adds a sprint, or changes the one called `old`. A new name keeps the old one, so agents that were given it still find the sprint.
func saveSprint(_ s: Sprint, old: String? = nil) throws {
  try changePolicy { r in var l = entries(r, "exceptions"), e = old.flatMap { l[$0] as? [String: Any] } ?? [:], n = s
    guard !n.name.isEmpty else { throw Problem("the sprint needs a name") }
    var others = r; l = l.filter { $0.key != old }; others["exceptions"] = l
    if let k = taskKey(others, n.name) { throw Problem(k == n.name ? "the name \(k) is already used" : "\(n.name) is an earlier name of \(k)") }
    if let old, old != n.name, !n.was.contains(old) { n.was.append(old) }; n.was.removeAll { $0 == n.name || taskKey(others, $0) != nil }
    let iso = ISO8601DateFormatter(); e["starts_utc"] = iso.string(from: n.start); e["expires_utc"] = iso.string(from: n.end); e["approval"] = n.approval
    e["limits"] = n.limits.isEmpty ? nil : n.limits.mapValues(tidy); e["model_limits"] = n.models.isEmpty ? nil : n.models.mapValues(tidy)
    e["description"] = n.about.isEmpty ? nil : n.about; e["also_known_as"] = n.was.isEmpty ? nil : n.was; e["added_by"] = n.by; l[n.name] = e; r["exceptions"] = l } }
func removeSprint(_ n: String) throws { try changePolicy { r in var l = entries(r, "exceptions"); l[n] = nil; r["exceptions"] = l } }

func readPolicy() throws -> [String: Any] {
  guard let d = try? Data(contentsOf: policyFile) else { throw Problem("no policy at \(policyFile.path)") }
  guard let r = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { throw Problem("\(policyFile.path) is not valid JSON") }; return r }

let firstPolicy: [String: Any] = ["enabled": true, "claude": 80, "codex": 80, "reserve": 2, "model_limits": [String: Any](), "task_caps": [String: Any](), "exceptions": [String: Any]()]
/// A first run starts with a valid policy. A file that is there but can't be read is left alone.
func firstRun() throws { try locked("policy.lock") { if !FileManager.default.fileExists(atPath: policyFile.path) { try writePolicy(firstPolicy) } } }
func writePolicy(_ r: [String: Any]) throws { try JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: policyFile, options: .atomic) }

/// Changes the policy. Refuses to write over one it can't read, or to save one that isn't valid. Settings it doesn't know are kept.
func changePolicy(_ f: (inout [String: Any]) throws -> Void) throws {
  try locked("policy.lock") { var r = try readPolicy(); _ = try effective(r); try f(&r); _ = try effective(r)
    for (k, v) in try set(r["exceptions"], "exceptions") { _ = try sprint(k, v, num(r["reserve"]) ?? 2) }
    for (k, v) in try set(r["task_caps"], "task_caps") { _ = try limits(v, "task_caps: \(k)", num(r["reserve"]) ?? 2) }
    do { try writePolicy(r) } catch { throw Problem("can't save \(policyFile.path)") } } }

// MARK: Day plans

let evenPace: [Double] = [15, 30, 45, 60, 75, 85, 95]
/// Goes two days ahead on the big day, then holds there until the even pace catches up.
func bigDay(_ d: Int) -> [Double] { let top = evenPace[min(d + 2, 6)]; return evenPace.enumerated().map { $0 < d ? $1 : max($1, top) } }
/// Limits only ever rise through the week, so moving one day carries its neighbors along.
func moved(_ plan: [Double], day: Int, to v: Double) -> [Double] { plan.enumerated().map { $0 == day ? v : $0 < day ? min($1, v) : max($1, v) } }

// MARK: Readings shared by the app and every agent

/// One process at a time, so many agents checking together ask the provider only once.
func locked<T>(_ name: String, _ f: () throws -> T) throws -> T {
  try? FileManager.default.createDirectory(at: quiet, withIntermediateDirectories: true)
  let fd = open(dataDir.appendingPathComponent(name).path, O_CREAT | O_RDWR, 0o644)
  guard fd >= 0 else { throw Problem("can't write in \(dataDir.path). If you run in a sandbox, ask to run this check outside it") }
  flock(fd, LOCK_EX); defer { flock(fd, LOCK_UN); close(fd) }; return try f() }

private func file(_ p: String) -> URL { dataDir.appendingPathComponent("reading-\(p).json") }
private func saved<T: Decodable>(_ p: String, _ t: T.Type) -> T? { (try? Data(contentsOf: file(p))).flatMap { try? JSONDecoder().decode(t, from: $0) } }
private func shared<T: Codable>(_ p: String, _ fresh: Bool, _ at: KeyPath<T, Date>, _ last: () -> T?, _ read: () throws -> T) throws -> T {
  try locked("reading-\(p).lock") {
    func keep(_ r: T) { try? JSONEncoder().encode(r).write(to: file(p), options: .atomic) }
    if !fresh, let old = saved(p, T.self), (0..<60).contains(Date().timeIntervalSince(old[keyPath: at])), let r = last() { keep(r); return r }
    do { let r = try read(); keep(r); return r } catch { if let r = last() { keep(r) }; throw error } } }   // a failed reading can still show paid usage, and that must not be forgotten

/// If a check ever costs something, checks stop until the owner starts them again.
let stopFile = dataDir.appendingPathComponent("claude-stopped")
var claudeStopped: Bool { FileManager.default.fileExists(atPath: stopFile.path) }
func claudeReading(fresh: Bool) throws -> ClaudeReading {
  try shared("claude", fresh, \.askedAt, lastClaude) { if claudeStopped { throw ReadError.spent }
    do { var r = try readClaude(cwd: quiet)
      if let was = savedClaude()?.account, let now = r.account, was != now { forget("claude") }
      if let old = savedClaude(), r.otherAccount != true, old.account == nil || r.account == nil || old.account == r.account {
        if usageReport() == nil, old.week.used == r.week.used, old.models.map(\.meter.used) == r.models.map(\.meter.used) { r.at = min(old.at, r.at) }   // the same figures with no date could be old ones
        r.account = r.account ?? old.account; if old.undated == true, r.undated != true, old.at > r.at { forget("claude") }   // figures with a date replace those without
        let new = r; if old.at > r.at, old.undated != true || r.undated == true { r = old; r.asked = new.asked; r.extra = new.extra; r.extraAt = new.extraAt }
        if new.extra == nil || new.extra == false && old.extra != nil && (old.extraAt ?? old.at) > (new.extraAt ?? new.at) { r.extra = old.extra; r.extraAt = old.extraAt ?? old.at } }   // the last that was told
      remember("claude", r.at, r.week.used); for m in r.models { remember(modelLine(m.key), r.at, m.meter.used) }; return r } catch ReadError.spent { try? Data().write(to: stopFile); throw ReadError.spent } } }
/// The history file of one model's own limit.
func modelLine(_ key: String) -> String { "claude-" + key.filter { $0.isLetter || $0.isNumber } }
func codexReading(fresh: Bool) throws -> CodexReading { try shared("codex", fresh, \.at, lastCodex) { defer { noteCredits(codexSeen?.credits, codexSeen?.at ?? Date()) }; codexSeen = nil; let r = try readCodex(cwd: quiet); remember("codex", r.at, r.week.used); return r } }
/// Version 0.0.9's first builds dated a reading by when they asked, so the report's own date counts for those.
private func savedClaude() -> ClaudeReading? { var r = saved("claude", ClaudeReading.self); if let x = r, x.asked == nil, let now = usageReport(), now.mine { r!.at = min(x.at, now.at) }; return r }
/// The last readings, with whatever is known now about paid usage. None once checks have stopped themselves, or for another account.
func lastClaude() -> ClaudeReading? { guard !claudeStopped, var r = savedClaude() else { return nil }
  if let was = r.account, let now = claudeAccount(), was != now { return nil }
  if let now = usageReport() { if !now.mine { r.extra = nil } else if let x = now.extra, r.extra == nil || now.at >= r.extraAt ?? r.at || x && r.extra != true { r.extra = x; r.extraAt = now.at } }
  return r }
func lastCodex() -> CodexReading? { saved("codex", CodexReading.self).map { var r = $0
  if let s = codexSeen, s.at > r.at { r.credits = s.credits ?? r.credits; if let x = s.short { r.short = Meter(used: x.used, resets: x.resets ?? s.at.addingTimeInterval(5 * 3600)) } }
  return r } }
/// A new reading. When there can't be one, the last, with the reason: a glitch is not a reason to stop. A check that cost something is.
func newest<T>(_ p: String, _ read: () throws -> T, _ last: () -> T?) throws -> (T, String?) {
  do { return (try read(), nil) } catch ReadError.spent { throw ReadError.spent } catch { guard let old = last() else { throw error }; return (old, explain(error, p)) } }
/// The end of the week stays true however old the reading is, until it passes.
func knownWeeks() -> [String: Meter] { var r: [String: Meter] = [:]; r["claude"] = saved("claude", ClaudeReading.self)?.week; r["codex"] = saved("codex", CodexReading.self)?.week; return r }

func explain(_ e: Error, _ p: String) -> String {
  switch e { case let x as Problem: return x.text
    case ReadError.signIn: return "Claude Code needs you to sign in again"
    case ReadError.spent: return "a Claude check used some of your allowance, so Claude checks are stopped. The owner can start them again after updating Claude Code"
    case ReadError.other(let w): return w.hasSuffix(".") ? String(w.dropLast()) : w
    default: return "\(p.capitalized) could not be started" } }

// MARK: The answer

/// `finish` says whether work already under way may be finished.
struct Verdict { var ok: Bool; var why: String; var used: Double?; var limit: Double?; var finish = true }

/// The model families an agent named. Version numbers never matter: every Claude model has the same limit, unless its family has its own.
/// A name that doesn't say the family, such as "best", could mean any of them, so all their limits apply and `vague` is true.
func modelWords(_ model: String, _ known: [String]) -> (words: Set<String>, vague: Bool) {
  let n = model.lowercased() == "opusplan" ? "opus sonnet" : model.lowercased()
  var w = Set((["opus", "sonnet", "haiku", "fable"] + known).filter { n.contains($0) }); for g in groups("claude-([a-z]+)", n) { w.insert(g[1]!) }
  guard w.isEmpty else { return (w, false) }
  return groups("claude-[0-9]", n).isEmpty ? (Set(known), true) : ([], false) }

/// The provider's own limits apply, unless the owner allows paid usage and there is some to use (`payable`). Yours apply while the policy is on. `words` are the Claude models that will do the work.
func verdict(_ name: String, week: Double, session: Double?, models: [String: Double] = [:], words: Set<String> = [], own: Double, whole: Double? = nil, payable: Bool = false, about: Bool = false, _ p: Policy) -> Verdict {
  let is_ = about ? "is about" : "is"; var w = [("weekly", week, own)]
  for (m, used) in models.sorted(by: { $0.key < $1.key }) where words.contains(m) { w.append(("\(m.capitalized) weekly", used, p.models[m] ?? whole ?? own)) }
  for (m, l) in p.models.sorted(by: { $0.key < $1.key }) where words.contains(m) && models[m] == nil { w.append(("weekly (\(m.capitalized) limit)", week, l)) }
  if p.hold { return Verdict(ok: false, why: "the owner has put new work on hold", used: week, limit: own) }
  for (l, u, _) in w + (session.map { [("session", $0, 0)] } ?? []) where u >= 100 && !(p.paid && payable) { return Verdict(ok: false, why: "\(name) \(l) allowance is used up", used: u, limit: 100, finish: false) }
  if p.enabled { for (l, u, x) in w {
    if u >= x { return Verdict(ok: false, why: "\(name) \(l) usage \(is_) \(show(u))%, \(u > x ? "over" : "at") the \(show(x))% limit. Stop and tell the owner", used: u, limit: x, finish: false) }
    if u >= x - p.reserve { return Verdict(ok: false, why: "\(name) \(l) usage \(is_) \(show(u))%. New work stops at \(show(x - p.reserve))% (the limit is \(show(x))%)", used: u, limit: x) } } }
  return Verdict(ok: true, why: "\(name) weekly usage \(is_) \(show(week))%", used: week, limit: own) }

/// What an agent is told, and what that rests on. `until` is how long an "ok" would last with no new reading.
struct Answer { var v: Verdict; var p: Policy; var week: Double; var models: [String: Double]; var session: Double?; var estimated = false; var until: Date? }
/// Judges a reading against the limits. An old one is judged by where usage probably is now, for up to `graceAge`.
func judge(_ c: String, _ week: Meter, at: Date, session: Meter?, models: [String: Meter] = [:], words: Set<String> = [], payable: Bool, known: Date? = nil, _ raw: [String: Any], task: String? = nil, now: Date = Date()) throws -> Answer {
  let age = now.timeIntervalSince(at), line = points(c), hourly = climb(line, at: at, used: week.used, resets: week.resets), over = week.resets.map { $0 <= now } ?? false, name = c.capitalized
  let paces = Dictionary(uniqueKeysWithValues: models.map { k, m -> (String, Double) in let l = points(modelLine(k)); return (k, l.count < 2 ? hourly : climb(l, at: at, used: m.used, resets: m.resets)) })   // each limit has its own pace
  func total(_ t: Date) -> Double { later(week, at: at, now: t, hourly: hourly).used }
  func look(_ t: Date, guess: Bool) throws -> Answer {
    func move(_ m: Meter, _ pace: Double) -> Meter { guess || m.resets.map { $0 <= t } == true ? later(m, at: at, now: t, hourly: pace) : m }
    let w = move(week, hourly), m = Dictionary(uniqueKeysWithValues: models.map { ($0.key, move($0.value, paces[$0.key]!).used) }), s = session.flatMap { ($0.resets ?? at.addingTimeInterval(5 * 3600)) > t ? $0.used : nil }   // a session lasts five hours
    var p = try effective(raw, task: task, resets: w.resets.map { [c: $0] } ?? [:], now: t)
    // What the estimate adds belongs to the day it is used on.
    let days = guess ? dayStarts(w.resets ?? t.addingTimeInterval(7 * 86400)).filter { $0 > at && $0 <= t }.map { Point(at: $0.addingTimeInterval(-1), used: total($0.addingTimeInterval(-1))) } : []
    p.keepToBudget(c, w, line + days, now: t)
    return Answer(v: verdict(name, week: w.used, session: s, models: m, words: words, own: p.limits[c]!, whole: p.whole[c], payable: payable, about: guess, p), p: p, week: w.used, models: m, session: s, estimated: guess) }
  var a = try look(now, guess: over)
  if !a.v.ok, age > freshAge { let v = a.v; a = try look(now, guess: true); a.v = v; return a }   // already over in the confirmed figures
  if a.v.ok, age > freshAge || over { a = try look(now, guess: true); let was = "\(show(week.used))% was confirmed \(ago(age)) ago"
    if age > graceAge { a.v = Verdict(ok: false, why: "there has been no new \(name) reading for \(ago(age)). Finish what is under way, then tell the owner", used: a.week, limit: a.p.limits[c]) }
    else if a.v.ok { a.v.why += ". This is an estimate, because there is no new reading: \(was). Keep working" }
    else if !a.p.hold { let what = a.v.why.components(separatedBy: " usage ")[0].components(separatedBy: " allowance ")[0]   // an estimate can't say that a limit was passed, so work under way may finish
      a.v.finish = true; a.v.why = "\(what) usage is about \(show(a.v.used ?? a.week))%, too close to the limit to go on without a new reading. This is an estimate: \(was). Finish what is under way, then tell the owner" } }
  if a.v.ok { let end = min((a.p.paid ? at : min(at, known ?? at)).addingTimeInterval(graceAge), a.p.paidUntil ?? .distantFuture); var t = now; a.until = min(now, end); while t < end, try look(t, guess: over || t.timeIntervalSince(at) > freshAge).v.ok { a.until = t; t += 60 } }
  return a }
func ago(_ s: Double) -> String { let m = max(1, Int(min(s, 1e9) / 60)); return m < 120 ? "\(m) minute\(m == 1 ? "" : "s")" : "\(m / 60) hours" }

/// Why new work could cost money now, or nil. `sure` is false when that only can't be ruled out. `keys` are the settings of the program that asks.
func paidRisk(_ provider: String, extra: Bool?, keys: [String: String] = [:], _ p: Policy) -> (why: String, sure: Bool)? {
  guard !p.paid else { return nil }
  let names = provider == "claude" ? ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX"] : ["CODEX_API_KEY"]
  if let k = names.first(where: { !["", "0", "false"].contains((keys[$0] ?? "").lowercased()) }) { return ("\(k) is set where this agent runs, so work could be billed outside the subscription. Stop and tell the owner", true) }
  guard provider == "claude" else { return nil }
  switch extra { case false?: return nil
    case true?: return ("Claude's paid extra usage is on, and the owner has not allowed paid usage. Stop and tell the owner. They can turn it off in Claude's settings, under Usage", true)
    case nil: return ("can't confirm that Claude's paid extra usage is off. Try again in a few minutes, then tell the owner", false) } }

/// The Codex credit balance the owner accepted, the last one Codex told (`now`), and when. The first one seen is accepted.
/// Only a reading from Codex and the owner's acceptance change it.
private let creditsFile = dataDir.appendingPathComponent("codex-credits.json")
private var creditMemo: (accepted: String?, now: String, at: Date)?   // in case it can't be written
private func creditNote() -> (accepted: String?, now: String, at: Date)? { let f = creditFile(); if let m = creditMemo, let x = f, m.at > x.at { return m }; return f }
private func creditFile() -> (accepted: String?, now: String, at: Date)? {
  guard let k = (try? Data(contentsOf: creditsFile)).flatMap({ try? JSONDecoder().decode([String: String].self, from: $0) }) else { return nil }
  if let n = k["now"], let t = k["at"].flatMap(Double.init) { return (k["accepted"], n, Date(timeIntervalSince1970: t)) }
  // An earlier version kept only the accepted balance, and the last one in its reading.
  guard let a = k["accepted"] else { return nil }; if let r = saved("codex", CodexReading.self), let b = r.credits, b != "unknown" || Double(a) == 0 { return (a, b, r.at) }
  return (a, a, (try? FileManager.default.attributesOfItem(atPath: creditsFile.path))?[.modificationDate] as? Date ?? .distantPast) }
private func writeCredits(_ accepted: String?, _ now: String, _ at: Date) throws { creditMemo = (accepted, now, at); var k = ["now": now, "at": "\(at.timeIntervalSince1970)"]; k["accepted"] = accepted; try JSONEncoder().encode(k).write(to: creditsFile, options: .atomic) }
/// Credits without an amount say nothing new, unless there were none before.
func noteCredits(_ balance: String?, _ at: Date) {
  let k = creditNote(); if k == nil, FileManager.default.fileExists(atPath: creditsFile.path) { return }
  guard let b = balance, b != "unknown" || k == nil || k!.accepted.flatMap(Double.init) == 0 else { if let k { try? writeCredits(k.accepted, k.now, k.at) }; return }
  if let k, k.at > at { return }; try? writeCredits(k?.accepted ?? (b == "unknown" ? nil : b), b, at) }
/// The last balance Codex told, while it still counts.
func creditsNow() -> String? { creditNote().flatMap { Date().timeIntervalSince($0.at) < graceAge ? $0.now : nil } }
/// Whether the balance changed. Any change holds Codex work until the owner accepts it. Nil when Codex has never reported one.
/// A balance that goes missing counts as unchanged for `graceAge`. After that it is a problem.
func creditsChanged() throws -> Bool? {
  guard FileManager.default.fileExists(atPath: creditsFile.path) else { return nil }
  guard let k = creditNote() else { throw Problem("the saved Codex credit balance can't be read") }
  guard let a = k.accepted else { throw Problem("Codex says there are credits but not how many, so a change can't be ruled out") }
  if k.now != a, Double(k.now) == nil || Double(k.now) != Double(a) { return true }   // "0" and "0.00" are the same
  if Date().timeIntervalSince(k.at) > graceAge { throw Problem("Codex did not report your credit balance, so a change can't be ruled out") }
  return false }
func creditsConfirmed() -> Date? { creditNote()?.at }
func acceptCredits() throws { guard let k = creditNote(), k.now != "unknown" else { throw Problem("Codex did not report your credit balance, so there is nothing to accept") }; try writeCredits(k.now, k.now, Date()) }

/// A record of each answer, for the Agents page. Losing one never changes an answer.
struct Check: Codable { var at: Date; var agent: String?; var provider: String; var task: String?; var ok: Bool; var used: Double?; var limit: Double?; var why: String; var model: String? = nil }
private let checksFile = dataDir.appendingPathComponent("checks.json")
func readChecks() -> [Check] { (try? Data(contentsOf: checksFile)).flatMap { try? JSONDecoder().decode([Check].self, from: $0) } ?? [] }
func record(_ c: Check) { try? locked("checks.lock") { try JSONEncoder().encode(Array((readChecks() + [c]).suffix(200))).write(to: checksFile, options: .atomic) } }

// MARK: Setting up an agent

struct Agent { var id, name, provider, file: String }
let agents = [Agent(id: "claude-code", name: "Claude Code", provider: "claude", file: "~/.claude/CLAUDE.md"), Agent(id: "codex", name: "Codex", provider: "codex", file: "~/.codex/AGENTS.md")]
let commandFile = home + "/.local/bin/usage-check"
/// Whether the usage-check command runs this copy of the app, with these limits.
var commandReaches: Bool { guard let t = try? String(contentsOfFile: commandFile, encoding: .utf8), let me = Bundle.main.executablePath else { return false }
  func plain(_ s: String) -> String { s.replacingOccurrences(of: "/private/", with: "/") }
  return plain(t).contains(plain(me) + "\"") && (separate ? plain(t).contains(plain(folder.path) + "\"") : !t.contains("export QUARTERMASTER_HOME")) }
/// What agents run. A separate copy without its own command gives the long form, so a test agent reads the test copy's limits.
var command: String { !separate || commandReaches ? "~/.local/bin/usage-check" : "QUARTERMASTER_HOME='\(folder.path)' '\(Bundle.main.executablePath ?? "")' usage-check" }
func setupPrompt(_ a: Agent) -> String {
  let claude = "\(command) --agent \"\(a.name)\" --check claude --model FULL_MODEL_NAME", codex = "\(command) --agent \"\(a.name)\" --check codex"
  return """
  Set yourself up to follow my usage limits.

  1. Add the rule below to your standing instructions for every project (\(a.file)), unless it is already there. Leave the rest of that file alone, and show me the change before you save it.
  2. Run the check once to show that it works, and tell me what it says.

  ## Usage limits

  Before starting substantial work, launching other agents or beginning a batch, run:

  `\(a.provider == "claude" ? claude : codex)`

  \(a.provider == "claude" ? "Give the full name of the model that will do the work, for example claude-opus-5-6. Before using Codex, run `\(codex)` too." : "Before using Claude, run `\(claude)` too, with the full name of the model.")

  - On "ok", go ahead. Check again during long work. An "ok" that is an estimate counts in full, so keep working.
  - On "hold", start nothing new. Finish or save what is under way, then tell me the reason.
  - If the check gives no answer, try once more, outside the sandbox if you run in one. Then go by your last answer: after an "ok", keep working until its `keep_going_until`, and mention it when you report. With no earlier "ok", or after that time, start nothing new and tell me.
  - Add `--task NAME` only for a sprint or task I have named. If you aren't sure which one I mean, run `\(command) --sprints` and compare the descriptions with your work. If none clearly fits, ask me. Never pick one because its limit is higher.
  - Never change my limits, use a reset, accept a credit change, buy credits switch to an API key or allow paid usage unless I ask for exactly that. When I ask you to set a sprint budget, `\(command) --help` shows how.
  """ }

/// What to paste into an agent's chat so it works under one sprint or cap.
func sprintPrompt(_ name: String, _ covers: [String], until: Date?, about: String = "") -> String {
  let lines = providers.filter(covers.contains).map { "`\(command) --agent \"YOUR NAME\" --check \($0)\($0 == "claude" ? " --model FULL_MODEL_NAME" : "") --task \(name)`" }
  return """
  This work is part of \(name).\(about.isEmpty ? " " : "\n\nWhat it covers: \(about)\n\n")Before you start it, and again during long work, run the usage check with `--task \(name)` added:

  \(lines.joined(separator: "\n"))

  Put your own name in place of YOUR NAME, for example Codex.\(covers.contains("claude") ? " Use the full name of the Claude model that will do the work, for example claude-opus-5-6." : "")\(lines.count > 1 ? " Run the one for the program doing the work." : "")
  On "ok", go ahead. On "hold", start nothing new and tell me the reason. If the check gives no answer, go by your last answer: an "ok" counts until its `keep_going_until`.
  Use `--task \(name)` for this work only\(until.map { ", and only until \(stamp($0, "EEE MMM d, h:mm a"))" } ?? ""). Check all other work without it.
  Run it once now and tell me what it says.
  """ }

// MARK: The usage-check command

let help = """
Reads your own Claude and Codex allowance and applies your limits before new work starts.

  usage-check                              show both readings
  usage-check --check claude --model NAME  answer "ok" or "hold" for new work
  usage-check --check codex
  usage-check --policy                     show the limits in force
  usage-check --setup claude-code          print the setup prompt for an agent (or codex)
  usage-check --sprints                    list the sprints, what each one covers and its limits
  usage-check --handoff NAME               print what to paste into an agent working on a sprint or task

  --task NAME     use the limits of a named sprint or task
  --agent NAME    say who is asking, for the app's list of recent checks
  --fresh         ignore a reading taken in the last minute

Sprint budgets, only when the owner asks for exactly this:
  usage-check --add-sprint "Launch sprint" --limit claude=75 --limit fable=90 --limit codex=60 \\
      --until 2d --about "What the work is, and any other names for it" --approved "What the owner said"
  usage-check --edit-sprint launch-sprint --limit codex=70 --approved "What the owner said"
  usage-check --remove-sprint launch-sprint

  --limit NAME=N  stop at N% of the whole week used. NAME is claude, codex or a model such as fable.
                  NAME=usual goes back to the usual limit
  --until WHEN    2d, 12h, or a date and time such as "2030-01-09 17:00". Seven days at most, 2d if left out
  --rename NEW    with --edit-sprint: the earlier name keeps working
  --approved TEXT the owner's own words. Needed to add or change a sprint. The owner sees it, and an alert

For the owner, not for agents:
  usage-check --set claude=80              one limit for every day
  usage-check --accept-credits             accept the current Codex credit balance
  usage-check --resume-claude              start Claude checks again after they stopped themselves
  usage-check --init                       create the first limits file, if there is none

Exit codes: 0 ok, 3 hold, 2 wrong use. It never reads a saved login, makes no model call and sends nothing anywhere else.
"""

func usageCheck(_ args: [String]) -> Int32 {
  func wrong(_ t: String) -> Int32 { FileHandle.standardError.write(Data("usage-check: \(t)\nTry usage-check --help\n".utf8)); return 2 }
  func out(_ d: [String: Any]) { print(String(decoding: try! JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)) }
  var o: [String: String] = [:], i = 0; let actions = ["--policy", "--check", "--set", "--accept-credits", "--resume-claude", "--setup", "--init", "--handoff", "--sprints", "--add-sprint", "--edit-sprint", "--remove-sprint"], values = ["--check", "--set", "--setup", "--handoff", "--task", "--model", "--agent", "--add-sprint", "--edit-sprint", "--remove-sprint", "--until", "--about", "--approved", "--rename"]; var given: [String] = []
  while i < args.count { let a = args[i]
    if ["--help", "-h"].contains(a) { print(help); return 0 }
    if ["--policy", "--accept-credits", "--resume-claude", "--fresh", "--init", "--sprints"].contains(a) { o[a] = "" }
    else if a == "--limit" || values.contains(a) { i += 1; guard i < args.count else { return wrong("\(a) needs a value") }; if a == "--limit" { given += args[i].components(separatedBy: ",") } else { o[a] = args[i] } }
    else { return wrong("unknown option \(a)") }
    i += 1 }
  guard actions.filter({ o[$0] != nil }).count <= 1 else { return wrong("choose one action") }
  let changing = o["--add-sprint"] != nil || o["--edit-sprint"] != nil
  if !changing, let x = ["--until", "--about", "--approved", "--rename"].first(where: { o[$0] != nil }) ?? (given.isEmpty ? nil : "--limit") { return wrong("\(x) goes with --add-sprint or --edit-sprint") }
  if o["--rename"] != nil && o["--edit-sprint"] == nil { return wrong("--rename goes with --edit-sprint") }
  let asked = o["--task"], fresh = o["--fresh"] != nil, who = o["--agent"] ?? (ProcessInfo.processInfo.environment["CLAUDECODE"] != nil ? "Claude Code" : nil)
  func told(_ s: Sprint) -> [String: Any] { let iso = ISO8601DateFormatter(); var d: [String: Any] = ["name": s.name, "limits": s.all.mapValues(tidy), "starts": iso.string(from: s.start), "ends": iso.string(from: s.end), "state": s.state(Date()), "approval": s.approval]
    if !s.about.isEmpty { d["description"] = s.about }; if !s.was.isEmpty { d["also_known_as"] = s.was }; if let b = s.by { d["added_by"] = b }; return d }
  func number(_ p: Policy) -> [String: Any] {
    var d: [String: Any] = ["enabled": p.enabled, "hold": p.hold, "reserve": tidy(p.reserve), "limits": p.limits.mapValues(tidy), "new_work_stops_at": p.limits.mapValues { tidy($0 - p.reserve) }, "model_limits": p.models.mapValues(tidy), "status": p.status]
    d["paid_usage_allowed"] = p.paid; if let u = p.paidUntil { d["paid_usage_until"] = ISO8601DateFormatter().string(from: u) }
    d["daily_budget_enforced"] = p.budgetOn; d["file"] = policyFile.path; d["separate_copy"] = separate
    if !p.daily.isEmpty { d["daily"] = p.daily.mapValues { $0.map(tidy) }; d["day"] = p.day }; if let t = p.task { d["task"] = t }; return d }
  do {
    if o["--init"] != nil { try firstRun(); return 0 }
    if let s = o["--set"] { let x = s.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
      guard x.count == 2, providers.contains(x[0]), let v = Double(x[1]), v.isFinite else { throw Problem("use --set claude=NUMBER or --set codex=NUMBER") }
      try changePolicy { r in r[x[0]] = tidy(v); if var d = r["daily"] as? [String: Any] { d[x[0]] = nil; r["daily"] = d.isEmpty ? nil : d } } }
    if changing { try changeSprint(o, given, who); let raw = try readPolicy(), n = o["--rename"] ?? o["--add-sprint"] ?? o["--edit-sprint"]!; out(["saved": sprints(raw).first { $0.name == taskKey(raw, n) }.map(told) as Any, "file": policyFile.path]); return 0 }
    if let n = o["--remove-sprint"] { let raw = try readPolicy(); guard let k = taskKey(raw, n), sprints(raw).contains(where: { $0.name == k }) else { throw Problem("there is no sprint called \"\(n)\"") }; try removeSprint(k); print("Removed \(k). The usual limits apply to that work now."); return 0 }
    if o["--sprints"] != nil { let raw = try readPolicy(); _ = try effective(raw)
      out(["sprints": sprints(raw).map(told), "caps": entries(raw, "task_caps"), "note": "Use --task NAME only for the work a sprint describes. If none clearly fits, ask the owner."]); return 0 }
    let task = asked.map { a in (try? readPolicy()).flatMap { taskKey($0, a) } ?? a }
    if o["--set"] != nil || o["--policy"] != nil { let w = knownWeeks(); var p = try effective(try readPolicy(), task: task, resets: w.compactMapValues(\.resets))
      for (x, m) in w where m.resets.map({ $0 > Date() }) == true { p.keepToBudget(x, m, points(x), now: Date()) }
      out(number(p)); return 0 }
    if o["--resume-claude"] != nil { try? FileManager.default.removeItem(at: stopFile); print("Claude checks are on."); return 0 }
    if o["--accept-credits"] != nil { guard let b = try codexReading(fresh: true).credits, b != "unknown" else { throw Problem("Codex did not report your credit balance, so there is nothing to accept") }; try acceptCredits(); print("Accepted the current Codex credit balance."); return 0 }
    if let s = o["--setup"] { guard let a = agents.first(where: { $0.id == s }) else { return wrong("--setup needs claude-code or codex") }; print(setupPrompt(a)); return 0 }
    if let n = o["--handoff"] { let raw = try readPolicy(); _ = try effective(raw, task: n)
      let k = taskKey(raw, n)!, s = try entries(raw, "exceptions")[k].map { try sprint(k, $0, 0) }
      print(sprintPrompt(k, s?.covers ?? Array((entries(raw, "task_caps")[k] as? [String: Any] ?? [:]).keys), until: s?.end, about: s?.about ?? "")); return 0 }
    if let c = o["--check"] {
      guard providers.contains(c) else { return wrong("--check needs claude or codex") }
      if c == "claude" && o["--model"] == nil { return wrong("--check claude needs --model, so a limit for that model is not missed") }
      func note(_ v: Verdict) { record(Check(at: Date(), agent: who, provider: c, task: task, ok: v.ok, used: v.used, limit: v.limit, why: v.why, model: o["--model"])) }
      do {
        var raw = try readPolicy(); _ = try effective(raw, task: task)
        var a: Answer, reading: [String: Any], at: Date, words: Set<String> = [], vague = false, extra: Bool?, credits: Bool?, trouble: String?
        if c == "claude" { let r: ClaudeReading; (r, trouble) = try newest(c, { try claudeReading(fresh: fresh) }, lastClaude); at = r.at; raw = try readPolicy()   // reading takes a while, and the limits may have changed
          let told = r.extraAt ?? r.at; extra = r.extra(Date())
          let m = Dictionary(r.models.map { ($0.key, $0.meter) }) { $0.used > $1.used ? $0 : $1 }
          (words, vague) = modelWords(o["--model"]!, ["opus", "sonnet", "haiku", "fable"] + Array(m.keys) + Array(try effective(raw, task: task).models.keys))
          a = try judge(c, r.week, at: at, session: r.session, models: m, words: words, payable: r.extra == true, known: told, raw, task: task)
          reading = ["weekly": tidy(r.week.used), "models": m.mapValues { tidy($0.used) }]; if let s = r.session { reading["session"] = tidy(s.used) }; if let x = r.week.resets { reading["resets"] = ISO8601DateFormatter().string(from: x) }; if let x = extra { reading["extra_usage"] = x }
        } else { let r: CodexReading; (r, trouble) = try newest(c, { try codexReading(fresh: fresh) }, lastCodex); at = r.at; raw = try readPolicy()
          a = try judge(c, r.week, at: at, session: r.short, payable: r.hasCredits, known: creditsConfirmed(), raw, task: task)
          let changed: Bool?; do { changed = try creditsChanged() } catch { if !a.p.paid { throw error }; changed = nil }; credits = changed
          if !a.p.paid, changed == true { var v = a.v; v.ok = false; v.finish = false; v.limit = nil; v.why = "the Codex credit balance changed. The owner should look into it, then accept it in the app"; a.v = v }
          reading = ["weekly": tidy(r.week.used)]; if let s = r.short { reading["session"] = tidy(s.used) }; if let x = r.week.resets { reading["resets"] = ISO8601DateFormatter().string(from: x) } }
        let p = a.p; var v = a.v
        if vague, !v.ok, !p.hold { v.why += ". \"\(o["--model"]!)\" doesn't say which Claude model it is, so every model's limit applies. With the full name, for example claude-opus-5-6, only its own does" }
        if let x = paidRisk(c, extra: extra, keys: ProcessInfo.processInfo.environment, p), v.ok || x.sure { v = Verdict(ok: false, why: x.why, used: v.used, limit: nil, finish: !x.sure) }
        if !v.ok, p.byBudget.contains(c), v.limit == p.limits[c] { v.why += ". That is today’s budget" }
        note(v)
        var d: [String: Any] = ["verdict": v.ok ? "ok" : "hold", "why": v.why, "seconds_old": Int(max(0, min(1e9, Date().timeIntervalSince(at)))), "reading": reading, "limit": tidy(p.limits[c]!), "limits_on": p.enabled, "paid_usage_allowed": p.paid, "policy": p.status.hasPrefix("exception until") && !p.freed.contains(c) && (c != "claude" || p.freedModels.isDisjoint(with: words)) ? "general, because the exception for \(task ?? "") does not cover \(c)" : p.status]
        if a.estimated { d["estimated"] = true; var e: [String: Any] = ["weekly": tidy(a.week), "models": a.models.mapValues(tidy)]; if let x = a.session { e["session"] = tidy(x) }; d["estimate"] = e; if let trouble { d["no_new_reading_because"] = trouble } }
        if v.ok, let u = a.until { d["keep_going_until"] = ISO8601DateFormatter().string(from: u) }
        if !v.ok { d["may_finish_current_work"] = v.finish }; if let t = task { d["task"] = t; if t != asked { d["asked_for"] = asked }; if let s = sprints(raw).first(where: { $0.name == t }), !s.about.isEmpty { d["task_description"] = s.about } }
        if let n = p.day[c] { d["day_of_week_plan"] = n }; if let x = credits { d["credits_changed"] = x }
        out(d); return v.ok ? 0 : 3
      } catch { note(Verdict(ok: false, why: explain(error, c))); throw error } }
    if task != nil { return wrong("--task goes with --check or --policy") }
    var bad = false
    for p in providers { do {
      if p == "claude" { let r = try claudeReading(fresh: fresh); print("Claude \(([show(r.week.used) + "% of the week used"] + r.models.map { "\($0.name) \(show($0.meter.used))%" }).joined(separator: ", "))" + (r.week.resets.map { ", resets \(stamp($0, "EEE MMM d, h:mm a"))" } ?? "")) }
      else { let r = try codexReading(fresh: fresh); print("Codex  \(show(r.week.used))% of the week used" + (r.week.resets.map { ", resets \(stamp($0, "EEE MMM d, h:mm a"))" } ?? "")) }
    } catch { bad = true; print("\(p == "claude" ? "Claude" : "Codex ") can't read: \(explain(error, p))") } }
    return bad ? 3 : 0
  } catch { out(["verdict": "hold", "why": explain(error, o["--check"] ?? "codex") + ". Pause and tell the owner."]); return 3 }
}

/// Adding or changing a sprint from the command. The owner's words are kept with it, and the app tells the owner.
private func changeSprint(_ o: [String: String], _ given: [String], _ who: String?) throws {
  let raw = try readPolicy(), now = Date(), old = try o["--edit-sprint"].map { n -> Sprint in
    guard let k = taskKey(raw, n), let e = entries(raw, "exceptions")[k] else { throw Problem("there is no sprint called \"\(n)\". Run usage-check --sprints to see the names") }; return try sprint(k, e, 0) }
  guard let words = o["--approved"]?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { throw Problem("a sprint needs the owner's approval. Ask them, then add --approved with what they said") }
  var s = old ?? Sprint(name: "", start: now, end: now)
  s.name = (o["--rename"] ?? o["--add-sprint"]).map(simpleName) ?? s.name
  for g in given { let x = g.split(separator: "=", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    guard x.count == 2, providers.contains(x[0]) || modelFamilies(raw).contains(x[0]) else { throw Problem("use --limit NAME=NUMBER, where NAME is claude, codex or a model such as fable") }
    guard x[1] == "usual" || Double(x[1])?.isFinite == true else { throw Problem("\(x[0]) needs a number up to 100, or usual") }
    if providers.contains(x[0]) { s.limits[x[0]] = Double(x[1]) } else { s.models[x[0]] = Double(x[1]) } }
  guard !s.all.isEmpty else { throw Problem("give at least one limit, for example --limit claude=75") }
  if let u = o["--until"] ?? (old == nil ? "2d" : nil) { s.end = try endOf(u, now); if s.end.timeIntervalSince(s.start) > 7 * 86400 { s.start = max(s.start, now) } }
  guard s.end > now else { throw Problem("the sprint would be over already. Give a later --until") }
  if let a = o["--about"] { s.about = a.trimmingCharacters(in: .whitespacesAndNewlines) }
  s.approval = "\(words) (recorded by \(who ?? "the usage-check command") on \(stamp(now, "MMM d, yyyy 'at' h:mm a")))"; s.by = who ?? "usage-check"
  try saveSprint(s, old: old?.name) }
/// The Claude models that can have a limit: the known families, any Claude reports separately and any already limited.
func modelFamilies(_ raw: [String: Any]) -> Set<String> { Set(["opus", "sonnet", "haiku", "fable"] + (saved("claude", ClaudeReading.self)?.models.map(\.key) ?? []) + entries(raw, "model_limits").keys.map { $0.lowercased() }) }
func endOf(_ t: String, _ now: Date) throws -> Date { let s = t.trimmingCharacters(in: .whitespaces)
  if let g = groups("^([0-9]{1,3}) ?([dh])$", s.lowercased()).first, let n = Double(g[1]!) { return now.addingTimeInterval(n * (g[2] == "d" ? 86400 : 3600)) }
  if let d = try? moment(s, "") { return d }
  for f in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm"] { let x = DateFormatter(); x.locale = Locale(identifier: "en_US_POSIX"); x.dateFormat = f; x.isLenient = false; if let d = x.date(from: s) { return d } }
  throw Problem("--until needs 2d, 12h, or a date and time such as \"2030-01-09 17:00\"") }

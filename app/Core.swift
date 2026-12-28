import Foundation

// MARK: Places

private let environment = ProcessInfo.processInfo.environment
let home = environment["HOME"] ?? NSHomeDirectory()
/// A copy given its own folder is kept apart: it never alerts and never starts at login.
let separate = environment["QUARTERMASTER_HOME"] != nil
/// Your limits, dates and settings.
let folder = URL(fileURLWithPath: environment["QUARTERMASTER_HOME"] ?? home + "/Library/Application Support/Quartermaster")
let dataDir = folder.appendingPathComponent("data"), quiet = dataDir.appendingPathComponent("empty")

// MARK: Readings

struct Meter: Codable { var used: Double; var resets: Date?
  /// Whole percent left. Never shows 0 until the limit is really reached.
  var left: Int { used >= 100 ? 0 : max(1, Int((100 - used).rounded(.down))) } }

/// A separate weekly limit that Claude reports for one model.
struct ModelLimit: Codable { var name: String; var meter: Meter; var key: String { name.lowercased() } }
struct ClaudeReading: Codable { var at: Date; var week: Meter; var models: [ModelLimit] = []; var session: Meter?; var signInBy: Date?
  /// Whether Claude's extra usage, which costs money, is on. Nil when that can't be told. `extraAt` is when it was last told.
  var extra: Bool? = nil, extraAt: Date? = nil
  /// When Claude Code was asked. `at` is how old its figures are: it repeats its last ones, without saying so, when it can't get new ones.
  var asked: Date? = nil, otherAccount: Bool? = nil, account: String? = nil, undated: Bool? = nil
  var askedAt: Date { asked ?? at } }
struct CodexReading: Codable { var at: Date; var week: Meter; var short: Meter?; var resets: Int; var resetExpires: Date?; var credits: String?
  /// Codex spends these by itself once the allowance is used up.
  var hasCredits: Bool { (credits.flatMap(Double.init) ?? 0) > 0 } }
enum ReadError: Error { case signIn, spent, other(String) }

struct Output { var out = Data(); var err = Data(); var timedOut = false }

/// Runs one program with no shell. Stops when `done` is satisfied, the program ends or time runs out.
func run(_ path: String, _ args: [String], input: String? = nil, timeout: Double, cwd: URL, done: @escaping (Data) -> Bool = { _ in false }) throws -> Output {
  let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args; p.currentDirectoryURL = cwd
  // A short, explicit environment: subscription sign-in only, never an API key.
  p.environment = ["HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8", "TERM": "dumb",
                   "PATH": (toolDirs() + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")]
  let o = Pipe(), e = Pipe(), i = Pipe(); p.standardOutput = o; p.standardError = e; p.standardInput = input == nil ? FileHandle.nullDevice : i
  let lock = NSLock(); var r = Output(); var open = 2
  func pump(_ h: FileHandle, _ add: @escaping (Data) -> Void) {
    h.readabilityHandler = { f in let d = f.availableData; lock.lock(); if d.isEmpty { open -= 1; f.readabilityHandler = nil } else { add(d) }; lock.unlock() } }
  pump(o.fileHandleForReading) { r.out.append($0) }; pump(e.fileHandleForReading) { r.err.append($0) }
  try p.run()
  if let input { try? i.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
  let end = Date().addingTimeInterval(timeout); var exited: Date?
  while true {
    lock.lock(); let finished = done(r.out), closed = open == 0; lock.unlock()
    if finished { break }
    if !p.isRunning { exited = exited ?? Date(); if closed || Date().timeIntervalSince(exited!) > 1 { break } }
    if Date() > end { r.timedOut = true; break }
    usleep(40_000)
  }
  if p.isRunning { p.terminate(); let k = Date().addingTimeInterval(2); while p.isRunning && Date() < k { usleep(40_000) }; if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
  o.fileHandleForReading.readabilityHandler = nil; e.fileHandleForReading.readabilityHandler = nil
  lock.lock(); defer { lock.unlock() }; return r
}

func groups(_ pattern: String, _ s: String) -> [[String?]] {
  let re = try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines, .caseInsensitive]); let ns = s as NSString
  return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : ns.substring(with: m.range(at: $0)) } } }

/// "Dec 28 at 12am (America/Los_Angeles)" or "3:24pm (…)" -> the next such moment. A date in another year comes with it: "Jan 4, 2027 at 12am (…)".
func parseReset(_ s: String, now: Date) -> Date? {
  guard let g = groups(#"(?:([A-Z][a-z]{2}) (\d{1,2})(?:,? (\d{4}))?,? at )?(\d{1,2})(?::(\d{2}))?\s*(am|pm)(?: \(([^)]+)\))?"#, s).first, let h = Int(g[4]!) else { return nil }
  var c = Calendar(identifier: .gregorian); if let z = g[7], let tz = TimeZone(identifier: z) { c.timeZone = tz }
  var d = DateComponents(); d.hour = h % 12 + (g[6]!.lowercased() == "pm" ? 12 : 0); d.minute = Int(g[5] ?? "0")
  if let m = g[1], let i = ["jan","feb","mar","apr","may","jun","jul","aug","sep","oct","nov","dec"].firstIndex(of: m.lowercased()) { d.month = i + 1; d.day = Int(g[2]!)
    if let y = g[3] { d.year = Int(y); return c.date(from: d) } }
  return c.nextDate(after: now.addingTimeInterval(-3600), matching: d, matchingPolicy: .nextTime)
}

func parseClaude(json: Data, stderr: String, now: Date) throws -> ClaudeReading {
  guard let j = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else {
    if stderr.range(of: "log ?in|sign.?in|authenticat|expired", options: [.regularExpression, .caseInsensitive]) != nil { throw ReadError.signIn }
    throw ReadError.other("Claude Code gave no answer.") }
  // Checking must be free. If a check ever used a model, stop checking.
  if (j["total_cost_usd"] as? Double ?? 0) > 0 || !(j["modelUsage"] as? [String: Any] ?? [:]).isEmpty { throw ReadError.spent }
  if (j["num_turns"] as? Int ?? 0) > 0 { throw ReadError.other("This version of Claude Code could not report usage. Try updating it.") }
  let text = j["result"] as? String ?? ""
  func meter(_ name: String) -> Meter? {
    guard let g = groups("^\(name): (\\d+(?:\\.\\d+)?)% used(.*)$", text).first, let u = Double(g[1]!) else { return nil }
    let tail = g[2] ?? ""; return Meter(used: u, resets: tail.range(of: "resets ").flatMap { parseReset(String(tail[$0.upperBound...]), now: now) }) }
  guard let week = meter(#"Current week \(all models\)"#) else {
    if text.range(of: "log ?in|sign.?in|authenticat|expired", options: [.regularExpression, .caseInsensitive]) != nil { throw ReadError.signIn }
    throw ReadError.other("Claude Code's usage report was not in the expected form.") }
  let models = groups(#"^Current week \(([^)]+)\): \d"#, text).compactMap { g -> ModelLimit? in
    guard let raw = g[1], raw.lowercased() != "all models", let m = meter("Current week \\(\(NSRegularExpression.escapedPattern(for: raw))\\)") else { return nil }
    return ModelLimit(name: raw.replacingOccurrences(of: " only", with: ""), meter: m) }
  // The sign-in's earliest possible end, from Claude Code's own warning, shown only when it is near.
  var by: Date?
  if let g = groups(#"sign-in ends (?:between )?(\d{4})-(\d{2})-(\d{2})"#, stderr).first {
    by = Calendar.current.date(from: DateComponents(year: Int(g[1]!), month: Int(g[2]!), day: Int(g[3]!), hour: 23, minute: 59, second: 30))
  } else if let s = j["credential_expires_at"] as? String {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let last = f.date(from: s) ?? ISO8601DateFormatter().date(from: s), last.timeIntervalSince(now) < 7 * 86400 {
      // This field is the latest possible end. Claude Code's own warning says it can come three days sooner, so plan for that day.
      let soon = Calendar.current.startOfDay(for: last.addingTimeInterval(-3 * 86400)).addingTimeInterval(86400 - 30)
      by = soon > now ? soon : last } }
  return ClaudeReading(at: now, week: week, models: models, session: meter("Current session"), signInBy: by)
}

/// Claude Code keeps its latest usage report in its settings file. That says how old the figures are and whether extra usage is on. Only those parts are used.
/// Nil when there is no such report. `mine` is false when it is about another account.
func usageReport(_ file: Data) -> (at: Date, extra: Bool?, mine: Bool, account: String)? {
  guard let j = (try? JSONSerialization.jsonObject(with: file)) as? [String: Any], let c = j["cachedUsageUtilization"] as? [String: Any], let at = num(c["fetchedAtMs"]), (1e12..<Date().timeIntervalSince1970 * 1000 + 60000).contains(at),
        let who = c["accountUuid"] as? String, let me = (j["oauthAccount"] as? [String: Any])?["accountUuid"] as? String else { return nil }
  return (Date(timeIntervalSince1970: at / 1000), flag(((c["utilization"] as? [String: Any])?["extra_usage"] as? [String: Any])?["is_enabled"]), who == me, me) }
func usageReport() -> (at: Date, extra: Bool?, mine: Bool, account: String)? { (try? Data(contentsOf: URL(fileURLWithPath: home + "/.claude.json"))).flatMap(usageReport) }
/// Which Claude account is signed in now.
func claudeAccount() -> String? { (try? Data(contentsOf: URL(fileURLWithPath: home + "/.claude.json"))).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }.flatMap { ($0["oauthAccount"] as? [String: Any])?["accountUuid"] as? String } }
/// A reading this old or newer counts as new.
let freshAge = 300.0

/// What Codex's last answer said about credits and the short session, kept even when it left out the week.
var codexSeen: (at: Date, credits: String?, short: Meter?)?
private func creditsIn(_ l: [String: Any]) -> String? {
  (l["credits"] as? [String: Any]).flatMap { c in c["balance"].flatMap { $0 is NSNull ? nil : "\($0)" } ?? (flag(c["hasCredits"]) == true ? "unknown" : flag(c["hasCredits"]) == false ? "0" : nil) } }
func parseCodex(_ data: Data, now: Date) throws -> CodexReading {
  for line in data.split(separator: 10) {
    guard let m = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any], m["id"] as? Int == 2 else { continue }
    guard let r = m["result"] as? [String: Any], let l = r["rateLimits"] as? [String: Any] else { throw ReadError.other("Codex could not report usage. Open Codex and check you are signed in.") }
    var week: Meter?, short: Meter?
    for k in ["primary", "secondary"] { guard let w = l[k] as? [String: Any], let u = w["usedPercent"] as? Double else { continue }
      let x = Meter(used: u, resets: (w["resetsAt"] as? Double).map { Date(timeIntervalSince1970: $0) })
      if w["windowDurationMins"] as? Int == 10080 { week = x } else { short = x } }
    codexSeen = (now, creditsIn(l), short)
    guard let week else { throw ReadError.other("Codex gave no weekly figure.") }
    let rc = r["rateLimitResetCredits"] as? [String: Any]
    let live = (rc?["credits"] as? [[String: Any]] ?? []).filter { $0["status"] as? String == "available" }.compactMap { $0["expiresAt"] as? Double }.filter { $0 > now.timeIntervalSince1970 }
    return CodexReading(at: now, week: week, short: short, resets: rc?["availableCount"] as? Int ?? live.count, resetExpires: live.min().map { Date(timeIntervalSince1970: $0) },
                        credits: creditsIn(l))
  }
  throw ReadError.other("Codex gave no answer.")
}

/// Where to look for the claude and codex programs. The installer adds the folders it found them in.
func toolDirs() -> [String] { let extra = (try? String(contentsOf: dataDir.appendingPathComponent("tool-dirs.txt"), encoding: .utf8)) ?? ""
  return extra.split(separator: "\n").map(String.init) + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"] }
func tool(_ name: String) -> String? { toolDirs().map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) } }

/// The check names a model that does not exist: the report needs none, and a request that slipped through would fail unbilled.
func readClaude(cwd: URL) throws -> ClaudeReading {
  guard let t = tool("claude") else { throw ReadError.other("Claude Code was not found on this Mac.") }
  let r = try run(t, ["-p", "/usage", "--output-format", "json", "--no-session-persistence", "--strict-mcp-config", "--setting-sources", "", "--model", "usage-check-only"], timeout: 60, cwd: cwd)
  if r.timedOut { do { _ = try parseClaude(json: r.out, stderr: "", now: Date()) } catch ReadError.spent { throw ReadError.spent } catch {}; throw ReadError.other("Claude Code took too long to answer.") }
  let saved = usageReport(), at = saved.flatMap { $0.mine ? min($0.at, Date()) : nil }   // the figures are as old as the saved report
  var c = try parseClaude(json: r.out, stderr: String(decoding: r.err, as: UTF8.self), now: at ?? Date())
  c.asked = Date(); c.otherAccount = saved.map { !$0.mine }; c.account = claudeAccount(); c.undated = at == nil; if at != nil, let x = saved?.extra { c.extra = x; c.extraAt = at }
  return c
}
func readCodex(cwd: URL) throws -> CodexReading {
  guard let t = tool("codex") else { throw ReadError.other("Codex was not found on this Mac.") }
  let msg = [#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"quartermaster","version":"1"}}}"#, #"{"method":"initialized"}"#, #"{"id":2,"method":"account/rateLimits/read","params":{}}"#].joined(separator: "\n") + "\n"
  let r = try run(t, ["app-server"], input: msg, timeout: 20, cwd: cwd) { d in
    d.split(separator: 10, omittingEmptySubsequences: true).contains { ((try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any])?["id"] as? Int == 2 } }
  return try parseCodex(r.out, now: Date())
}

// MARK: Dates and alerts

struct DateFile: Codable { var id: String; var name: String; var nameOne: String? = nil; var count: Int? = nil; var canMark: Bool? = nil; var resetFor: String? = nil
  var due: Date; var action: String; var tip: String? = nil; var remind: [String]? = nil }

/// When to be reminded: "3d" is three days before, at the chosen hour; "0d" is the same day; "6h" is six hours before.
let remindCodes = ["7d", "5d", "3d", "2d", "1d", "0d", "12h", "6h", "3h", "1h"], earlyReminders = ["5d", "3d", "2d", "1d", "0d"]
func remindAt(_ code: String, due: Date, hour: Int) -> Date? { guard let n = Int(code.dropLast()) else { return nil }; let c = Calendar.current
  if code.hasSuffix("h") { return due.addingTimeInterval(Double(-n) * 3600) }
  guard let day = c.date(byAdding: .day, value: -n, to: due), let at = c.date(bySettingHour: hour, minute: 0, second: 0, of: day), at < due else { return nil }; return at }
func remindLabel(_ c: String) -> String { let n = c.dropLast(); return c == "0d" ? "Same day" : c.hasSuffix("d") ? "\(n) day\(n == "1" ? "" : "s")" : "\(n) hr" }

struct Item { var id: String; var key: String; var name: String; var due: Date; var note: String? = nil; var action: String; var tip: String? = nil; var canMark = false; var resetFor: String? = nil; var remaining = 1; var live = false
  var remind: [String] = []; var alerts: [(at: Date, id: String)] = []
  var own: Bool { id.hasPrefix("own-") }
  var verb: String { canMark || live ? "Expires" : "Ends" }
  func body(_ now: Date) -> String { let c = Calendar.current, n = c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: due)).day!
    if note != nil { return "Claude Code's sign-in may end \(n == 0 ? "today" : n == 1 ? "as soon as tomorrow" : "as soon as \(stamp(due, "EEE MMM d"))"). Sign in again to keep usage readings." }
    return "\(verb) \(n == 0 ? "today" : n == 1 ? "tomorrow" : "in \(n) days"), \(stamp(due, "EEE MMM d")) at \(stamp(due, "h:mm a"))." + (tip.map { " " + $0 } ?? "") } }

func loadDates(_ url: URL) throws -> [DateFile] { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return try d.decode([DateFile].self, from: Data(contentsOf: url)) }
func saveDates(_ l: [DateFile], _ url: URL) throws { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; try e.encode(l).write(to: url, options: .atomic) }

func buildItems(_ files: [DateFile], used: [String: Int], claude: ClaudeReading?, codex: CodexReading?, remind: [String: [String]] = [:], hour: Int = 10) -> [Item] {
  var out = files.compactMap { f -> Item? in
    let n = (f.count ?? 1) - (used[f.id] ?? 0); guard n > 0 else { return nil }
    return Item(id: f.id, key: f.id, name: n == 1 ? (f.nameOne ?? f.name) : f.name.replacingOccurrences(of: "{n}", with: "\(n)"), due: f.due, action: f.action, tip: f.tip,
                canMark: f.canMark ?? false, resetFor: f.resetFor, remaining: n, remind: f.remind ?? earlyReminders) }
  if let c = codex, c.resets > 0, let x = c.resetExpires {
    out.append(Item(id: "codex-reset-\(Int(x.timeIntervalSince1970))", key: "codex-reset", name: "Use Codex reset", due: x, action: "Use your free Codex reset.", tip: "Use it in Codex.", resetFor: "codex", remaining: c.resets, live: true, remind: earlyReminders)) }
  if let s = claude?.signInBy {
    out.append(Item(id: "claude-sign-in-\(stamp(s, "yyyy-MM-dd"))", key: "claude-sign-in", name: "Renew Claude sign-in", due: s, note: "by \(stamp(s, "EEE"))", action: "Sign in to Claude Code again so usage can still be read.", live: true, remind: ["1d", "0d"])) }
  for k in out.indices { let i = out[k]; let r = remind[i.key] ?? i.remind; out[k].remind = r
    out[k].alerts = r.compactMap { c in remindAt(c, due: i.due, hour: hour).map { (at: $0, id: "\(i.id)@\(Int(i.due.timeIntervalSince1970))@\(c)") } }.sorted { $0.at < $1.at } }
  return out.sorted { $0.due < $1.due }
}

struct Alert { var ids: [String]; var title: String; var body: String }

/// Alerts whose time has come and that were not shown yet, one per date. A Mac that slept gets them on waking.
func dueAlerts(_ items: [Item], now: Date, installed: Date, shown: Set<String>) -> [Alert] {
  items.compactMap { i in
    guard now.timeIntervalSince(i.due) < 3 * 86400 else { return nil }
    let late = i.alerts.filter { $0.at <= now && $0.at > installed && !shown.contains($0.id) }.map(\.id); guard !late.isEmpty else { return nil }
    if now < i.due { return Alert(ids: late, title: i.name, body: i.body(now)) }
    return Alert(ids: late, title: "Missed: \(i.name)", body: "This passed \(stamp(i.due, "EEE MMM d, h:mm a")), before the alert could be shown.") } }

func limitAdvice(_ kind: String, _ items: [Item], now: Date) -> String? {
  guard let i = items.first(where: { $0.resetFor == kind && $0.due > now }) else { return nil }
  return "You have \(i.remaining) reset\(i.remaining == 1 ? "" : "s") available." + (i.tip.map { " " + $0 } ?? "") }

/// One alert at 80% used and one at the limit, armed again once usage falls back.
func levelAlert(kind: String, label: String, meter: Meter, level: inout Int, items: [Item], now: Date) -> Alert? {
  let l = meter.used >= 100 ? 100 : meter.used >= 80 ? 80 : 0
  if meter.used < 75 { level = 0 }; guard l > level else { return nil }; level = l
  let back = meter.resets.map { " Resets \(stamp($0, "EEE MMM d, h:mm a"))." } ?? ""
  return l == 100 ? Alert(ids: [], title: "\(label) limit reached", body: (limitAdvice(kind, items, now: now) ?? "No reset is available.") + back)
                  : Alert(ids: [], title: "\(label): \(meter.left)% left", body: "You have used \(Int(meter.used))% this week." + back) }

// MARK: Text

func stamp(_ d: Date, _ f: String) -> String { let x = DateFormatter(); x.locale = Locale(identifier: "en_US_POSIX"); x.dateFormat = f; return x.string(from: d) }
func hourText(_ d: Date) -> String { Calendar.current.component(.minute, from: d) == 0 ? stamp(d, "EEE h a") : stamp(d, "EEE h:mm a") }
func countdown(_ t: Date, _ now: Date) -> String { let s = max(0, Int(t.timeIntervalSince(now))), d = s / 86400, h = s % 86400 / 3600, m = s % 3600 / 60
  return d >= 10 ? "\(d)d" : d > 0 ? "\(d)d \(h)h" : h > 0 ? "\(h)h \(m)m" : "\(m)m" }

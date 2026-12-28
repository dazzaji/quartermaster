import Foundation

/// Parts: "read", "alerts", "asleep". They share nothing, so they can run at the same time.
func selftest(_ part: String?) -> Bool {
  setenv("TZ", "America/Los_Angeles", 1); NSTimeZone.resetSystemTimeZone()   // the expected times below are Pacific
  var bad = 0; func t(_ n: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", n); if !ok { bad += 1 } }
  let iso = ISO8601DateFormatter(); func d(_ s: String) -> Date { iso.date(from: s + "-08:00")! }
  let now = d("2026-12-21T14:40:00")
  func cj(_ text: String, turns: Int = 0, cost: Double = 0) -> Data { try! JSONSerialization.data(withJSONObject: ["num_turns": turns, "total_cost_usd": cost, "result": text]) }
  let good = "Hi\n\nCurrent week (all models): 2% used · day 1 of 7 · resets Dec 28 at 12am (America/Los_Angeles)\nCurrent week (Fable): 3.5% used · resets Dec 28 at 12am (America/Los_Angeles)\n\nx"
  let c = try! parseClaude(json: cj(good), stderr: "Warning: this sign-in ends between 2026-12-24 and 2026-12-27 (…)", now: now)
  t("Claude percent left", c.week.left == 98 && c.models.map(\.name) == ["Fable"] && c.models[0].meter.left == 96); t("weekly reset time", c.week.resets == d("2026-12-28T00:00:00")); t("Sign-in date", c.signInBy.map { stamp($0, "MMM d") } == "Dec 24")
  func signIn(_ n: String) -> String? { let j = try! JSONSerialization.data(withJSONObject: ["result": good, "credential_expires_at": "2026-12-27T08:30:00.000Z"]); return (try! parseClaude(json: j, stderr: "", now: d(n))).signInBy.map { stamp($0, "MMM d HH:mm") } }
  t("Sign-in: early date first, then the last one", signIn("2026-12-15T10:00:00") == nil && signIn("2026-12-21T14:40:00") == "Dec 24 23:59" && signIn("2026-12-25T10:00:00") == "Dec 27 00:30")
  let two = "Current week (all models): 10% used\nCurrent week (Sonnet only): 20% used\nCurrent week (Opus): 30% used\nCurrent session: 5% used · resets 3:24pm (America/Los_Angeles)"
  let many = try! parseClaude(json: cj(two), stderr: "", now: now), plain = try! parseClaude(json: cj("Current week (all models): 10% used"), stderr: "", now: now)
  t("Any model limits Claude reports", many.models.map(\.name) == ["Sonnet", "Opus"] && many.models.map(\.meter.used) == [20, 30] && many.session?.used == 5 && plain.models.isEmpty)
  t("Reset across new year", parseReset("Jan 4 at 3:30pm (America/Los_Angeles)", now: d("2026-12-30T10:00:00")) == d("2027-01-04T15:30:00"))
  t("Reset with its year", parseReset("Jan 4, 2027 at 12am (America/Los_Angeles)", now: d("2026-12-28T00:12:00")) == d("2027-01-04T00:00:00"))
  t("Report with a year in it", (try? parseClaude(json: cj("Current week (all models): 0% used · resets Jan 4, 2027 at 12am (America/Los_Angeles)"), stderr: "", now: d("2026-12-28T00:12:00")))?.week.resets == d("2027-01-04T00:00:00"))
  func fails(_ data: Data, _ err: String = "") -> String { do { _ = try parseClaude(json: data, stderr: err, now: now); return "none" } catch ReadError.signIn { return "signIn" } catch ReadError.spent { return "spent" } catch { return "other" } }
  func ex(_ s: String) -> Bool? { usageReport(Data(s.utf8))?.extra }; let ms = now.timeIntervalSince1970 * 1000 - 60000
  func report(_ x: String) -> String { #"{"oauthAccount":{"accountUuid":"a"},"cachedUsageUtilization":{"fetchedAtMs":\#(ms),"accountUuid":"a","utilization":{"extra_usage":\#(x)}}}"# }
  t("Paid extra usage: on, off or not known", ex(report(#"{"is_enabled":true}"#)) == true && ex(report(#"{"is_enabled":false}"#)) == false && ex(report("null")) == nil && ex(report(#"{"is_enabled":0}"#)) == nil && ex("") == nil)
  t("Signed out", fails(cj("Not logged in · Please run /login")) == "signIn"); t("Changed report is refused", fails(cj("Something new")) == "other"); t("A paid check stops checks", fails(cj(good, cost: 0.01)) == "spent"); t("An unbilled request is only an error", fails(cj(good, turns: 1)) == "other"); t("Empty answer", fails(Data()) == "other")
  let h = { (x: Double) in now.addingTimeInterval(x * 3600) }, m40 = Meter(used: 40, resets: h(10))
  t("Expected pace: 2% at least, else half as fast again", climb([], at: now, used: 40) == 2 && climb([Point(at: h(-3), used: 40)], at: now, used: 40) == 2 && climb([Point(at: h(-3), used: 28)], at: now, used: 40) == 6 && climb([Point(at: h(-0.2), used: 36)], at: now, used: 40) == 6 && climb([Point(at: h(-2), used: 90), Point(at: h(-1), used: 0)], at: now, used: 4) == 3 && climb([Point(at: h(-3), used: 90), Point(at: h(-2), used: 0)], at: now, used: 20) == 10 && climb([Point(at: h(-3), used: 20)], at: now, used: 20, resets: h(-2).addingTimeInterval(7 * 86400)) == 10)
  t("An estimate grows, and starts again after the reset", later(m40, at: now, now: h(3), hourly: 2).used == 46 && later(m40, at: now, now: h(12), hourly: 2).used == 4 && later(m40, at: now, now: h(12), hourly: 2).resets == h(178) && later(m40, at: now, now: h(9), hourly: 50).used == 100)
  t("99.6% used is not 0 left", Meter(used: 99.6).left == 1 && Meter(used: 100).left == 0)
  let exp = d("2026-12-25T21:30:00").timeIntervalSince1970
  let line = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":35,"windowDurationMins":10080,"resetsAt":1798300000},"secondary":null},"rateLimitResetCredits":{"availableCount":1,"credits":[{"status":"available","expiresAt":\#(exp)}]}}}"#
  let x = try! parseCodex(Data(("{\"id\":1,\"result\":{}}\n" + line + "\n").utf8), now: now); t("Codex reading", x.week.left == 65 && x.resets == 1 && x.resetExpires == d("2026-12-25T21:30:00"))
  let files = try! loadDates(URL(fileURLWithPath: ProcessInfo.processInfo.environment["TEST_DATES"]!))
  func items(_ used: [String: Int] = [:]) -> [Item] { buildItems(files, used: used, claude: c, codex: x) }
  t("Dates in order", items().map(\.name) == ["Use weekly reset", "Renew Claude sign-in", "Use Codex reset", "Double usage ends", "Bonus credit ends", "Use 3 model resets"])
  t("Weekdays", files.map { stamp($0.due, "EEE MMM d HH:mm") } == ["Thu Dec 24 23:59", "Sun Jan 3 16:00", "Fri Jan 8 23:59", "Mon Mar 8 23:59"])
  t("Marking a model reset", items(["model-resets": 2]).last!.name == "Use 1 model reset" && !items(["model-resets": 3]).contains { $0.id == "model-resets" })
  // Walk every minute from install to the last date, as the widget does, and list each alert.
  func walk(_ used: [String: Int], asleep: ClosedRange<Date>? = nil) -> [String] { var shown = Set<String>(), out: [String] = []; var n = now
    let list = items(used), end = d("2027-03-13T00:00:00")
    while n < end { if asleep?.contains(n) != true { for a in dueAlerts(list, now: n, installed: now, shown: shown) { shown.formUnion(a.ids); out.append(stamp(n, "MMM d HH:mm") + " " + a.title) } }; n += 60 }; return out }
  if part == nil || part == "alerts" { let all = walk([:]); print(all.map { "       " + $0 }.joined(separator: "\n"))
  t("Every planned alert, once", all.count == 14 && Set(all).count == 14)
  for w in ["Dec 22 10:00 Use weekly", "Dec 23 10:00 Use weekly", "Dec 24 10:00 Use weekly", "Dec 22 10:00 Use Codex", "Dec 23 10:00 Use Codex", "Dec 24 10:00 Use Codex", "Dec 25 10:00 Use Codex", "Dec 23 10:00 Renew", "Dec 24 10:00 Renew", "Jan 2 10:00 Double", "Jan 3 10:00 Double", "Jan 7 10:00 Bonus credit", "Mar 1 10:00 Use 3", "Mar 7 10:00 Use 3"] { t(w, all.contains { $0.hasPrefix(w) }) }
  t("Marked used stops alerts", !walk(["weekly-reset": 1]).contains { $0.contains("weekly reset") }) }
  if part == nil || part == "asleep" {
  t("Asleep over two reminders: one alert on waking", walk([:], asleep: d("2026-12-22T09:00:00")...d("2026-12-23T11:00:00")).filter { $0.contains("weekly reset") } == ["Dec 23 11:01 Use weekly reset", "Dec 24 10:00 Use weekly reset"])
  t("Asleep past the deadline: told it passed", walk([:], asleep: d("2026-12-24T09:00:00")...d("2026-12-25T08:00:00")).contains("Dec 25 08:01 Missed: Use weekly reset"))
  }
  if part == nil || part == "read" {
  let mine = buildItems(files, used: [:], claude: c, codex: x, remind: ["weekly-reset": ["2d", "6h"], "codex-reset": []], hour: 18)
  func times(_ k: String) -> [String] { mine.first { $0.key == k }!.alerts.map { stamp($0.at, "MMM d HH:mm") } }
  t("Your own choices replace the usual ones", times("weekly-reset") == ["Dec 22 18:00", "Dec 24 17:59"] && times("codex-reset").isEmpty)
  t("No same-day reminder after the deadline", times("promo") == ["Jan 2 18:00"])
  t("Wording", items()[0].body(d("2026-12-22T10:00:00")) == "Expires in 2 days, Thu Dec 24 at 11:59 PM. Use it in Settings." && items()[1].body(d("2026-12-23T10:00:00")).contains("as soon as tomorrow") && items()[3].body(d("2027-01-03T10:00:00")) == "Ends today, Sun Jan 3 at 4:00 PM.")
  let old = #"{"shown":["a"],"welcomed":true,"signInAlerted":false,"levels":{"claude":80},"claudeStopped":false,"installed":800000000.5,"expanded":true,"used":{"model-resets":1}}"#
  t("Settings saved by the earlier version still load", (try? JSONDecoder().decode(Saved.self, from: Data(old.utf8))).map { $0.welcomed && $0.shown == ["a"] && $0.used["model-resets"] == 1 && $0.remind == nil } == true)
var l = 0; func lv(_ u: Double) -> String? { levelAlert(kind: "fable", label: "Fable", meter: Meter(used: u), level: &l, items: items(), now: now).map { $0.title + " / " + $0.body } }
  t("Usage alerts at 80 and 100, once each", lv(50) == nil && lv(81) != nil && lv(85) == nil && lv(100)?.contains("3 resets available") == true && lv(100) == nil && lv(2) == nil && lv(80) != nil) }
  if part == nil || part == "read" {
  let x = d("2026-12-26T15:24:00"); func day(_ s: String) -> Int? { dayIndex(x, now: d(s)) }
  t("Each day starts at the hour of the reset", day("2026-12-19T15:24:00") == 0 && day("2026-12-20T15:23:00") == 0 && day("2026-12-20T15:24:00") == 1 && day("2026-12-26T15:23:00") == 6)
  t("No day once the week is over or unknown", day("2026-12-26T15:24:00") == nil && dayIndex(nil, now: now) == nil)
  let spring = ISO8601DateFormatter().date(from: "2027-03-15T00:00:00-07:00")!; t("Days start at midnight through a clock change", dayStarts(spring).allSatisfy { stamp($0, "HH:mm") == "00:00" })
  t("Every big day only rises", (0..<7).allSatisfy { bigDay($0) == bigDay($0).sorted() && bigDay($0).last == 95 }) }
  if part == nil || part == "budget" {
  func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
  let r = d("2026-12-28T00:00:00"), starts = dayStarts(r); func at(_ day: Int, _ h: Double) -> Date { starts[day].addingTimeInterval(h * 3600) }
  func b(_ l: [(Date, Double)], _ used: Double, _ now: Date, _ set: [Int: Double] = [:]) -> Budget { makeBudget(l.map { Point(at: $0.0, used: $0.1) }, used: used, reset: r, set: set, now: now) }
  // The example from the feedback: 10% used on the first day, six days left.
  let first = [(at(0, 8), 4.0), (at(0, 20), 10.0), (at(1, 1), 10.0)], even = b(first, 10, at(1, 7)), more = b(first, 10, at(1, 7), [4: 20])
  t("90% over six days is 15% each", even.day == 1 && (1..<7).allSatisfy { near(even.days[$0], 15) } && even.past == [10]); t("20% on one day leaves 14% each", near(more.days[4], 20) && [1, 2, 3, 5, 6].allSatisfy { near(more.days[$0], 14) } && near(more.spare, 0))
  t("said in a sentence", tradeOff(even, more, day: 4, name: "Friday") == "Friday gets 20%, 5% more. The other 5 days go from 15% to 14% each.")
  let mid = b(first, 16, at(1, 12)); t("part of a day counts against today only", near(mid.today, 6) && near(mid.days[1], 15) && near(mid.days[6], 15) && near(mid.stop, 25))
  let over = b(first, 35, at(1, 19)); t("going over takes from the days after", near(over.days[1], 15) && near(over.days[2], 13) && near(over.days[6], 13)); let under = b(first + [(at(1, 7), 12), (at(1, 18), 14)], 14, at(2, 5)); t("using less gives them more", near(under.days[2], 86 / 5) && under.past == [10, 4])
  let two = b(first, 10, at(1, 7), [4: 20, 5: 30]); t("days you set keep their number", near(two.days[4], 20) && near(two.days[5], 30) && near(two.days[1], 10)); t("a day can't take from days you set", two.highest(4) == 60 && more.highest(5) == 70 && even.highest(1) == 90)
  let short = b(first, 80, at(1, 19), [4: 20, 5: 20]); t("until there isn't enough", near(short.days[4], 10) && near(short.days[5], 10) && near(short.days[6], 0)); t("today can't go below what it has used", mid.lowest(1) == 6 && mid.lowest(2) == 0)
  let all = b(first, 10, at(1, 7), [1: 10, 2: 10, 3: 10, 4: 10, 5: 10, 6: 10]); t("what no day has is told", near(all.spare, 30)); t("the last day gets the rest", near(b([(at(6, -3), 70), (at(6, 2), 72)], 75, at(6, 9)).days[6], 30))
  let late = b([], 56, at(4, 6)); t("starting midweek doesn't blame today", near(late.today, 0) && late.past == [nil, nil, nil, nil] && late.since == at(4, 6) && near(late.days[4], 44 / 3)); let slept = b(first + [(at(3, 10), 40)], 43, at(3, 12)); t("nor does a long gap", near(slept.today, 3) && slept.past == [10, nil, nil] && slept.since == at(3, 10))
  let reset = b(first + [(at(1, 6), 60), (at(1, 9), 0)], 5, at(1, 12)); t("a full reset starts again", near(reset.base, 0) && near(reset.today, 5) && near(reset.days[1], 100 / 6)); t("no reset time: the strictest day", near(makeBudget([], used: 5, reset: nil, set: [:], now: now).stop, 100 / 7))
  let spring = ISO8601DateFormatter().date(from: "2027-03-15T00:00:00-07:00")!; t("a clock change keeps seven days", makeBudget([], used: 10, reset: spring, set: [:], now: spring.addingTimeInterval(-3600)).day == 6)
  // Always adds up to what is left, whatever is chosen.
  var g = SystemRandomNumberGenerator(), sum = true, range = true
  for _ in 0..<20000 { let day = Int.random(in: 0..<7, using: &g), spent = Double.random(in: 0...60, using: &g), pool = Double.random(in: spent...100, using: &g); var set: [Int: Double] = [:]; for k in day..<7 where Bool.random(using: &g) { set[k] = Double(Int.random(in: 0...100, using: &g)) }
    let s = share(pool, spent: spent, day: day, set: set), later = s.days[(day + 1)...].reduce(0, +); if !near(max(spent, s.days[day]) + later + s.spare, pool) { sum = false }; if s.days.contains(where: { $0 < -0.001 || $0 > 100.001 }) || s.spare < -0.001 { range = false } }
  t("20,000 made-up weeks always add up", sum); t("and no day is below zero", range)
  func p(_ l: [(Double, Double)], _ used: Double) -> Pace? { pace(l.map { Point(at: now.addingTimeInterval(-$0.0 * 60), used: $0.1) }, used: used, now: now) }
  t("the last hour", p([(180, 20), (20, 20)], 24).map { near($0.used, 4) && $0.minutes == 60 && $0.fast } == true); t("a quiet hour", p([(300, 20), (10, 20)], 20)?.text == "Nothing used in the last hour"); t("a slow hour isn't fast", p([(65, 20), (30, 21)], 22)?.fast == false); t("too soon to say", p([(5, 20)], 24) == nil && p([], 24) == nil); t("since readings began", p([(20, 20)], 23)?.text == "3% used in the last 20 min"); t("asleep for hours isn't the last hour", p([(600, 5), (4, 40)], 41) == nil); t("after a full reset", p([(65, 80), (30, 0)], 3)?.used == 3)
  }
  print(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return bad == 0
}

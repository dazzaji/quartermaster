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
  func fails(_ data: Data, _ err: String = "") -> String { do { _ = try parseClaude(json: data, stderr: err, now: now); return "none" } catch ReadError.signIn { return "signIn" } catch ReadError.spent { return "spent" } catch { return "other" } }
  t("Signed out", fails(cj("Not logged in · Please run /login")) == "signIn"); t("Changed report is refused", fails(cj("Something new")) == "other"); t("A paid check stops checks", fails(cj(good, cost: 0.01)) == "spent"); t("An unbilled request is only an error", fails(cj(good, turns: 1)) == "other"); t("Empty answer", fails(Data()) == "other")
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
  print(bad == 0 ? "ALL PASSED" : "\(bad) FAILED"); return bad == 0
}

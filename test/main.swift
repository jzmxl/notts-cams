import Foundation

func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failed = true } }
nonisolated(unsafe) var failed = false

let here = URL(fileURLWithPath: CommandLine.arguments[1])
let cams = try Council.cameras(from: Data(contentsOf: here.appending(path: "../ios/Shared/cameras.json")))
check(cams.count == 342, "342 cameras read")
let byID = Dictionary(uniqueKeysWithValues: cams.map { ($0.id, $0) })
check(byID["3"]!.title == "BBC Island" && byID["3"]!.roads == "London Rd / Canal St / Lower Parliament St", "nickname and roads split")
check(byID["265"]!.name == "GAR (Burton Road, Colliery Way)", "stray quotes removed: \(byID["265"]!.name)")
check(byID["168"]!.title == "Watermill" && byID["168"]!.roads == "Kingsmill Road / Coxmoor Road", "bracketed nickname: \(byID["168"]!.name)")
check(byID["20"]!.area == "Wilford" && byID["17"]!.area == "Dunkirk", "areas")
check(byID["23"]!.title == "Radcliffe Rd / Lady Bay Bridge", "spaces tidied")
check(cams.filter { $0.matches("mansfield road haydn") }.contains { $0.id == "295" }, "search finds Mansfield Road / Haydn Road")
check(cams.filter { $0.matches("bbc island") }.map(\.id) == ["3"], "search finds BBC Island")
check(cams.filter { $0.matches("radford rd") }.contains { $0.id == "19" }, "Rd finds Road")

let routes = try JSONDecoder().decode([String: [[Double]]].self, from: Data(contentsOf: here.appending(path: "routes.json")))
func line(_ n: String) -> [Spot] { routes[n]!.map { Spot(lat: $0[0], lon: $0[1]) } }
func ids(_ n: String) -> [String] { Route.passed(cams, on: line(n)).map(\.camera.id) }

let clifton = ids("Theatre Sq-QMC-Clifton")
check(clifton == ["8", "347", "9", "348", "10", "193", "122", "86", "194", "63", "195", "216", "17", "27", "231", "217", "20", "302", "33", "253", "95"], "city to Clifton, in driving order")
check(ids("Radford-Arnold") == ["62", "240", "56", "41", "295", "14", "18", "303"], "Radford to Arnold")
let back = Route.passed(cams, on: line("Radford-Arnold").reversed()).map(\.camera.id)
check(back == ids("Radford-Arnold").reversed(), "the way back is the other way round")
let legs = Route.perLeg(cams, legs: [line("Radford-Arnold"), line("Radford-Arnold").reversed()])
check(legs[0].count == 8 && legs[1].isEmpty, "a camera passed twice shows once")
check(Route.passed(cams, on: []).isEmpty, "no line, no cameras")
check(Route.numbers(in: ["A6200 and A52", "Take the A453 to M1", "B682"]) == ["A6200", "A52", "A453", "M1", "B682"], "road numbers")
check(Blank.isBlank(grey: [229, 230, 231]) && !Blank.isBlank(grey: [20, 90, 200]), "blank pictures spotted")

func file(_ n: String) -> Data { try! Data(contentsOf: here.appending(path: n)) }
check(cams[0].picture(at: Date(timeIntervalSince1970: 9)).absoluteString == "https://data.nottinghamtravelwise.org.uk/images\(cams[0].id).jpg?t=9", "Nottinghamshire picture address")
check(Derbyshire.cameras.count == 8 && Derbyshire.cameras[3].picture().absoluteString.contains("/originals/38_cam1.jpg"), "Derbyshire cameras")
let highways = try TrafficCamerasUK.cameras(from: file("highways-cameras.json"))
check(highways.map(\.id) == ["n63918", "n57039"] && highways[0].name == "M1 J25 to J24A" && highways[1].name == "A453 A52 to M1/A50", "National Highways cameras: \(highways.map(\.name))")
check(highways[0].picture().absoluteString.contains("/images/63918.jpg"), "National Highways picture address")

let works = try TrafficCamerasUK.incidents(from: file("highways-incidents.json"))
check(works.map(\.kind) == [.roadworks, .closed] && !works[1].detail.contains("From") && works[1].ends != nil, "National Highways incidents: \(works.map(\.detail))")
let local = try TomTom.incidents(from: file("tomtom.json"))
check(local.map(\.kind) == [.roadworks, .accident, .roadworks], "TomTom incidents, without plain queues")
let met = Route.met(local, on: line("Theatre Sq-QMC-Clifton"))
check(met.map(\.incident.id) == ["t on-route", "t crash"], "works on the route are met in order, and works on a road it crosses are not: \(met.map(\.incident.id))")
check(Incident.summary(met.map(\.incident)) == "1 accident, 1 roadworks", "summary: \(Incident.summary(met.map(\.incident)))")
let asked = TomTom.incidents(around: line("Radford-Arnold"), key: "K")!.absoluteString
check(asked.contains("bbox=-1.17") && asked.contains("iconCategory"), "TomTom request")
check(Route.samples(line("Beeston-Mansfield"), every: 12_000, most: 6).count == 3, "area samples")

let a = Box(x: 0.1, y: 0.1, w: 0.1, h: 0.1), b = Box(x: 0.105, y: 0.1, w: 0.1, h: 0.1), c = Box(x: 0.6, y: 0.5, w: 0.1, h: 0.1)
check(Learned.count([(a, 0.9), (b, 0.5), (c, 0.8)], parked: []) == 2, "one vehicle found twice counts once")
check(Learned.count([(a, 0.9), (c, 0.8)], parked: [b]) == 1, "parked cars do not count")
check(Learned.rate(3, usual: 3, motorway: false) == .quiet && Learned.rate(6, usual: 3, motorway: false) == .steady && Learned.rate(10, usual: 3, motorway: false) == .busy, "ratings")
check(Learned.rate(10, usual: 9, motorway: false) == .steady && Learned.rate(13, usual: 0, motorway: true) == .steady, "wide views and motorways need more")
check(Learned.rate(0, usual: 3, motorway: false, dark: true) == nil && Learned.rate(7, usual: 3, motorway: false, dark: true) == .busy, "a low count in the dark is not called quiet")
let when = ISO8601DateFormatter()
for (t, down) in [("2026-12-30T16:00:00Z", false), ("2026-12-30T16:25:00Z", true), ("2026-12-30T07:45:00Z", true), ("2026-12-30T08:20:00Z", false),
                  ("2026-06-21T20:30:00Z", false), ("2026-06-21T21:30:00Z", true), ("2026-06-21T04:00:00Z", false), ("2027-03-20T18:00:00Z", false), ("2027-03-20T18:45:00Z", true)] {
    check(Sun.down(when.date(from: t)!) == down, "sun at \(t)")
}
check(Trend([8, 7, 4, 11, 15]) == .busier && Trend([12, 11, 4, 3]) == .clearing && Trend([5, 4, 5, 6]) == .same && Trend([1, 9]) == nil, "trend")

let areas = Dictionary(grouping: cams, by: \.area).mapValues(\.count).sorted { $0.value > $1.value }
print(areas.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
for id in ["47", "83", "70", "224", "119", "55", "104", "299", "131", "327", "265", "254"] { print(id, byID[id]!.name, "→", byID[id]!.area) }
let start = Date(); for _ in 0..<20 { _ = Route.passed(cams, on: line("Beeston-Mansfield")) }; print("ms per 31 km route:", Int(Date().timeIntervalSince(start) * 50))
exit(failed ? 1 : 0)

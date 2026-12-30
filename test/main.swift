import Foundation

func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failed = true } }
nonisolated(unsafe) var failed = false

let here = URL(fileURLWithPath: CommandLine.arguments[1])
let cams = try Council.cameras(from: Data(contentsOf: here.appending(path: "../ios/Sources/cameras.json")))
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

let areas = Dictionary(grouping: cams, by: \.area).mapValues(\.count).sorted { $0.value > $1.value }
print(areas.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
for id in ["47", "83", "70", "224", "119", "55", "104", "299", "131", "327", "265", "254"] { print(id, byID[id]!.name, "→", byID[id]!.area) }
let start = Date(); for _ in 0..<20 { _ = Route.passed(cams, on: line("Beeston-Mansfield")) }; print("ms per 31 km route:", Int(Date().timeIntervalSince(start) * 50))
exit(failed ? 1 : 0)

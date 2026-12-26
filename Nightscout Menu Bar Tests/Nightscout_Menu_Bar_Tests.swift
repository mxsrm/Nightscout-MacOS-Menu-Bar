//
//  Nightscout_Menu_Bar_Tests.swift
//  Nightscout Menu Bar Tests
//
//  Created by adam.d on 6/2/2023.
//

import XCTest
@testable import Nightscout_Menu_Bar

@MainActor
final class Nightscout_Menu_Bar_Tests: XCTestCase {

    func testExample() throws {
/*
 
 Function that emulates the Nightscout rounding, used to generate expected mmol results given a mg value of 50-449
 
 let consts = {}
 consts.MMOL_TO_MGDL = "18.01559"
 const vals = [50,51,52,53,54,55,56,57,58,59,60,61,62,63,64,65,66,67,68,69,70,71,72,73,74,75,76,77,78,79,80,81,82,83,84,85,86,87,88,89,90,91,92,93,94,95,96,97,98,99,100,101,102,103,104,105,106,107,108,109,110,111,112,113,114,115,116,117,118,119,120,121,122,123,124,125,126,127,128,129,130,131,132,133,134,135,136,137,138,139,140,141,142,143,144,145,146,147,148,149,150,151,152,153,154,155,156,157,158,159,160,161,162,163,164,165,166,167,168,169,170,171,172,173,174,175,176,177,178,179,180,181,182,183,184,185,186,187,188,189,190,191,192,193,194,195,196,197,198,199,200,201,202,203,204,205,206,207,208,209,210,211,212,213,214,215,216,217,218,219,220,221,222,223,224,225,226,227,228,229,230,231,232,233,234,235,236,237,238,239,240,241,242,243,244,245,246,247,248,249,250,251,252,253,254,255,256,257,258,259,260,261,262,263,264,265,266,267,268,269,270,271,272,273,274,275,276,277,278,279,280,281,282,283,284,285,286,287,288,289,290,291,292,293,294,295,296,297,298,299,300,301,302,303,304,305,306,307,308,309,310,311,312,313,314,315,316,317,318,319,320,321,322,323,324,325,326,327,328,329,330,331,332,333,334,335,336,337,338,339,340,341,342,343,344,345,346,347,348,349,350,351,352,353,354,355,356,357,358,359,360,361,362,363,364,365,366,367,368,369,370,371,372,373,374,375,376,377,378,379,380,381,382,383,384,385,386,387,388,389,390,391,392,393,394,395,396,397,398,399,400,401,402,403,404,405,406,407,408,409,410,411,412,413,414,415,416,417,418,419,420,421,422,423,424,425,426,427,428,429,430,431,432,433,434,435,436,437,438,439,440,441,442,443,444,445,446,447,448,449]

 function mgdlToMMOL(mgdl) {
   return (Math.round((mgdl / consts.MMOL_TO_MGDL) * 10) / 10).toFixed(1);
 }
 let convVals = [];

 vals.forEach((val)=>{convVals.push(mgdlToMMOL(val))})

 console.table(convVals)


 
 */
        
        for keyValue in tableConvVals {
            let mg:Int = keyValue.key;
            let expectedResult:Double = keyValue.value
            
            
            let n = helpers().convertbgMgToMmol(bgMg: mg);
            print(n);
            print(String(expectedResult));
            XCTAssertEqual(n, expectedResult);
        }
    }

        func testParseEntriesSupportsJSONEntries() throws {
                let now = Date()
                let entryDate = now.addingTimeInterval(-300)
                let payload = """
                [
                    {
                        \"sgv\": 76,
                        \"date\": \(Int(entryDate.timeIntervalSince1970 * 1000)),
                        \"dateString\": \"\(ISO8601DateFormatter().string(from: entryDate))\",
                        \"direction\": \"Flat\"
                    }
                ]
                """.data(using: .utf8)!

                let entries = parseEntries(from: payload, now: now)

                XCTAssertEqual(entries.count, 1)
                XCTAssertEqual(entries[0].bgMg, 76)
                XCTAssertEqual(entries[0].direction, "Flat")
        }

        func testParseEntriesSupportsTabDelimitedEntries() throws {
                let now = Date()
                let entryMilliseconds = now.addingTimeInterval(-300).timeIntervalSince1970 * 1000
                let payload = "\"2026-05-09T00:52:35.000Z\"\t\(entryMilliseconds)\t208\t\"Flat\"\t\"Dexcom G7\"".data(using: .utf8)!

                let entries = parseEntries(from: payload, now: now)

                XCTAssertEqual(entries.count, 1)
                XCTAssertEqual(entries[0].bgMg, 208)
                XCTAssertEqual(entries[0].direction, "Flat")
        }

    func testParseEntriesSkipsMalformedRawEntries() {
        let now = Date()
        let milliseconds = now.timeIntervalSince1970 * 1000
        let payload = "\"\"\t\t120\t\"Flat\"\n\"\"\t\(milliseconds)\tNaN\t\"Flat\"\n\"\"\t\(milliseconds)\t110\t\"Flat\""

        XCTAssertEqual(parseEntries(from: Data(payload.utf8), now: now).map(\.bgMg), [110])
    }

    func testParseEntriesSupportsFractionalDateStrings() {
        let now = Date(timeIntervalSince1970: 1703019061) // 2023-12-19T20:51:01Z
        let payload = #"[{"sgv": 160, "dateString": "2023-12-19T20:51:01.000Z"}]"#

        XCTAssertEqual(parseEntries(from: Data(payload.utf8), now: now).first?.time, now)
    }

    func testPumpDataIndicator() {
        let expected = ["": "", "30m ago": "", "31m ago": "⚠", "59m ago": "⚠", "1h ago": "☇", "2d ago": "☇",
                        "vor 5m": "", "vor 35m": "⚠", "vor 2h": "☇", "il y a 45 min": "⚠", "3u geleden": "☇", "in the future": ""]
        for (pumpAgo, indicator) in expected {
            XCTAssertEqual(pumpDataIndicator(pumpAgo: pumpAgo), indicator, pumpAgo)
        }
    }

    func testDisplayValue() {
        XCTAssertEqual(displayValue(["display": "1.35"]), "1.35")
        XCTAssertEqual(displayValue(["display": 2]), "2")
        XCTAssertEqual(displayValue(["display": -0.001]), "0")
        let cob = try? JSONSerialization.jsonObject(with: Data(#"{"display": 91.1}"#.utf8)) // parses as 91.09999999999999
        XCTAssertEqual(displayValue(cob), "91.1")
        XCTAssertEqual(displayValue(nil), "")
    }

    func testParseEntriesSkipsUnusableReadings() {
        let now = Date()
        func entry(_ minutesAgo: Double, _ sgv: String) -> String {
            "{\"sgv\": \(sgv), \"date\": \(now.addingTimeInterval(-minutesAgo * 60).timeIntervalSince1970 * 1000)}"
        }
        // far future, sensor error, wrong type; then a slightly fast clock and a number sent as text
        let payload = "[" + [entry(-120, "300"), entry(1, "5"), entry(2, "{}"), entry(-2, "120"), entry(5, "\"110\"")].joined(separator: ",") + "]"

        XCTAssertEqual(parseEntries(from: Data(payload.utf8), now: now).map(\.bgMg), [120, 110])
    }

    func testReadingText() {
        func text(_ bgMg: Int) -> String {
            bgValueFormattedHistory(entry: Entry(time: Date(), bgMg: bgMg, bgMmol: 5, direction: "Flat"))
        }
        XCTAssertEqual([39, 40, 401].map(text), ["LOW →", "40 →", "HIGH →"])
        XCTAssertEqual(bgMinsAgo(entry: Entry(time: Date().addingTimeInterval(120), bgMg: 100, bgMmol: 5, direction: "")), "0")
    }

    func testDifferenceNeedsRecentComparableReading() {
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "displayShowBGDifference")
        defer { defaults.removeObject(forKey: "displayShowBGDifference") }
        func text(_ readings: [(minutesAgo: Double, sgv: Int)]) -> String {
            let rows = readings.map { "{\"sgv\": \($0.sgv), \"date\": \((Date().timeIntervalSince1970 - $0.minutesAgo * 60) * 1000)}" }
            let data = Data("[\(rows.joined(separator: ","))]".utf8)
            populateEntries(from: data)
            return bgValueFormatted(entry: parseEntries(from: data)[0])
        }
        XCTAssertEqual(text([(0, 120), (5, 110)]), "120 10")
        XCTAssertEqual(text([(0, 180), (50, 100)]), "180")
        XCTAssertEqual(text([(0, 401), (5, 380)]), "HIGH")
    }

    func testDisplayAgesWithoutNetwork() {
        defer {
            populateEntries(from: Data())
            (lastRefresh, refreshError, lastLoopRefresh) = (nil, nil, nil)
        }
        func text(readingAge: Double, refreshAge: Double, error: String? = nil) -> String {
            let date = (Date().timeIntervalSince1970 - readingAge * 60) * 1000
            populateEntries(from: Data("[{\"sgv\": 120, \"date\": \(date)}]".utf8))
            lastRefresh = Date().addingTimeInterval(-refreshAge * 60)
            refreshError = error
            return displayStatus().message
        }
        XCTAssertEqual(text(readingAge: 4, refreshAge: 1), "120")
        XCTAssertEqual(text(readingAge: 8, refreshAge: 5), "120!") // woke up, no response yet
        XCTAssertEqual(text(readingAge: 4, refreshAge: 1, error: "offline"), "120!")
        XCTAssertEqual(text(readingAge: 20, refreshAge: 17), "???")

        parseExtraInfo(properties: ["iob": ["display": "1.5"], "pump": ["data": ["clock": ["display": "1h ago"]]]])
        UserDefaults.standard.set(true, forKey: "showLoopData")
        defer { UserDefaults.standard.removeObject(forKey: "showLoopData") }
        XCTAssertEqual(text(readingAge: 4, refreshAge: 1), "☇ 120")
        parseExtraInfo(properties: ["pump": ["data": ["clock": NSNull()]]]) // no pump in use
        XCTAssertEqual(displayStatus().message, "120")
        parseExtraInfo(properties: ["pump": ["pump": [:], "data": ["clock": NSNull()]]]) // pump unread for over an hour
        XCTAssertEqual(displayStatus().message, "☇ 120")
        lastLoopRefresh = Date().addingTimeInterval(-300)
        refreshDisplay()
        XCTAssertEqual(displayStatus().message, "120") // old pump data is cleared
    }

}

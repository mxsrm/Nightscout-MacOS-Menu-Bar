//
//  NightscoutMenuBar.swift
//  NightscoutMenuBar
//
//  Created by adam.d on 27/6/2022.
//

import SwiftUI
import Foundation
import Cocoa
import Combine
import Charts
import AppKit

private let store = EntriesStore()
let nsmodel = NightscoutModel()
private let otherinfo = OtherInfoModel()
private let urlSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData // never show a cached reading as current
    configuration.timeoutIntervalForResource = 30 // fail before the next 60 s refresh replaces the request
    return URLSession(configuration: configuration)
}()
private var refreshTask: Task<Void, Never>?
var dockIconManager = DockIconManager.shared

@main
struct NightscoutMenuBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var settings = SettingsModel()

    var body: some Scene {
        Settings {
            SettingsView()
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
                    print("inactive")
                    settings.glUrlTemp = settings.glUrl
                    settings.glIsEdit = false
                    settings.glTokenTemp = settings.glToken
                    settings.glIsEditToken = false
                }
                .environmentObject(settings)
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in
                    nsmodel.statusItem.checkVisibility()
                }
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(_ aNotification: Notification) {

        // Register default settings values
        UserDefaults.standard.register(defaults: ["showHiddenWarning": true])

        dockIconManager.hideDock()
        getEntries()
        setupRefreshTimer()
    }


    func applicationDidBecomeActive(_ notification: Notification) {
        dockIconManager.dockWasClicked()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            dockIconManager.dockWasClicked()
        }

        return true
    }

    private func setupRefreshTimer() {
        let refreshInterval: TimeInterval = 60
        let timer = Timer(timeInterval: refreshInterval, repeats: true) { _ in
            MainActor.assumeIsolated { getEntries() } // runs on the main run loop
        }
        // Add the timer in .common modes so it keeps firing while a modal panel
        // (e.g. the "hidden by the OS" alert) or menu tracking is active. A timer
        // scheduled only in .default mode is suspended during runModal(), which
        // stalled reading refreshes until the user dismissed the alert.
        RunLoop.main.add(timer, forMode: .common)
    }

}

class NightscoutModel: ObservableObject {
    var statusItem: MenuBarWidgetProtocol

    init() {
        @AppStorage("useLegacyStatusItem") var useLegacyStatusItem = false
        self.statusItem = MenuBarWidgetFactory.makeStatusItem(type: useLegacyStatusItem ? .legacy : .normal)
    }

    func updateDisplay(message: String ,extraMessage: String?) {
        @AppStorage("useLegacyStatusItem") var useLegacyStatusItem = false
        nsmodel.statusItem.updateDisplay(message: message, store: store, extraMessage: extraMessage)
    }

    func emptyHistoryMenu() {
        store.entries.removeAll()
        nsmodel.statusItem.emptyHistoryMenu(entries: [String]())
    }

}

func reset() {
    @AppStorage("useLegacyStatusItem") var useLegacyStatusItem = false
    destroyMenuItem()
    nsmodel.statusItem = MenuBarWidgetFactory.makeStatusItem(type: useLegacyStatusItem ? .legacy : .normal)
    getEntries()
}

//func to extract values from the tab delimited API response.
//Example
//"2023-12-19T20:51:01.000Z"    1703019061045.407    160    "FortyFiveDown"    "loop://Dexcom/G6/21.0"

private struct NightscoutAPIEntry: Decodable {
    let date: Double?
    let dateString: String?
    let sgv: Double?
    let direction: String?
}

private func makeEntry(time: Date, bgMgDouble: Double, direction: String, now: Date) -> Entry? {
    let oneHourAgo = now.addingTimeInterval(-3600)
    guard time >= oneHourAgo else {
        return nil
    }

    guard let bgMg = Int(exactly: bgMgDouble.rounded()) else { // nil for NaN/infinity
        return nil
    }
    let bgMmol = helpers().convertbgMgToMmol(bgMg: bgMg)
    return Entry(time: time, bgMg: bgMg, bgMmol: bgMmol, direction: direction)
}

private func parseRawEntry(rawEntry: String, now: Date) -> Entry? {
    let entryArr = rawEntry.components(separatedBy: "\t") as [String]
    if entryArr.count > 2 {
        if let epochTimeMilliseconds = Double(entryArr[1]),
           let bgMgDouble = Double(entryArr[2]) {
            let epochTimeSeconds = epochTimeMilliseconds / 1000.0
            let time = Date(timeIntervalSince1970: epochTimeSeconds)
            let direction = entryArr.count > 3 ? String(entryArr[3].replacingOccurrences(of: "\"", with: "")) : ""

            return makeEntry(time: time, bgMgDouble: bgMgDouble, direction: direction, now: now)
        } else {
            print("Error: Invalid epoch time or bgMg value in entry: \(rawEntry)")
        }
    }

    return nil
}

private func parseISO8601Date(_ string: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    if let date = formatter.date(from: string) {
        return date
    }
    formatter.formatOptions.insert(.withFractionalSeconds) // rejects dates without fractions, so try both
    return formatter.date(from: string)
}

private func parseJSONEntry(apiEntry: NightscoutAPIEntry, now: Date) -> Entry? {
    guard let bgMgDouble = apiEntry.sgv else {
        return nil
    }

    let time: Date
    if let epochTimeMilliseconds = apiEntry.date {
        time = Date(timeIntervalSince1970: epochTimeMilliseconds / 1000.0)
    } else if let dateString = apiEntry.dateString,
              let parsedDate = parseISO8601Date(dateString) {
        time = parsedDate
    } else {
        print("Error: Missing valid timestamp in API entry")
        return nil
    }

    return makeEntry(time: time, bgMgDouble: bgMgDouble, direction: apiEntry.direction ?? "", now: now)
}

func parseEntries(from data: Data, now: Date = Date()) -> [Entry] {
    var parsedEntries: [Entry] = []

    if let jsonEntries = try? JSONDecoder().decode([NightscoutAPIEntry].self, from: data) {
        jsonEntries.forEach { entry in
            if let parsedEntry = parseJSONEntry(apiEntry: entry, now: now) {
                parsedEntries.append(parsedEntry)
            }
        }
        return parsedEntries
    }

    guard let responseData = String(data: data, encoding: .utf8) else {
        print("Error: Unable to decode entries response as UTF-8")
        return parsedEntries
    }

    let entries = responseData.components(separatedBy: .newlines)
    entries.forEach { entry in
        if let parsedEntry = parseRawEntry(rawEntry: entry, now: now) {
            parsedEntries.append(parsedEntry)
        }
    }

    return parsedEntries
}

func populateEntries(from data: Data) {
    store.entries = parseEntries(from: data)
}

func destroyMenuItem() {
    nsmodel.statusItem.destroyStatusItem()
}
func getEntries() {
    refreshTask?.cancel() // a slow old response must not overwrite a newer one
    refreshTask = Task { await refresh() }
}

private nonisolated struct FetchError: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

private func fetch(path: String, query: [String] = []) async throws -> Data {
    @AppStorage("nightscoutUrl") var nightscoutUrl = ""
    @AppStorage("accessToken") var accessToken = ""

    let query = accessToken.isEmpty ? query : query + ["token=" + accessToken]
    let suffix = query.isEmpty ? "" : "?" + query.joined(separator: "&")
    guard let url = URL(string: nightscoutUrl + path + suffix) else {
        throw FetchError(reason: "create URL failed")
    }

    let (data, response) = try await urlSession.data(from: url)
    guard let response = response as? HTTPURLResponse else {
        throw FetchError(reason: "not a valid HTTP response")
    }
    guard response.statusCode == 200 else {
        throw FetchError(reason: "response code was " + String(response.statusCode))
    }
    return data
}

private func refresh() async {
    @AppStorage("nightscoutUrl") var nightscoutUrl = ""
    @AppStorage("showLoopData") var showLoopData = false

    if (store.entries.isEmpty) {
        nsmodel.updateDisplay(message: "[loading]", extraMessage: "Getting initial entries...")
    }
    if (nightscoutUrl == "") {
        handleNetworkFail(reason: "Add your Nightscout URL in Preferences")
        return
    }

    do {
        let data = try await fetch(path: "/api/v1/entries", query: ["count=60"])
        guard !Task.isCancelled else { return }
        populateEntries(from: data)
        if (store.entries.isEmpty) {
            throw FetchError(reason: "no valid data")
        }
    } catch {
        guard !Task.isCancelled else { return }
        handleNetworkFail(reason: error.localizedDescription)
        return
    }
    nsmodel.statusItem.populateHistoryMenu(store: store)
    refreshDisplay()

    guard showLoopData else { return }
    var properties: [String: Any] = [:] // stays empty on failure to clear old values rather than show them as current
    do {
        let data = try await fetch(path: "/api/v2/properties")
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FetchError(reason: "properties response was not a JSON object")
        }
        properties = json
    } catch {
        print("Network error getting other info: " + error.localizedDescription)
    }
    guard !Task.isCancelled else { return }
    parseExtraInfo(properties: properties)
}

private func handleNetworkFail(reason: String) {
    print("Network error source: " + reason)
    if (store.entries.isEmpty || isStaleEntry(entry: store.entries[0], staleThresholdMin: 15)) {
        nsmodel.emptyHistoryMenu()
        nsmodel.updateDisplay(message: "[network]", extraMessage: reason)
    } else {
        nsmodel.statusItem.populateHistoryMenu(store: store)
        nsmodel.updateDisplay(message: bgValueFormatted(entry: store.entries[0]) + "!", extraMessage: "Temporary network failure")
    }
}

private func refreshDisplay() {
    @AppStorage("showLoopData") var showLoopData = false

    guard let latest = store.entries.first else { return }
    if (isStaleEntry(entry: latest, staleThresholdMin: 15)) {
        nsmodel.updateDisplay(message: "???", extraMessage: "No recent readings from CGM")
        return
    }

    let pumpIndicator = showLoopData ? pumpDataIndicator(pumpAgo: otherinfo.pumpAgo) : ""
    if (pumpIndicator != "") {
        nsmodel.updateDisplay(message: pumpIndicator + " " + bgValueFormatted(entry: latest), extraMessage: "No recent data from Pump")
    } else {
        nsmodel.updateDisplay(message: bgValueFormatted(entry: latest), extraMessage: nil)
    }
}

func pumpDataIndicator(pumpAgo: String) -> String {
    let pumpAgoRange = NSRange(
        pumpAgo.startIndex..<pumpAgo.endIndex,
        in: pumpAgo
    )

    // Create A NSRegularExpression
    let capturePattern =
        #"(?<val>\d+)"# +
        #"(?<unit>.)"# +
    #".+"#

    let pumpAgoRegex = try! NSRegularExpression(
        pattern: capturePattern,
        options: []
    )

    // Find the matching capture groups
    let matches = pumpAgoRegex.matches(
        in: pumpAgo,
        options: [],
        range: pumpAgoRange
    )

    guard let match = matches.first else {
        // Handle exception
        print("couldn't match regex for pumpAgo")
        return ""
    }

    var captures: [String: String] = [:]

    // For each matched range, extract the named capture group
    for name in ["val", "unit"] {
        let matchRange = match.range(withName: name)
        // Extract the substring matching the named capture group
        if let substringRange = Range(matchRange, in: pumpAgo) {
            let capture = String(pumpAgo[substringRange])
            captures[name] = capture
        }
    }

    let pumpAgoVal = Int(captures["val"] ?? "0") ?? 0
    if (captures["unit"] == "m" && pumpAgoVal > 0) {
        if (pumpAgoVal > 20) {
            return "☇"
        }

        if (pumpAgoVal > 10) {
            return "⚠"
        }
    }
    if (captures["unit"] == "h" || captures["unit"] == "d") {
        return "☇"
    }
    return ""
}

func parseExtraInfo(properties: [String: Any]) {
    let pumpData = (properties["pump"] as? [String: Any])?["data"] as? [String: Any]

    // Missing values become empty so an old IOB or pump status is never shown as current.
    otherinfo.loopIob = displayValue(properties["iob"])
    otherinfo.loopCob = displayValue(properties["cob"])
    otherinfo.pumpAgo = displayValue(pumpData?["clock"])
    otherinfo.pumpBatt = displayValue(pumpData?["battery"])
    otherinfo.pumpReservoir = displayValue(pumpData?["reservoir"])

    nsmodel.statusItem.updateOtherInfo(otherinfo: otherinfo)
    refreshDisplay()
}

func displayValue(_ property: Any?) -> String {
    let display = (property as? [String: Any])?["display"]
    if let number = (display as? NSNumber)?.doubleValue {
        let format = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX")) // decimal point, like Nightscout
        let rounded = (number * 100).rounded() / 100 + 0 // adding 0 turns -0 into 0
        return rounded.formatted(format.precision(.fractionLength(0...2)).grouping(.never))
    }
    return display as? String ?? ""
}

func bgValueFormatted(entry: Entry? = nil) -> String {
    @AppStorage("bgUnits") var userPrefBg = "mgdl"
    @AppStorage("showLoopData") var showLoopData = false
    @AppStorage("displayShowUpdateTime") var displayShowUpdateTime = false
    @AppStorage("displayShowBGDifference") var displayShowBGDifference = false
    @AppStorage("displayShowIOB") var displayShowIOB = false
    
    var bgVal = bgValueFormattedHistory(entry: entry)

    // Only show a difference when we have at least two entries to compare.
    // After waking from sleep or a CGM gap the response can contain a single
    // in-window entry, in which case there is no prior reading to diff against.
    if (displayShowBGDifference == true && store.entries.count > 1) {
        // Find the entry closest to 5 minutes ago
        let fiveMinutesAgo = store.entries[0].time.addingTimeInterval(-300) // 5 minutes = 300 seconds
        var closestIndex = 1 // Default to the second entry if we can't find a better match
        var closestTimeDiff = Double.infinity
        
        // Look through entries to find the closest to 5 minutes ago
        for i in 1..<store.entries.count {
            let timeDiff = abs(store.entries[i].time.timeIntervalSince(fiveMinutesAgo))
            if timeDiff < closestTimeDiff {
                closestTimeDiff = timeDiff
                closestIndex = i
            }
        }
        
        if (userPrefBg == "mmol") {
            let diff = store.entries[0].bgMmol - store.entries[closestIndex].bgMmol
            bgVal += " " + String(format: "%.1f", diff)
        } else {
            let diff = store.entries[0].bgMg - store.entries[closestIndex].bgMg
            bgVal += " " + String(diff)
        }
    }
    
    // Add IOB display if enabled
    if (displayShowIOB == true && showLoopData == true) {
        let iobValue = otherinfo.loopIob.isEmpty ? "n/a" : otherinfo.loopIob
        bgVal += " IOB:" + iobValue
    }
    
    if (displayShowUpdateTime == true) {
        bgVal += " " + bgMinsAgo(entry: store.entries[0]) + " m"
    }
    return bgVal
}

func bgValueFormattedHistory(entry: Entry? = nil) -> String {
    @AppStorage("bgUnits") var userPrefBg = "mgdl"
    @AppStorage("showLoopData") var showLoopData = false
    
    var bgVal = ""
    
    if (userPrefBg == "mmol") {
        bgVal += String(entry!.bgMmol)
    } else {
        bgVal += String(entry!.bgMg)
    }
    switch entry!.direction {
    case "":
        bgVal += ""
    case "NONE":
        bgVal += " →"
    case "Flat":
        bgVal += " →"
    case "FortyFiveDown":
        bgVal += " ➘"
    case "FortyFiveUp":
        bgVal += " ➚"
    case "SingleUp":
        bgVal += " ↑"
    case "DoubleUp":
        bgVal += " ↑↑"
    case "SingleDown":
        bgVal += " ↓"
    case "DoubleDown":
        bgVal += " ↓↓"
    default:
        bgVal += " *"
        print("Unknown direction: " + entry!.direction)
    }

    return bgVal
}

func bgMinsAgo(entry: Entry? = nil) -> String {
    guard let entry = entry else {
        return ""
    }

    let minutesAgo = minutesBetweenDates(entry.time, Date())
    guard minutesAgo.isFinite else {
        return ""
    }
    return String(Int(minutesAgo))
}

func isStaleEntry(entry: Entry, staleThresholdMin: Int) -> Bool {
    let minutesAgo = minutesBetweenDates(entry.time, Date())
    // Guard against NaN/infinite values, which would trap when bridged to Int.
    guard minutesAgo.isFinite else {
        return true
    }
    return minutesAgo > CGFloat(staleThresholdMin)
}

func minutesBetweenDates(_ oldDate: Date, _ newDate: Date) -> CGFloat {
    
    //get both times sinces refrenced date and divide by 60 to get minutes
    let newDateMinutes = newDate.timeIntervalSinceReferenceDate/60
    let oldDateMinutes = oldDate.timeIntervalSinceReferenceDate/60
    
    //then return the difference
    return CGFloat(newDateMinutes - oldDateMinutes)
}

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
private let refreshTimeout: TimeInterval = 120 // two refresh intervals, so a normal slow refresh isn't flagged
var lastRefresh: Date? // last time readings were loaded
var refreshError: String?
var lastLoopRefresh: Date?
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
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { getEntries() } // the timer pauses during sleep
        }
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

private func makeEntry(time: Date, bgMgDouble: Double, direction: String, now: Date) -> Entry? {
    let oneHourAgo = now.addingTimeInterval(-3600)
    let latestAllowed = now.addingTimeInterval(300) // tolerate slightly different clocks
    guard time >= oneHourAgo, time <= latestAllowed else {
        return nil
    }

    guard let bgMg = Int(exactly: bgMgDouble.rounded()), bgMg >= 39 else { // lower values are sensor error codes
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

private func number(_ value: Any?) -> Double? {
    (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
}

private func parseJSONEntry(_ entry: [String: Any], now: Date) -> Entry? {
    guard let bgMgDouble = number(entry["sgv"]) else {
        return nil
    }

    let time: Date
    if let epochTimeMilliseconds = number(entry["date"]) {
        time = Date(timeIntervalSince1970: epochTimeMilliseconds / 1000.0)
    } else if let dateString = entry["dateString"] as? String,
              let parsedDate = parseISO8601Date(dateString) {
        time = parsedDate
    } else {
        print("Error: Missing valid timestamp in API entry")
        return nil
    }

    return makeEntry(time: time, bgMgDouble: bgMgDouble, direction: entry["direction"] as? String ?? "", now: now)
}

func parseEntries(from data: Data, now: Date = Date()) -> [Entry] {
    var parsedEntries: [Entry] = []

    if let jsonEntries = try? JSONSerialization.jsonObject(with: data) as? [Any] {
        return jsonEntries.compactMap { ($0 as? [String: Any]).flatMap { parseJSONEntry($0, now: now) } }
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
    store.orderByTime()
}

func destroyMenuItem() {
    nsmodel.statusItem.destroyStatusItem()
}
func getEntries() {
    refreshDisplay() // readings must age even while the network hangs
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
    lastRefresh = Date()
    refreshError = nil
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
    lastLoopRefresh = Date()
    parseExtraInfo(properties: properties)
    refreshDisplay()
}

private func handleNetworkFail(reason: String) {
    print("Network error source: " + reason)
    refreshError = reason
    if let latest = store.entries.first, isStaleEntry(entry: latest, staleThresholdMin: 15) {
        store.entries.removeAll()
    }
    refreshDisplay()
}

private func isRecent(_ date: Date?) -> Bool {
    guard let date else { return false }
    return abs(date.timeIntervalSinceNow) <= refreshTimeout
}

// Uses only stored data and the clock, so it never waits for the network.
func refreshDisplay() {
    if (lastLoopRefresh != nil && !isRecent(lastLoopRefresh)) {
        lastLoopRefresh = nil
        parseExtraInfo(properties: [:])
    }
    if (store.entries.isEmpty) {
        nsmodel.emptyHistoryMenu()
    }
    let status = displayStatus()
    nsmodel.updateDisplay(message: status.message, extraMessage: status.extraMessage)
}

func displayStatus() -> (message: String, extraMessage: String?) {
    @AppStorage("showLoopData") var showLoopData = false

    guard let latest = store.entries.first else {
        return refreshError.map { ("[network]", $0) } ?? ("[loading]", "Getting initial entries...")
    }
    let isConfirmed = refreshError == nil && isRecent(lastRefresh)
    let waitingMessage = refreshError == nil ? "Waiting for Nightscout..." : "Temporary network failure"
    if (isStaleEntry(entry: latest, staleThresholdMin: 15)) {
        return ("???", isConfirmed ? "No recent readings from CGM" : waitingMessage)
    }
    if (!isConfirmed) {
        return (bgValueFormatted(entry: latest) + "!", waitingMessage)
    }

    let pumpIndicator = showLoopData ? pumpDataIndicator(pumpAgo: otherinfo.pumpAgo) : ""
    if (pumpIndicator != "") {
        return (pumpIndicator + " " + bgValueFormatted(entry: latest), "No recent data from Pump")
    }
    return (bgValueFormatted(entry: latest), nil)
}

// Nightscout translates the pump age, e.g. "5m ago" or "vor 5m". Any other unit is hours or longer.
private let minuteUnits = ["m", "м", "хв", "λ", "dk", "perc", "ד", "منذ", "분", "分"]

private let noPumpData = "no recent data"

func pumpDataIndicator(pumpAgo: String) -> String {
    if (pumpAgo == noPumpData) {
        return "☇"
    }
    guard let match = pumpAgo.firstMatch(of: /(\d+)\s*(\D+)/), let value = Int(match.1) else {
        return ""
    }
    if (!minuteUnits.contains { match.2.hasPrefix($0) }) {
        return "☇"
    }
    return value > 30 ? "⚠" : "" // AndroidAPS may read the pump only every 15 to 20 minutes
}

func parseExtraInfo(properties: [String: Any]) {
    let pump = properties["pump"] as? [String: Any]
    let pumpData = pump?["data"] as? [String: Any]

    // Missing values become empty so an old IOB or pump status is never shown as current.
    otherinfo.loopIob = displayValue(properties["iob"])
    otherinfo.loopCob = displayValue(properties["cob"])
    otherinfo.pumpAgo = displayValue(pumpData?["clock"])
    otherinfo.pumpBatt = displayValue(pumpData?["battery"])
    otherinfo.pumpReservoir = displayValue(pumpData?["reservoir"])
    if (pump?["pump"] is [String: Any] && otherinfo.pumpAgo.isEmpty && otherinfo.pumpBatt.isEmpty && otherinfo.pumpReservoir.isEmpty) {
        otherinfo.pumpAgo = noPumpData // AndroidAPS sends an empty status once the last pump read is over an hour old
    }

    nsmodel.statusItem.updateOtherInfo(otherinfo: otherinfo)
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
        
        let previous = store.entries[closestIndex]
        let isComparable = store.entries[0].time.timeIntervalSince(previous.time) <= 540 // like Nightscout, 9 minutes
            && store.entries[0].limit == nil && previous.limit == nil
        if (!isComparable) {
            // a change across a gap or from LOW/HIGH would be misleading
        } else if (userPrefBg == "mmol") {
            let diff = store.entries[0].bgMmol - previous.bgMmol
            bgVal += " " + String(format: "%.1f", diff)
        } else {
            let diff = store.entries[0].bgMg - previous.bgMg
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
    
    if let limit = entry!.limit {
        bgVal += limit
    } else if (userPrefBg == "mmol") {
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
    return String(max(0, Int(minutesAgo)))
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

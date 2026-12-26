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
    return URLSession(configuration: configuration)
}()
var screenIsLocked = false
let notchAlertTimeIntervalInMinutes: TimeInterval = 15
var lastNotchAlertTimestamp: TimeInterval = 0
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
        let timer = Timer(timeInterval: refreshInterval, repeats: true) { _ in getEntries() }
        // Add the timer in .common modes so it keeps firing while a modal panel
        // (e.g. the "hidden by the OS" alert) or menu tracking is active. A timer
        // scheduled only in .default mode is suspended during runModal(), which
        // stalled reading refreshes until the user dismissed the alert.
        RunLoop.main.add(timer, forMode: .common)
    }

}

class NightscoutModel: ObservableObject {
    private let menu = MainMenu()
    var statusItem: MenuBarWidgetProtocol

    init() {
        @AppStorage("useLegacyStatusItem") var useLegacyStatusItem = false
        self.statusItem = MenuBarWidgetFactory.makeStatusItem(type: useLegacyStatusItem ? .legacy : .normal)
        startVisibilityChecks()
    }

    func updateDisplay(message: String ,extraMessage: String?) {
        @AppStorage("useLegacyStatusItem") var useLegacyStatusItem = false
        nsmodel.statusItem.updateDisplay(message: message, store: store, extraMessage: extraMessage)
    }

    func emptyHistoryMenu() {
        store.entries.removeAll()
        nsmodel.statusItem.emptyHistoryMenu(entries: [String]())
    }

    private func startVisibilityChecks() {

        let dnc = DistributedNotificationCenter.default()

        dnc.addObserver(forName: .init("com.apple.screenIsLocked"),
                                       object: nil, queue: .main) { _ in
            print("Screen Locked")
            screenIsLocked = true
        }

        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"),
                                         object: nil, queue: .main) { _ in
            print("Screen Unlocked")
            screenIsLocked = false
        }
    }


}

extension NSScreen {
    var hasTopNotchDesign: Bool {
        guard #available(macOS 12, *) else { return false }
        return safeAreaInsets.top != 0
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

func addRawEntry(rawEntry: String) {
    if let newEntry = parseRawEntry(rawEntry: rawEntry, now: Date()) {
        store.entries.insert(newEntry, at: 0)
    }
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

private func addJSONEntry(apiEntry: NightscoutAPIEntry) {
    if let newEntry = parseJSONEntry(apiEntry: apiEntry, now: Date()) {
        store.entries.insert(newEntry, at: 0)
    }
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
    @AppStorage("nightscoutUrl") var nightscoutUrl = ""
    @AppStorage("accessToken") var accessToken = ""
    @AppStorage("showLoopData") var showLoopData = false

    if (store.entries.isEmpty) {
        nsmodel.updateDisplay(message: "[loading]",extraMessage: "Getting initial entries...")
    }
    if (nightscoutUrl == "") {
        handleNetworkFail(reason: "Add your Nightscout URL in Preferences")
        return
    }

    var fullNightscoutUrl = ""

    if (accessToken != "") {
        fullNightscoutUrl = nightscoutUrl + "/api/v1/entries?count=60&token=" + accessToken
    } else {
        fullNightscoutUrl = nightscoutUrl + "/api/v1/entries?count=60"
    }

    if(helpers().isNetworkAvailable() != true) {
        handleNetworkFail(reason: "No network")
        return
    }
    if (isValidURL(url: fullNightscoutUrl) == false) {
        print("isValidUrl failed")
        handleNetworkFail(reason: "isValidUrl failed")
        return
    }

    guard let url = URL(string: fullNightscoutUrl) else {
        handleNetworkFail(reason: "create URL failed")
        return

    }
    let urlRequest = URLRequest(url: url)

    let dataTask = urlSession.dataTask(with: urlRequest) { (data, response, error) in
        if let error = error {
            DispatchQueue.main.async {
                handleNetworkFail(reason: error.localizedDescription)
            }
            return
        }
        guard let response = response as? HTTPURLResponse else {
            DispatchQueue.main.async {
                handleNetworkFail(reason: "not a valid HTTP response")
            }
            return

        }
        if response.statusCode == 200 {
            guard let data = data else {
                DispatchQueue.main.async {
                    handleNetworkFail(reason: "no data in response")
                }
                return
            }
            DispatchQueue.main.async {
                populateEntries(from: data)
                if (store.entries.isEmpty) {
                    handleNetworkFail(reason: "no valid data")
                    return
                }
                nsmodel.statusItem.populateHistoryMenu(store: store)
                if (showLoopData == true) {
                    getProperties()
                }
                refreshDisplay()
            }
        } else {
            DispatchQueue.main.async {
                handleNetworkFail(reason: "response code was " + String(response.statusCode))
            }
        }
    }
    dataTask.resume()

    func handleNetworkFail(reason: String) {
        print("Network error source: " + reason)
        if (store.entries.isEmpty || isStaleEntry(entry: store.entries[0], staleThresholdMin: 15)) {
            nsmodel.emptyHistoryMenu()
            nsmodel.updateDisplay(message: "[network]", extraMessage: reason)
        } else {
            nsmodel.statusItem.populateHistoryMenu(store: store)
            nsmodel.updateDisplay(message: bgValueFormatted(entry: store.entries[0]) + "!", extraMessage: "Temporary network failure")
        }

    }

    func isValidURL(url: String) -> Bool {
        let urlToVal: NSURL? = NSURL(string: url)

        if urlToVal != nil {
            return true
        }
        return false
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

        if (pumpAgoVal > 5) {
            return "⚠"
        }
    }
    if (captures["unit"] == "h" || captures["unit"] == "d") {
        return "☇"
    }
    return ""
}

func getProperties() {
    @AppStorage("nightscoutUrl") var nightscoutUrl = ""
    @AppStorage("accessToken") var accessToken = ""

    var fullNightscoutUrl = ""

    if (accessToken != "") {
        fullNightscoutUrl = nightscoutUrl + "/api/v2/properties?token=" + accessToken
    } else {
        fullNightscoutUrl = nightscoutUrl + "/api/v2/properties"
    }

    if (isValidURL(url: fullNightscoutUrl) == false) {
        handleNetworkFail(reason: "isValidUrl failed")
        return
    }
    guard let url = URL(string: fullNightscoutUrl) else {
        handleNetworkFail(reason: "create URL failed")
        return

    }

    let urlRequest = URLRequest(url: url)

    let dataTask = urlSession.dataTask(with: urlRequest) { (data, response, error) in
        if let error = error {
            DispatchQueue.main.async {
                handleNetworkFail(reason: error.localizedDescription)
            }
            return
        }
        guard let response = response as? HTTPURLResponse else {
            DispatchQueue.main.async {
                handleNetworkFail(reason: "not a valid HTTP response")
            }
            return

        }

        if response.statusCode == 200 {
            guard let data = data else {
                DispatchQueue.main.async {
                    handleNetworkFail(reason: "no data in response")
                }
                return
            }
            DispatchQueue.main.async {
                // A 200 response can still carry a non-JSON body (captive portal,
                // proxy/HTML error page), so decode defensively instead of force-trying.
                guard let parsed = try? JSONSerialization.jsonObject(with: data, options: .allowFragments),
                      let json = parsed as? [String: Any] else {
                    handleNetworkFail(reason: "properties response was not valid JSON")
                    return
                }
                parseExtraInfo(properties: json)
            }
        } else {
            DispatchQueue.main.async {
                handleNetworkFail(reason: "response code was " + String(response.statusCode))
            }
        }
    }
    dataTask.resume()

    func handleNetworkFail(reason: String) {
        print("Network error getting other info: " + reason)
        parseExtraInfo(properties: [:]) // clear old values rather than show them as current
    }

    func isValidURL(url: String) -> Bool {
        let urlToVal: NSURL? = NSURL(string: url)

        if urlToVal != nil {
            return true
        }
        return false
    }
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
    return display as? String ?? (display as? NSNumber)?.stringValue ?? ""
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

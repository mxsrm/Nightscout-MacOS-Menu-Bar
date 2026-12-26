//
//  entry.swift
//  NightscountMenuApp
//
//  Created by adam.d on 28/6/2022.
//

import Foundation
import SwiftUI

struct Entry: Identifiable {
    let id = UUID()
    var time: Date
    var bgMg: Int
    var bgMmol: Double
    var direction: String

    // Nightscout uses these values for readings outside the sensor's range.
    var limit: String? {
        switch bgMg {
        case 39: "LOW"
        case 401: "HIGH"
        default: nil
        }
    }
}

final class EntriesStore: ObservableObject {
    @Published var entries: [Entry] = []

    func orderByTime() {
        entries.sort { $0.time > $1.time }
    }
    
    func getLatest() -> Entry? {
        return entries.max(by: { $0.time < $1.time })
    }
    
    func createChartData() -> ChartData {
        @AppStorage("bgUnits") var userPrefBg = "mgdl"
        let bgChartData = ChartData()
        
        entries.forEach({entry in
            var bg: Double = CDouble(entry.bgMg)
            if (userPrefBg == "mmol") {
                bg = entry.bgMmol
            }
            let gg = BGData (time: entry.time, bg: bg)
            bgChartData.values.append(gg)
        })
        
        return bgChartData
    }
}

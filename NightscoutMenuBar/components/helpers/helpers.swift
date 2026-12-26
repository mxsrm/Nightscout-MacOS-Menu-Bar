//
//  helpers.swift
//  Nightscout Menu Bar
//
//  Created by adam.d on 6/2/2023.
//

import Foundation

class helpers {
    func convertbgMgToMmol(bgMg: Int) -> Double {
        //Round mmol to 1dp
        let bgMmol = (Double(bgMg)/18.018018*10).rounded()/10;
        return bgMmol;
    }
}

class Debouncer {
    private let queue: DispatchQueue
    private var workItem: DispatchWorkItem?

    init(queue: DispatchQueue = .main) {
        self.queue = queue
    }

    func debounce(delay: TimeInterval, action: @escaping () -> Void) {
        workItem?.cancel()
        workItem = DispatchWorkItem { action() }
        queue.asyncAfter(deadline: .now() + delay, execute: workItem!)
    }
}

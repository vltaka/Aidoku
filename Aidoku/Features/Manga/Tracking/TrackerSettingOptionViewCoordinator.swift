//
//  TrackerSettingOptionViewCoordinator.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 7/19/22.
//

import UIKit

class TrackerSettingOptionViewCoordinator: NSObject, UIPickerViewDelegate, UIPickerViewDataSource {

    let total: Int
    let numberType: NumberType

    let pickerView = UIPickerView(frame: CGRect(x: 10, y: 40, width: 250, height: 150))

    init(total: Float? = nil, numberType: NumberType = .int) {
        let multiplier = numberType == .int ? 1 : 10
        let maximumTotal = (Int.max - 1) / multiplier
        if let total, total.isFinite, total > 0,
           let integerTotal = Int(exactly: Double(total).rounded(.towardZero)) {
            self.total = min(integerTotal, maximumTotal)
        } else {
            self.total = 2000
        }
        self.numberType = numberType
        super.init()
        pickerView.delegate = self
        pickerView.dataSource = self
    }

    func selectedRow(for count: Float?) -> Int {
        let value = Double((count ?? 0) * (numberType == .int ? 1 : 10))
        guard value.isFinite, value > 0 else { return 0 }
        let maximumRow = pickerView(pickerView, numberOfRowsInComponent: 0) - 1
        guard let row = Int(exactly: value.rounded(.towardZero)) else { return maximumRow }
        return min(row, maximumRow)
    }

    func numberOfComponents(in pickerView: UIPickerView) -> Int {
        1
    }

    func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
        numberType == .int ? total + 1 : total * 10 + 1
    }

    func pickerView(_ pickerView: UIPickerView, titleForRow row: Int, forComponent component: Int) -> String? {
        row == 0 ? "-" : numberType == .int ? String(row) : String(format: "%g", Float(row) / 10)
    }
}

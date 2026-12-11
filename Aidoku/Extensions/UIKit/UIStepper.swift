//
//  UIStepper.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 4/21/22.
//

import ObjectiveC
import UIKit

private final class StepperDefaultsStorage {
    var key: String?
    var handler: ((Double) -> Void)?
}

extension UIStepper {
    private static var defaultsStorageKey: UInt8 = 0

    private var defaultsStorage: StepperDefaultsStorage {
        if let storage = objc_getAssociatedObject(self, &Self.defaultsStorageKey) as? StepperDefaultsStorage {
            return storage
        }
        let storage = StepperDefaultsStorage()
        objc_setAssociatedObject(self, &Self.defaultsStorageKey, storage, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return storage
    }

    var defaultsKey: String? {
        get {
            defaultsStorage.key
        }
        set {
            defaultsStorage.key = newValue
            removeTarget(self, action: #selector(toggleDefaultsSetting), for: .valueChanged)
            removeTarget(self, action: #selector(notifyHandler), for: .valueChanged)
            addTarget(self, action: #selector(toggleDefaultsSetting), for: .valueChanged)
            if let key = newValue {
                value = UserDefaults.standard.double(forKey: key)
            } else {
                value = 0
            }
            addTarget(self, action: #selector(notifyHandler), for: .valueChanged)
        }
    }

    @objc func handleChange(_ handler: @escaping (Double) -> Void) {
        defaultsStorage.handler = handler
    }

    @objc func toggleDefaultsSetting() {
        guard let key = defaultsKey else { return }
        UserDefaults.standard.set(value, forKey: key)
    }

    @objc func notifyHandler() {
        defaultsStorage.handler?(value)
        if let key = defaultsKey {
            NotificationCenter.default.post(name: Notification.Name(key), object: value)
        }
    }
}

//
//  UISwitch.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 2/12/22.
//

import ObjectiveC
import UIKit

private final class SwitchDefaultsStorage {
    var key: String?
    var handler: ((Bool) -> Void)?
}

extension UISwitch {
    private static var defaultsStorageKey: UInt8 = 0

    private var defaultsStorage: SwitchDefaultsStorage {
        if let storage = objc_getAssociatedObject(self, &Self.defaultsStorageKey) as? SwitchDefaultsStorage {
            return storage
        }
        let storage = SwitchDefaultsStorage()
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
                isOn = UserDefaults.standard.bool(forKey: key)
            } else {
                isOn = false
            }
            addTarget(self, action: #selector(notifyHandler), for: .valueChanged)
        }
    }

    @objc func handleChange(_ handler: @escaping (Bool) -> Void) {
        defaultsStorage.handler = handler
    }

    @objc func toggleDefaultsSetting() {
        if let key = defaultsKey {
            UserDefaults.standard.set(isOn, forKey: key)
        }
    }

    @objc func notifyHandler() {
        defaultsStorage.handler?(isOn)
        if let key = defaultsKey {
            NotificationCenter.default.post(name: Notification.Name(key), object: isOn)
        }
    }
}

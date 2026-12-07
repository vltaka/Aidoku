//
//  NavigationCoordinator.swift
//  Aidoku
//
//  Created by Skitty on 4/28/25.
//

import SwiftUI

@MainActor
class NavigationCoordinator: ObservableObject {
    weak var rootViewController: UIViewController?

    var navigationController: UINavigationController? {
        if let rootViewController = rootViewController as? UINavigationController {
            rootViewController
        } else {
            rootViewController?.navigationController
        }
    }

    /// Where pushes should go when it isn't the coordinator's own
    /// navigation controller. The settings tab on iPhone keeps its
    /// pages in a SwiftUI stack, whose controller is this
    /// coordinator's root — pushing UIKit controllers onto it fights
    /// the stack's own state (a later SwiftUI navigation can drop
    /// them without warning, and the pop bookkeeping diverges). When
    /// the settings content itself sits inside a UIKit navigation
    /// controller — the More tab's, when the tabs overflow — pushes
    /// belong there instead; the provider is asked at push time
    /// because the content only gains that parent once it's in the
    /// tab hierarchy.
    var pushNavigationControllerProvider: (() -> UINavigationController?)?

    private var pushTarget: UINavigationController? {
        pushNavigationControllerProvider?() ?? navigationController
    }

    init(rootViewController: UIViewController?) {
        self.rootViewController = rootViewController
    }

    func push<V: View>(_ view: V, animated: Bool = true, title: String? = nil) {
        let vc = UIHostingController(rootView: view.environmentObject(self))
        vc.title = title
        pushTarget?.pushViewController(vc, animated: animated)
    }

    func push(_ viewController: UIViewController, animated: Bool = true) {
        pushTarget?.pushViewController(viewController, animated: animated)
    }

//    func present<V: View>(_ view: V, animated: Bool = true) {
//        let vc = UIHostingController(rootView: view.environmentObject(self))
//        rootViewController?.present(vc, animated: animated)
//    }

    func present(_ viewController: UIViewController, animated: Bool = true) {
        rootViewController?.present(viewController, animated: animated)
    }

//    func pop(animated: Bool = true) {
//        rootViewController?.navigationController?.popViewController(animated: animated)
//    }

    func dismiss(animated: Bool = true) {
        rootViewController?.dismiss(animated: animated)
    }
}

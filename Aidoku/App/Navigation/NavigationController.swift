//
//  NavigationController.swift
//  Aidoku (iOS)
//
//  Created by axiel7 on 11/02/2024.
//

import UIKit

extension UINavigationBar {
    /// Fully transparent bar in every state (glak): no white/material
    /// band across the top of any page, content scrolls under the
    /// floating glass buttons and title. The iOS 26 scroll-edge
    /// blur is a separate per-scroll-view effect and is hidden by
    /// NavigationController below.
    func makeTransparent() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundEffect = nil
        appearance.shadowColor = .clear
        standardAppearance = appearance
        compactAppearance = appearance
        scrollEdgeAppearance = appearance
        if #available(iOS 15.0, *) {
            compactScrollEdgeAppearance = appearance
        }
        isTranslucent = true
    }

    /// Same transparent appearance for the appearance proxy, so
    /// bars created outside NavigationController (SwiftUI
    /// NavigationStacks, plain modal navigation controllers)
    /// match. The reader overrides its own bar afterwards.
    static func makeAllTransparent() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundEffect = nil
        appearance.shadowColor = .clear
        let proxy = UINavigationBar.appearance()
        proxy.standardAppearance = appearance
        proxy.compactAppearance = appearance
        proxy.scrollEdgeAppearance = appearance
        if #available(iOS 15.0, *) {
            proxy.compactScrollEdgeAppearance = appearance
        }
        proxy.isTranslucent = true
        // the search bar stacked under the navigation bar carries
        // its own background strip; clear it too (the field itself
        // keeps its glass/capsule look)
        UISearchBar.appearance().backgroundImage = UIImage()
        UISearchBar.appearance().scopeBarBackgroundImage = UIImage()
    }
}

class NavigationController: UINavigationController {
    // This is a workaround to fix an iOS bug that occurs when mixing UIKit with SwiftUI,
    // that causes the current TabBarItem title to be lost when navigating inside SwiftUI views.
    // See: https://stackoverflow.com/questions/62662313/uitabbar-containing-swiftui-view
    private var storedTabBarItem: UITabBarItem?
    override var tabBarItem: UITabBarItem! {
        get { storedTabBarItem ?? super.tabBarItem }
        set { storedTabBarItem = newValue }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationBar.makeTransparent()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // re-assert: pages that used to toggle an opaque bar for
        // their search overlay must not bring the white band back
        navigationBar.makeTransparent()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        hideTopScrollEdgeEffects()
        extendUnderTopBars()
    }

    /// Content must reach the very top of the screen on every page
    /// (glak): without this, pages whose scroll view stops at the
    /// safe area leave a white status-bar band above their content
    /// (detail backdrop, list covers) even with a transparent bar.
    private func extendUnderTopBars() {
        func apply(_ viewController: UIViewController) {
            viewController.edgesForExtendedLayout = .all
            viewController.extendedLayoutIncludesOpaqueBars = true
            for child in viewController.children {
                apply(child)
            }
        }
        if let topViewController {
            apply(topViewController)
        }
    }

    /// iOS 26 draws a progressive white blur (scroll edge effect)
    /// where scrolling content passes under the navigation bar —
    /// the pale band across the top of list/detail/search pages
    /// (glak). Hide it on every tall scroll view in the visible
    /// page; short horizontal scrollers (filter chips, carousels)
    /// never reach the top edge and are left alone. Runs on
    /// layout, so pages pushed or swapped in later are covered
    /// without each page opting in.
    private func hideTopScrollEdgeEffects() {
        guard #available(iOS 26.0, *) else { return }
        func walk(_ view: UIView) {
            if let scrollView = view as? UIScrollView, scrollView.bounds.height > 160 {
                scrollView.topEdgeEffect.isHidden = true
            }
            for subview in view.subviews {
                walk(subview)
            }
        }
        walk(view)
    }

    // fix for incognito mode banner status bar text being the wrong color sometimes on ios 26+
    override var preferredStatusBarStyle: UIStatusBarStyle {
        if AppSettings.general.incognitoMode.get() {
            traitCollection.userInterfaceStyle == .light ? .darkContent : .lightContent
        } else {
            .default
        }
    }
}

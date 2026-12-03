//
//  ReaderWebtoonTransitionNode.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 3/22/23.
//

import AsyncDisplayKit
import UIKit

class ReaderWebtoonTransitionNode: BaseObservingCellNode {
    let transition: Transition
    let pillarboxLayoutState: ReaderPillarboxLayoutState

    var pillarbox = UserDefaults.standard.bool(forKey: "Reader.pillarbox")
    var pillarboxAmount: CGFloat = CGFloat(UserDefaults.standard.double(forKey: "Reader.pillarboxAmount"))
    var pillarboxOrientation = UserDefaults.standard.string(forKey: "Reader.pillarboxOrientation")
    var pillarboxAuto = UserDefaults.standard.bool(forKey: "Reader.pillarboxAuto")

    private lazy var transitionNode = ReaderTransitionNode(transition: transition)

    init(transition: Transition, pillarboxLayoutState: ReaderPillarboxLayoutState) {
        self.transition = transition
        self.pillarboxLayoutState = pillarboxLayoutState

        super.init()

        automaticallyManagesSubnodes = true

        addObserver(forName: "Reader.pillarbox") { [weak self] notification in
            self?.pillarbox = notification.object as? Bool ?? false
        }
        addObserver(forName: "Reader.pillarboxAmount") { [weak self] notification in
            guard let doubleValue = notification.object as? Double else { return }
            self?.pillarboxAmount = CGFloat(doubleValue)
        }
        addObserver(forName: "Reader.pillarboxOrientation") { [weak self] notification in
            self?.pillarboxOrientation = notification.object as? String ?? "both"
        }
        addObserver(forName: "Reader.pillarboxAuto") { [weak self] notification in
            self?.pillarboxAuto = notification.object as? Bool ?? false
        }
    }

    func isPillarboxOrientation() -> Bool {
        pillarboxOrientation == "both"
            || (pillarboxOrientation == "portrait" && pillarboxLayoutState.isPortrait)
            || (pillarboxOrientation == "landscape" && !pillarboxLayoutState.isPortrait)
    }

    /// The same width fraction the page nodes use; see
    /// ReaderWebtoonPageNode.pillarboxPercent.
    func pillarboxPercent(maxWidth: CGFloat) -> CGFloat? {
        guard pillarbox || pillarboxAuto, isPillarboxOrientation() else { return nil }
        if pillarbox {
            return (100 - pillarboxAmount) / 100
        }
        return pillarboxLayoutState.autoPercent(
            containerPixelWidth: maxWidth * UIScreen.main.scale
        ) ?? 1
    }

    override func layoutSpecThatFits(_ constrainedSize: ASSizeRange) -> ASLayoutSpec {
        transitionNode.referenceWidth = constrainedSize.max.width

        if let percent = pillarboxPercent(maxWidth: constrainedSize.max.width) {
            let height = constrainedSize.max.width * percent

            transitionNode.style.width = ASDimensionMakeWithFraction(percent)
            transitionNode.style.height = ASDimensionMakeWithPoints(height)
            transitionNode.style.alignSelf = .center

            return ASCenterLayoutSpec(
                horizontalPosition: .center,
                verticalPosition: .center,
                sizingOption: [],
                child: transitionNode
            )
        } else {
            return ASRatioLayoutSpec(ratio: 1, child: transitionNode)
        }
    }
}

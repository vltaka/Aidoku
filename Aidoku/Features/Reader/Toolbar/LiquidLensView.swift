//
//  LiquidLensView.swift
//  Aidoku
//
//  Created by Skitty on 12/15/25.
//

import UIKit

// a wrapper for the private _UILiquidLensView class, which UISlider uses on ios 26 for the fancy glass lifting effect

@available(iOS 26.0, *)
class LiquidLensView: UIView {
    private let _lensView: UIView

    var restingBackgroundColor: UIColor = .white {
        didSet {
            let setter = NSSelectorFromString("setRestingBackgroundColor:")
            if _lensView.responds(to: setter) {
                _lensView.perform(setter, with: restingBackgroundColor)
                let update = NSSelectorFromString("updateRestingBackgroundView")
                if _lensView.responds(to: update) { _lensView.perform(update) }
            } else {
                _lensView.backgroundColor = restingBackgroundColor
            }
        }
    }

    override init(frame: CGRect) {
        // NSObject's new takes no arguments. Passing an NSValue through
        // perform(_:with:) cannot call initWithFrame:'s CGRect ABI safely.
        let lensClass = NSClassFromString("_UILiquidLensView") as AnyObject as? NSObjectProtocol
        let instance = lensClass?.perform(NSSelectorFromString("new"))?.takeRetainedValue() as? UIView
        self._lensView = instance ?? UIView()

        super.init(frame: frame)

        _lensView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(_lensView)

        NSLayoutConstraint.activate([
            _lensView.topAnchor.constraint(equalTo: topAnchor),
            _lensView.bottomAnchor.constraint(equalTo: bottomAnchor),
            _lensView.leadingAnchor.constraint(equalTo: leadingAnchor),
            _lensView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setLifted(_ lifted: Bool, animated: Bool) {
        let selector = NSSelectorFromString("setLifted:animated:alongsideAnimations:completion:")
        typealias SetLifted = @convention(c) (AnyObject, Selector, Bool, Bool, UnsafeRawPointer?, UnsafeRawPointer?) -> Void
        guard _lensView.responds(to: selector), let method = _lensView.method(for: selector) else { return }
        let function = unsafeBitCast(method, to: SetLifted.self)
        function(_lensView, selector, lifted, animated, nil, nil)
    }
}

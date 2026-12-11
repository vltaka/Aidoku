//
//  SourceErrorView.swift
//  Aidoku
//
//  Created by Skitty on 11/19/25.
//

import AidokuRunner
import UIKit

// uikit equivalent of ErrorView
class SourceErrorView: UIView {
    var onRetry: (() async -> Void)?

    private lazy var stackView: UIStackView = {
        let stackView = UIStackView()
        stackView.axis = .vertical
        stackView.spacing = 8
        return stackView
    }()

    private lazy var imageView: UIImageView = {
        let config = UIImage.SymbolConfiguration(font: UIFont.preferredFont(forTextStyle: .title1))
        let imageView = UIImageView(image: .init(systemName: "exclamationmark.triangle.fill", withConfiguration: config))
        imageView.tintColor = .secondaryLabel
        imageView.contentMode = .scaleAspectFit
        return imageView
    }()

    private lazy var textLabel: UILabel = {
        let textLabel = UILabel()
        textLabel.adjustsFontForContentSizeCategory = true
        textLabel.font = UIFont.preferredFont(forTextStyle: .body)
        textLabel.textColor = .secondaryLabel
        textLabel.textAlignment = .center
        textLabel.numberOfLines = 0
        return textLabel
    }()

    private lazy var button: UIButton = {
        var buttonConfig = UIButton.Configuration.borderless()
        buttonConfig.title = NSLocalizedString("RETRY")
        buttonConfig.image = .init(systemName: "arrow.clockwise")
        buttonConfig.imagePadding = 6
        buttonConfig.imagePlacement = .leading
        buttonConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        let button = UIButton(configuration: buttonConfig)
        button.isHidden = true
        button.addTarget(self, action: #selector(retryPressed), for: .touchUpInside)
        return button
    }()

    private lazy var loadingIndicator: UIActivityIndicatorView = {
        let view = UIActivityIndicatorView()
        view.isHidden = true
        return view
    }()

    override init(frame: CGRect = .zero) {
        super.init(frame: frame)
        configure()
        constrain()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure() {
        stackView.addArrangedSubview(imageView)
        stackView.addArrangedSubview(textLabel)
        stackView.addArrangedSubview(button)
        stackView.addArrangedSubview(loadingIndicator)

        addSubview(stackView)
    }

    func constrain() {
        stackView.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            stackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),

            loadingIndicator.widthAnchor.constraint(equalTo: widthAnchor) // fixes incorrect retry button width
        ])
    }

    private var retryAvailable = false

    func setError(_ error: Error?) {
        textLabel.text = error?.aidokuDescription() ?? NSLocalizedString("UNKNOWN_ERROR")

        retryAvailable = false
        if onRetry != nil, let error = error as? SourceError {
            if case .unimplemented = error {
                retryAvailable = false
            } else {
                retryAvailable = true
            }
        }
        button.isHidden = !retryAvailable || loadingIndicator.isAnimating
    }

    private var visibilityGeneration = UUID()

    func show(animated: Bool = true) {
        // Invalidate a pending hide even while it still reports isHidden == false.
        visibilityGeneration = UUID()
        let wasHidden = isHidden
        isHidden = false
        if animated {
            if wasHidden { alpha = 0 }
            UIView.animate(
                withDuration: CATransaction.animationDuration(),
                delay: 0,
                options: [.beginFromCurrentState]
            ) {
                self.alpha = 1
            }
        } else {
            layer.removeAllAnimations()
            alpha = 1
        }
    }

    func hide(animated: Bool = true) {
        visibilityGeneration = UUID()
        let generation = visibilityGeneration
        guard !isHidden else { return }
        if animated {
            UIView.animate(
                withDuration: CATransaction.animationDuration(),
                delay: 0,
                options: [.beginFromCurrentState]
            ) {
                self.alpha = 0
            } completion: { [weak self] _ in
                guard let self, self.visibilityGeneration == generation else { return }
                self.isHidden = true
                self.alpha = 1
            }
        } else {
            layer.removeAllAnimations()
            isHidden = true
            alpha = 1
        }
    }

    @objc private func retryPressed() {
        guard retryAvailable, !loadingIndicator.isAnimating else { return }
        if let onRetry {
            button.isHidden = true
            loadingIndicator.isHidden = false
            loadingIndicator.startAnimating()
            Task {
                await onRetry()
                loadingIndicator.stopAnimating()
                loadingIndicator.isHidden = true
                button.isHidden = !retryAvailable || self.onRetry == nil
            }
        }
    }
}

//
//  ErrorView.swift
//  Aidoku
//
//  Created by Skitty on 10/13/23.
//

import AidokuRunner
import SwiftUI
import Wasm3

// source error warning triangle with associated text and retry button if applicable
struct ErrorView: View {
    let error: Error
    var restart: (() async throws -> Void)?
    var retry: (() async -> Void)?

    @State private var loading = false

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title.weight(.semibold))
                .foregroundStyle(.secondary)

            Group {
                let text = error.aidokuDescription()
                Text(text)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)

            if let retry {
                if let error = error as? SourceError,
                   case .unimplemented = error {
                    // don't show retry button: the source
                    // does not implement this at all
                } else if let restart, let error = error as? Wasm3Error,
                          case .trap = error {
                    retryButton(title: NSLocalizedString("RESTART")) {
                        do {
                            try await restart()
                            await retry()
                        } catch {
                            LogManager.logger.error("Failed to restart source: \(error)")
                        }
                    }
                } else if let restart, let error = error as? Wasm3Error,
                          case .runtimeDisabled = error {
                    retryButton(title: NSLocalizedString("RESTART")) {
                        do {
                            try await restart()
                            await retry()
                        } catch {
                            LogManager.logger.error("Failed to restart source: \(error)")
                        }
                    }
                } else {
                    // every other failure (network, decoding,
                    // timeout, ...) is retryable: previously
                    // only SourceError got a button, and a
                    // plain URLError left the error page as
                    // a dead end with no way to retry
                    retryButton(action: retry)
                }
            }
        }
    }

    @ContentBuilder
    func retryButton(title: String = NSLocalizedString("RETRY"), action: @escaping () async -> Void) -> some View {
        HStack {
            if loading {
                ProgressView().progressViewStyle(.circular)
            } else {
                Button {
                    withAnimation {
                        loading = true
                    }
                    Task {
                        await action()
                        withAnimation {
                            loading = false
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.body.weight(.medium))
                        Text(title)
                    }
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.top, 4)
    }
}

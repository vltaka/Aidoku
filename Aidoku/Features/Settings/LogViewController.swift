//
//  LogViewController.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 5/24/22.
//

import UIKit

class LogViewController: UIViewController {
    private let textView = UITextView()
    // only ever touched on the main actor: consumeStream,
    // loadLog and clearLog are all main-actor isolated
    private var entries: [LogEntry] = []

    private var logTask: Task<Void, Never>?

    deinit {
        logTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        title = NSLocalizedString("LOGS")

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: NSLocalizedString("CLEAR"),
            style: .plain,
            target: self,
            action: #selector(clearLog)
        )

        textView.attributedText = NSAttributedString(string: "Log is empty")
        textView.font = UIFont(name: "Menlo", size: 12)
        textView.textColor = .label
        textView.isEditable = false
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)

        textView.topAnchor.constraint(equalTo: view.topAnchor).isActive = true
        textView.bottomAnchor.constraint(equalTo: view.bottomAnchor).isActive = true
        textView.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
        textView.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true

        startLogTask()
    }

    private func startLogTask() {
        // weak self: the stream loop must not keep this
        // controller alive after it is popped
        logTask = Task { [weak self] in
            await self?.consumeStream()
        }
    }

    @MainActor
    private func consumeStream() async {
        // snapshot and stream registration are one actor
        // turn in the store, so nothing is lost or doubled
        // between the initial entries and the live ones
        let (snapshot, stream) = await LogManager.logger.store.snapshotAndStream()
        guard !Task.isCancelled else { return }
        entries = snapshot
        loadLog()
        for await entry in stream {
            guard !Task.isCancelled else { return }
            entries.append(entry)
            if entries.count > LogStore.maxEntries {
                // mirror the store's bound instead of growing
                // the text view forever; rebuild in a batch
                entries.removeFirst(entries.count - LogStore.maxEntries / 2)
                loadLog()
            } else {
                logEntry(entry: entry)
            }
        }
    }

    @MainActor
    func loadLog() {
        textView.attributedText = NSMutableAttributedString()
        entries.forEach { logEntry(entry: $0) }
    }

    @MainActor
    func logEntry(entry: LogEntry) {
        if let string = textView.attributedText.mutableCopy() as? NSMutableAttributedString {
            switch entry.type {
                case .default:
                    break
                case .info:
                    string.append(NSAttributedString(string: "[INFO] ", attributes: [.foregroundColor: UIColor.systemBlue]))
                case .debug:
                    string.append(NSAttributedString(string: "[DEBUG] ", attributes: [.foregroundColor: UIColor.label]))
                case .warning:
                    string.append(NSAttributedString(string: "[WARN] ", attributes: [.foregroundColor: UIColor.systemYellow]))
                case .error:
                    string.append(NSAttributedString(string: "[ERROR] ", attributes: [.foregroundColor: UIColor.systemRed]))
            }
            string.append(NSAttributedString(string: entry.message + "\n", attributes: [.foregroundColor: UIColor.label]))
            string.addAttributes([.font: UIFont(name: "Menlo", size: 12) as Any], range: NSRange(location: 0, length: string.length))
            textView.attributedText = string
        }
    }

    @objc func clearLog() {
        // cancel first so entries already yielded by the
        // stream but not yet consumed cannot reappear after
        // the clear; the restarted task snapshots the
        // post-clear store
        logTask?.cancel()
        entries = []
        textView.attributedText = NSMutableAttributedString()
        logTask = Task { [weak self] in
            await LogManager.logger.clear()
            guard let self, !Task.isCancelled else { return }
            await self.consumeStream()
        }
    }
}

//
//  LogViewController.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 5/24/22.
//

import UIKit

class LogViewController: UIViewController {
    private let textView = UITextView()
    private var entries: [LogEntry] = []

    private var logTask: Task<Void, Never>?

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

        observeLog()
    }

    private func observeLog(clearing: Bool = false) {
        logTask?.cancel()
        logTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let (entries, stream) = await LogManager.logger.store.snapshotAndStream(clearing: clearing)
            guard !Task.isCancelled else { return }
            self?.entries = entries
            self?.loadLog()
            for await entry in stream {
                guard !Task.isCancelled else { break }
                self?.append(entry: entry)
            }
        }
    }

    deinit {
        logTask?.cancel()
    }

    func loadLog() {
        let text = NSMutableAttributedString(string: "")
        for entry in entries {
            text.append(attributedEntry(entry))
        }
        textView.attributedText = text
    }

    private func append(entry: LogEntry) {
        entries.append(entry)
        if entries.count > LogStore.maximumStoredEntries {
            entries.removeFirst(entries.count - LogStore.maximumStoredEntries * 9 / 10)
            loadLog()
        } else {
            logEntry(entry: entry)
        }
    }

    @MainActor
    func logEntry(entry: LogEntry) {
        textView.textStorage.append(attributedEntry(entry))
    }

    private func attributedEntry(_ entry: LogEntry) -> NSAttributedString {
        let string = NSMutableAttributedString(string: "")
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
        let font = UIFont(name: "Menlo", size: 12) ?? UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        string.addAttributes([.font: font], range: NSRange(location: 0, length: string.length))
        return string
    }

    @objc func clearLog() {
        entries = []
        textView.attributedText = NSMutableAttributedString()
        observeLog(clearing: true)
    }
}

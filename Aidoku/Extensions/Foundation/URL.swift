//
//  URL.swift
//  Aidoku
//
//  Created by Skitty on 6/17/22.
//

import Foundation

extension URL {
    var queryParameters: [String: String]? {
        get {
            guard
                let components = URLComponents(url: self, resolvingAgainstBaseURL: true),
                let queryItems = components.queryItems
            else { return nil }
            return queryItems.reduce(into: [String: String]()) { result, item in
                result[item.name] = item.value
            }
        }
        set {
            var components = URLComponents(url: self, resolvingAgainstBaseURL: true)
            components?.queryItems = newValue?.map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
            if let url = components?.url {
                self = url
            }
        }
    }
}

extension URL {
    func toAidokuFileUrl() -> URL? {
        guard scheme == "aidoku-image" else { return nil }
        // aidoku-image:///Local/<folder>/cover.jpg — rebuild the
        // file url component by component under Documents. The
        // stored string is percent-encoded and the folder may
        // contain spaces/CJK; pathComponents hands back decoded
        // components, so appending them one by one is exact
        // (appending the whole "/Local/..." string relied on
        // leading-slash handling and broke on some names)
        var components = pathComponents.filter { $0 != "/" }
        if let host, !host.isEmpty {
            components.insert(host, at: 0)
        }
        guard !components.isEmpty else { return nil }
        return components.reduce(FileManager.default.documentDirectory) {
            $0.appendingPathComponent($1)
        }
    }

    func toAidokuImageUrl() -> URL? {
        guard isFileURL else { return nil }
        // remove documents directory from the path; the same
        // folder can be spelled /var/... or /private/var/...
        // depending on which api produced the url, and a plain
        // prefix check then failed, leaving the manga with no
        // cover at all (local files showed white covers)
        func normalized(_ path: String) -> String {
            path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
        }
        let documentsPath = normalized(FileManager.default.documentDirectory.path)
        let filePath = normalized(path)
        guard filePath.hasPrefix(documentsPath + "/") else { return nil }
        let relativePath = String(filePath.dropFirst(documentsPath.count))
        // percent-encode (folder names may contain spaces/CJK)
        // so URL(string:) can always parse the stored cover
        let encoded = relativePath.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed
        ) ?? relativePath
        return URL(string: "aidoku-image://\(encoded)")
    }
}

extension URL {
    var domain: String? {
        let host = if #available(iOS 16.0, macOS 13.0, *) {
            host(percentEncoded: false)
        } else {
            host
        }
        if let host, host.hasPrefix("www.") {
            return String(host.dropFirst(4))
        } else {
            return host
        }
    }

    var percentEncodedPath: String {
        if #available(iOS 16.0, macOS 13.0, *) {
            path(percentEncoded: true)
        } else {
            path
        }
    }
}

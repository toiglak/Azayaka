//
//  Updates.swift
//  Azayaka
//
//  Created by Martin Persson on 2024-04-15.
//

import Foundation
import AppKit

class Updates {
    private var updateVersion: String?
    private let RELEASE_URL = "https://github.com/Mnpn/Azayaka/releases/tag/v"
    private let GHAPI_RELEASES_URL = "https://api.github.com/repos/Mnpn/Azayaka/releases"
    var updateURL: String? {
        guard let version = updateVersion else { return nil }
        return RELEASE_URL + version
    }

    func createUpdateNotice() -> NSMenuItem? {
        var updateNotice: NSMenuItem? = nil
        if UserDefaults.standard.bool(forKey: Preferences.kUpdateCheck),
           let version = updateVersion,
           version != Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            updateNotice = NSMenuItem(title: String(format: "Update to %@…".local, version), action: #selector(openUpdatePage), keyEquivalent: "")
        }
        return updateNotice
    }

    func checkForUpdates() {
        guard let url = URL(string: GHAPI_RELEASES_URL) else { return }
        let task = URLSession.shared.dataTask(with: url) { [weak self] (data, response, error) -> Void in
            guard error == nil, let jsonResponse = data else { return }
            do {
                let releaseData = try JSONDecoder().decode([FailableDecodable<GHRelease>].self, from: jsonResponse).compactMap { $0.base }
                if let tagName = releaseData.first?.tag_name, !tagName.isEmpty {
                    let cleanedTag = tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
                    self?.updateVersion = cleanedTag
                }
            } catch {
                print("update check failed: " + error.localizedDescription)
            }
        }
        task.resume()
    }

    @objc private func openUpdatePage() { } // erhm..

    // https://stackoverflow.com/a/46369152
    struct FailableDecodable<Base : Decodable> : Decodable {
        let base: Base?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            self.base = try? container.decode(Base.self)
        }
    }
}

/*
 * File: UpdateChecker.swift
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2025-2026 Cmalf-Labs
 *
 * This file is part of EdgeLightBar.
 *
 * EdgeLightBar is free software: you can redistribute it and/or modify it
 * under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * EdgeLightBar is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
 * See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import Foundation
import AppKit

/// GitHub-Releases update checker, modeled on CryptoBar's Updater.swift
/// (same api.github.com/repos/<owner>/<repo>/releases/latest endpoint and
/// DMG asset picking). Differences for EdgeLightBar: it never installs
/// silently and never replaces /Applications itself — EdgeLightBar is
/// sandboxed, so hdiutil/ditto self-install (CryptoBar's approach) would
/// be blocked anyway. It downloads the DMG and opens it; the user drags
/// the app in. Requires App Sandbox "Outgoing Connections (Client)".
@MainActor
final class UpdateChecker {

    static let shared = UpdateChecker()

    private let owner = "Cmalf-Labs"
    private let repo = "EdgeLightBar"

    private enum Keys {
        static let autoCheck = "autoCheckForUpdates"
        static let lastCheck = "lastUpdateCheckDate"
    }

    private var checkInFlight = false
    private var dailyTimer: Timer?

    var autoCheckEnabled: Bool {
        get {
            // Default ON for new installs.
            UserDefaults.standard.object(forKey: Keys.autoCheck) as? Bool ?? true
        }
        set { UserDefaults.standard.set(newValue, forKey: Keys.autoCheck) }
    }

    private var lastCheckDate: Date? {
        get { UserDefaults.standard.object(forKey: Keys.lastCheck) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: Keys.lastCheck) }
    }

    private init() {}

    // MARK: - Scheduling

    /// Call once at launch. Checks immediately if the last check is
    /// older than a day, then re-checks every 24h while running.
    func startAutomaticChecks() {
        dailyTimer?.invalidate()
        dailyTimer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkIfDue()
            }
        }
        checkIfDue()
    }

    private func checkIfDue() {
        guard autoCheckEnabled else { return }
        if let last = lastCheckDate, Date().timeIntervalSince(last) < 24 * 60 * 60 {
            return
        }
        check(userInitiated: false)
    }

    // MARK: - Check

    func check(userInitiated: Bool) {
        guard !checkInFlight else { return }
        checkInFlight = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.checkInFlight = false }
            do {
                let release = try await self.fetchLatestRelease()
                self.lastCheckDate = Date()
                let current = Self.currentVersion
                if Self.isVersion(release.version, newerThan: current) {
                    self.presentUpdateAvailable(release, current: current)
                } else if userInitiated {
                    self.presentUpToDate(current: current)
                }
            } catch {
                if userInitiated {
                    self.presentCheckFailed(error)
                }
                // Automatic checks fail silently (offline, rate limit…).
            }
        }
    }

    // MARK: - GitHub API

    private struct Release {
        let version: String      // tag without leading "v"
        let name: String
        let notes: String
        let pageURL: URL
        let dmgURL: URL?
    }

    private struct GHRelease: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let assets: [Asset]

        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
    }

    private func fetchLatestRelease() async throws -> Release {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("EdgeLightBar-Updater", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            // 404 from releases/latest simply means no release has been
            // published yet — that is "up to date", not an error.
            if http.statusCode == 404 {
                throw NSError(domain: "UpdateChecker", code: 404,
                              userInfo: [NSLocalizedDescriptionKey:
                                "No releases have been published yet."])
            }
            throw NSError(domain: "UpdateChecker", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "GitHub returned HTTP \(http.statusCode)."])
        }
        let gh = try JSONDecoder().decode(GHRelease.self, from: data)
        guard let pageURL = URL(string: gh.html_url) else {
            throw NSError(domain: "UpdateChecker", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Invalid release URL."])
        }
        let dmg = gh.assets.first { $0.name.lowercased().hasSuffix(".dmg") }
            .flatMap { URL(string: $0.browser_download_url) }
        return Release(
            version: Self.normalizedVersion(gh.tag_name),
            name: gh.name ?? gh.tag_name,
            notes: gh.body ?? "",
            pageURL: pageURL,
            dmgURL: dmg
        )
    }

    // MARK: - Version compare ("1.0" / "1.1" / "v1.10.2" style)

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func normalizedVersion(_ raw: String) -> String {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.hasPrefix("v") || v.hasPrefix("V") { v.removeFirst() }
        return v
    }

    /// Numeric component-wise compare: 1.10 > 1.9, 1.1 == 1.1.0.
    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = normalizedVersion(candidate).split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let b = normalizedVersion(current).split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: - UI

    private func presentUpdateAvailable(_ release: Release, current: String) {
        let alert = NSAlert()
        alert.messageText = "EdgeLightBar \(release.version) is available"
        var info = "You have version \(current). Download the new version from GitHub Releases."
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            info += "\n\n" + String(notes.prefix(600))
        }
        alert.informativeText = info
        alert.alertStyle = .informational
        if release.dmgURL != nil {
            alert.addButton(withTitle: "Download DMG")
        }
        alert.addButton(withTitle: "Open Release Page")
        alert.addButton(withTitle: "Later")

        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }

        let response = alert.runModal()
        let firstTitle = alert.buttons.first?.title
        if response == .alertFirstButtonReturn, firstTitle == "Download DMG", let dmg = release.dmgURL {
            downloadAndOpenDMG(dmg)
        } else if response == .alertFirstButtonReturn || response == .alertSecondButtonReturn {
            // "Open Release Page" is first when there is no DMG asset,
            // second when there is.
            if firstTitle == "Open Release Page" || response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(release.pageURL)
            }
        }
    }

    private func presentUpToDate(current: String) {
        let alert = NSAlert()
        alert.messageText = "You're up to date"
        alert.informativeText = "EdgeLightBar \(current) is the latest version."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        alert.runModal()
    }

    private func presentCheckFailed(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Couldn't check for updates"
        // A DNS/hostname failure inside the sandbox almost always means
        // the Outgoing Connections entitlement is missing; say so instead
        // of surfacing the raw system message.
        if (error as NSError).code == NSURLErrorCannotFindHost
            || (error as NSError).code == NSURLErrorNotConnectedToInternet {
            alert.informativeText = "EdgeLightBar could not reach GitHub. "
                + "Check your internet connection and try again."
        } else {
            alert.informativeText = error.localizedDescription
        }
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        alert.runModal()
    }

    private func downloadAndOpenDMG(_ url: URL) {
        Task { @MainActor [weak self] in
            do {
                let (tmpURL, _) = try await URLSession.shared.download(from: url)
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent(url.lastPathComponent)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmpURL, to: dest)
                NSWorkspace.shared.open(dest)
            } catch {
                self?.presentCheckFailed(error)
            }
        }
    }
}

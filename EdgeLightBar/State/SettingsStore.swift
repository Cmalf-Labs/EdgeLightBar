/*
 * File: SettingsStore.swift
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

final class SettingsStore {

    struct Keys {
        static let isLightOn = "isLightOn"
        static let brightness = "brightness"
        static let colorTemperature = "colorTemperature"
        static let useAllMonitors = "useAllMonitors"
        static let currentMonitorIndex = "currentMonitorIndex"
        static let excludeFromCapture = "excludeFromCapture"

        // NeonLight Fun
        static let neonEnabled = "neonEnabled"
        static let neonPreset = "neonPreset"   // 0=blue,1=purple,2=gold
        static let neonMode = "neonMode"       // 0=static,1=blink,2=move
    }

    enum NeonPreset: Int {
        case blue = 0
        case purple = 1
        case gold = 2
    }

    enum NeonMode: Int {
        case `static` = 0
        case blink = 1
        case move = 2
    }

    private let defaults: UserDefaults

    // Coalesced-save state: property sets only mark dirty and schedule
    // one write on the next main-runloop pass, so a slider drag doesn't
    // write all 9 keys per tick. save() flushes synchronously.
    private var savePending = false

    var isLightOn: Bool { didSet { scheduleSave() } }
    var brightness: Double {
        didSet {
            // NaN/±∞ would slip through min/max clamping and poison
            // every later read; fall back to the previous value.
            brightness = brightness.isFinite
                ? Self.clamp(brightness, 0.10, 1.00)
                : (oldValue.isFinite ? oldValue : 0.55)
            scheduleSave()
        }
    }
    var colorTemperature: Double {
        didSet {
            colorTemperature = colorTemperature.isFinite
                ? Self.clamp(colorTemperature, 3000, 9000)
                : (oldValue.isFinite ? oldValue : 6500)
            scheduleSave()
        }
    }
    var useAllMonitors: Bool { didSet { scheduleSave() } }
    var currentMonitorIndex: Int { didSet { currentMonitorIndex = max(0, currentMonitorIndex); scheduleSave() } }
    var excludeFromCapture: Bool { didSet { scheduleSave() } }

    // NeonLight Fun
    var neonEnabled: Bool { didSet { scheduleSave() } }
    var neonPresetRaw: Int { didSet { neonPresetRaw = max(0, min(neonPresetRaw, 2)); scheduleSave() } }
    var neonModeRaw: Int { didSet { neonModeRaw = max(0, min(neonModeRaw, 2)); scheduleSave() } }

    var neonPreset: NeonPreset {
        get { NeonPreset(rawValue: neonPresetRaw) ?? .blue }
        set { neonPresetRaw = newValue.rawValue }
    }

    var neonMode: NeonMode {
        get { NeonMode(rawValue: neonModeRaw) ?? .static }
        set { neonModeRaw = newValue.rawValue }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        self.isLightOn = defaults.object(forKey: Keys.isLightOn) as? Bool ?? false
        self.brightness = Self.sanitized(
            defaults.object(forKey: Keys.brightness) as? Double ?? 0.55,
            fallback: 0.55, 0.10, 1.00
        )
        self.colorTemperature = Self.sanitized(
            defaults.object(forKey: Keys.colorTemperature) as? Double ?? 6500,
            fallback: 6500, 3000, 9000
        )
        self.useAllMonitors = defaults.object(forKey: Keys.useAllMonitors) as? Bool ?? false
        self.currentMonitorIndex = max(0, defaults.object(forKey: Keys.currentMonitorIndex) as? Int ?? 0)
        self.excludeFromCapture = defaults.object(forKey: Keys.excludeFromCapture) as? Bool ?? false

        // Neon defaults (clamped on load too, same as in didSet, so a
        // hand-edited / future-version defaults value can't leak an
        // out-of-range raw value into save()).
        self.neonEnabled = defaults.object(forKey: Keys.neonEnabled) as? Bool ?? false
        self.neonPresetRaw = max(0, min(defaults.object(forKey: Keys.neonPreset) as? Int ?? 0, 2))
        self.neonModeRaw = max(0, min(defaults.object(forKey: Keys.neonMode) as? Int ?? 0, 2))
    }

    /// Synchronous flush: cancels any pending coalesced write and writes
    /// all keys now. Safe to call from applicationWillTerminate.
    func save() {
        savePending = false
        writeAll()
    }

    private func scheduleSave() {
        guard !savePending else { return }
        savePending = true
        DispatchQueue.main.async { [weak self] in
            // The main dispatch queue is the MainActor executor.
            MainActor.assumeIsolated {
                guard let self, self.savePending else { return }
                self.savePending = false
                self.writeAll()
            }
        }
    }

    private func writeAll() {
        defaults.set(isLightOn, forKey: Keys.isLightOn)
        defaults.set(brightness, forKey: Keys.brightness)
        defaults.set(colorTemperature, forKey: Keys.colorTemperature)
        defaults.set(useAllMonitors, forKey: Keys.useAllMonitors)
        defaults.set(currentMonitorIndex, forKey: Keys.currentMonitorIndex)
        defaults.set(excludeFromCapture, forKey: Keys.excludeFromCapture)

        defaults.set(neonEnabled, forKey: Keys.neonEnabled)
        defaults.set(neonPresetRaw, forKey: Keys.neonPreset)
        defaults.set(neonModeRaw, forKey: Keys.neonMode)
    }

    private static func clamp<T: Comparable>(_ value: T, _ minValue: T, _ maxValue: T) -> T {
        min(max(value, minValue), maxValue)
    }

    /// Clamp that also rejects NaN/±∞ (e.g. a poisoned defaults value),
    /// which plain min/max would pass through unchanged.
    private static func sanitized(_ value: Double, fallback: Double,
                                  _ minValue: Double, _ maxValue: Double) -> Double {
        value.isFinite ? clamp(value, minValue, maxValue) : fallback
    }
}

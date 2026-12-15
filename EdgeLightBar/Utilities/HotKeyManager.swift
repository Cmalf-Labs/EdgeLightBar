/*
 * File: HotKeyManager.swift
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

import Carbon
import Foundation

/// Registers one global hotkey — Control + Option + Command + L — using the
/// Carbon Event Manager (`RegisterEventHotKey`).
///
/// Carbon hotkeys need no Accessibility/Input Monitoring permission and work
/// in a sandboxed app, unlike `NSEvent` global monitors or event taps.
///
/// Threading: the project defaults to `@MainActor` isolation, so this type
/// opts out with `nonisolated` — the Carbon callback is a plain C function
/// and cannot be actor-isolated. In practice everything here is confined to
/// the main thread: `start()`/`stop()` must be called on the main thread
/// (StatusBarController does), Carbon delivers hotkey events on the main run
/// loop, and the handler itself is `@MainActor` and invoked via a hop.
nonisolated final class HotKeyManager {

    /// Control + Option + Command + L. Key code 37 is `kVK_ANSI_L`.
    private static let keyCode = UInt32(kVK_ANSI_L)
    private static let modifiers = UInt32(controlKey | optionKey | cmdKey)

    /// Four-character signature 'ELB1' (0x45 0x4C 0x42 0x31) plus an id,
    /// identifying this hotkey to Carbon.
    private static let hotKeyID = EventHotKeyID(signature: OSType(0x454C_4231), id: 1)

    private let handler: @MainActor () -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    init(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    deinit {
        stop()
    }

    /// Installs the event handler and registers the hotkey.
    /// Idempotent: calling it while already registered is a no-op.
    /// Returns `false` if Carbon refuses (e.g. another app already owns the
    /// same combination), in which case nothing is left installed.
    @discardableResult
    func start() -> Bool {
        guard hotKeyRef == nil else { return true }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        // Unretained: `stop()`/`deinit` removes the handler before this
        // object can go away, so the pointer never dangles.
        let userData = Unmanaged.passUnretained(self).toOpaque()

        var installedHandler: EventHandlerRef?
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyEventHandler,
            1,
            &eventType,
            userData,
            &installedHandler
        )
        guard installStatus == noErr, let installedHandler else { return false }
        eventHandlerRef = installedHandler

        var registeredHotKey: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            Self.keyCode,
            Self.modifiers,
            Self.hotKeyID,
            GetApplicationEventTarget(),
            0,
            &registeredHotKey
        )
        guard registerStatus == noErr, let registeredHotKey else {
            RemoveEventHandler(installedHandler)
            eventHandlerRef = nil
            return false
        }
        hotKeyRef = registeredHotKey
        return true
    }

    /// Unregisters the hotkey and removes the event handler. Idempotent.
    func stop() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    /// Called from the C callback on the main run loop; hops to the main
    /// actor before running the handler.
    fileprivate func fire() {
        let handler = self.handler
        Task { @MainActor in
            handler()
        }
    }
}

/// Carbon event-handler callback. Must stay a nonisolated, capture-free
/// C-convention function; the manager arrives via `userData`.
private nonisolated func hotKeyEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    if let event, GetEventKind(event) != UInt32(kEventHotKeyPressed) {
        return OSStatus(eventNotHandledErr)
    }
    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    manager.fire()
    return noErr
}

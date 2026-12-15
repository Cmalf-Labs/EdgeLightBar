/*
 * File: DonateView.swift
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

import SwiftUI
import AppKit

// MARK: - Donation data
//
// Mirrors CryptoBar's SupportViewStandalone so the QR assets copied from
// CryptoBar (qr_binance / qr_bybit / qr_solana / qr_evm) always match the
// address shown under them. NOTE: the Solana address here differs from
// the one in EdgeLightBar's README (SoLMyRa3...); the QR encodes this
// one. Keep both in sync when either changes.
enum DonationData {
    static let binancePayID = "96771283"
    static let bybitPayID = "117943952"
    static let solanaAddress = "CMALF2xvsZPE6ygTnQgj25pCjdDryewYJWXpRw4fqfM3"
    static let evmAddress = "0xbeD69b650fDdB6FBB528B0fF7a15C24DcAd87FC4"
}

// MARK: - Window Controller

final class DonateWindowController: NSWindowController {

    private let panel: NSPanel = {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 680),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        // Same as About: NSPanel hides on deactivate by default, and as
        // an LSUIElement menu bar app we are rarely the active app.
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        return p
    }()

    init() {
        panel.contentViewController = NSHostingController(rootView: DonateView())
        super.init(window: panel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        guard let w = window else { return }
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        w.center()
        w.makeKeyAndOrderFront(nil)
    }
}

// MARK: - SwiftUI View (CryptoBar SupportViewStandalone design)

struct DonateView: View {
    enum PayTab: String, CaseIterable, Identifiable {
        case binance = "Binance Pay"
        case bybit   = "Bybit Pay"
        case solana  = "Solana"
        case evm     = "EVM"
        var id: String { rawValue }
    }

    @State private var tab: PayTab = .binance
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("If you enjoy using EdgeLightBar please consider a donation to help development of the app.")
                .font(.callout)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 550)
                .padding(6)
                .background(Color.blue.opacity(0.1))
                .cornerRadius(6)
                .frame(maxWidth: .infinity, alignment: .center)

            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.blue.opacity(0.1))
                Picker("", selection: $tab) {
                    ForEach(PayTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(8)
            }
            .padding(.horizontal, 12)

            Group {
                switch tab {
                case .binance:
                    payCard(title: "Scan with Binance App to Donate",
                            qrAsset: "qr_binance",
                            label: "Binance Pay ID",
                            value: DonationData.binancePayID)
                case .bybit:
                    payCard(title: "Scan with Bybit App to Donate",
                            qrAsset: "qr_bybit",
                            label: "Bybit Pay ID",
                            value: DonationData.bybitPayID)
                case .solana:
                    payCard(title: "Solana",
                            qrAsset: "qr_solana",
                            label: "SOL Address",
                            value: DonationData.solanaAddress)
                case .evm:
                    payCard(title: "EVM",
                            qrAsset: "qr_evm",
                            label: "EVM Address",
                            value: DonationData.evmAddress)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) {
            if copied {
                Text("Copied!")
                    .font(.caption).bold()
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.ultraThickMaterial, in: Capsule())
                    .padding(.trailing, 24).padding(.bottom, 28)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: copied)
    }

    @ViewBuilder
    private func payCard(title: String, qrAsset: String, label: String, value: String) -> some View {
        VStack(spacing: 14) {
            Text(title).font(.title3).fontWeight(.semibold)

            ZStack {
                RoundedRectangle(cornerRadius: 20)
                    .fill(Color.secondary.opacity(0.08))
                if NSImage(named: qrAsset) != nil {
                    Image(qrAsset)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 300, height: 300)
                        .cornerRadius(12)
                        .padding(18)
                        .accessibilityLabel("\(title) QR code")
                } else {
                    // Asset not copied into Assets.xcassets yet: keep the
                    // layout and the copyable address instead of a blank.
                    VStack(spacing: 8) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 64))
                            .foregroundStyle(.secondary)
                        Text("QR image missing (\(qrAsset))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 300, height: 300)
                    .padding(18)
                }
            }
            .frame(maxWidth: 380, maxHeight: 380)

            HStack(spacing: 10) {
                Text("\(label):").font(.callout).foregroundColor(.secondary)
                Text(value)
                    .font(.callout)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("Copy \(label)")
            }
            .padding(.horizontal, 6)
        }
    }
}

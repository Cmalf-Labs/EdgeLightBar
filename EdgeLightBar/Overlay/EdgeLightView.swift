/*
 * File: EdgeLightView.swift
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

import AppKit
import QuartzCore

final class EdgeLightView: NSView {

    var contentInsets: NSEdgeInsets = .zero {
        didSet {
            guard !Self.insetsEqual(contentInsets, oldValue) else { return }
            needsLayout = true
        }
    }

    // MARK: - Ring geometry (native-like, size-proportional)
    //
    // Apple's Edge Light band hugs the display edges with a corner
    // radius close to the display's own, and its brightness slider
    // widens/narrows the band, not just its opacity. The constants
    // below reproduce that: everything derives from the display's
    // smaller dimension, anchored to the previous hand-tuned look
    // (99pt stroke on a 1080pt-min-dimension display, i.e. 1920x1080
    // at 1x / 3840x2160 at 2x), so the ring keeps the same visual
    // proportion on a 13" laptop, 24" 1080p, 27" 1440p, ultrawide
    // and portrait displays alike.
    //
    // The visible band is the donut mask between the outer path
    // (inset `half + outerInset` from the screen edge) and the inner
    // hole (inset `thickness + holePadding + outerInset`), i.e.
    // `half + holePadding` wide. outerInset/holePadding/feather/
    // bloom/shadow all scale with thickness, preserving the exact
    // proportions of the original fixed-99pt design at any size.

    /// Stroke thickness the design was tuned at; all other metrics
    /// are expressed relative to it.
    private static let referenceThickness: CGFloat = 99
    private static let referenceMinDimension: CGFloat = 1080

    /// Base thickness for a display whose smaller side is `minDim`
    /// points. Clamped so tiny windows still read as a light band
    /// and huge displays don't get a cartoonishly thick ring.
    private static func baseThickness(minDimension minDim: CGFloat) -> CGFloat {
        min(max(referenceThickness * minDim / referenceMinDimension, 60), 150)
    }

    /// Brightness → width factor, like the native slider: 0.48x at
    /// minimum, 1.18x at maximum (≈117pt stroke / 73pt visible band
    /// on 1080p, slightly wider than the old fixed ring), ~0.87x at
    /// 50% so mid-brightness is clearly narrower than full.
    private static func widthFactor(brightness: Double) -> CGFloat {
        let b = min(max(brightness, 0), 1)
        return 0.48 + 0.70 * CGFloat(pow(b, 0.85))
    }

    /// Corner radius close to the display's own (native Edge Light
    /// is much squarer than the old 0.19-of-min-dimension pill).
    private static func cornerRadius(minDimension minDim: CGFloat) -> CGFloat {
        min(max(minDim * 0.04, 28), 72)
    }

    private let featherMultiplier: CGFloat = 1.22
    private let bloomMultiplier: CGFloat = 1.50

    /// Current effective stroke thickness; updated by
    /// updateAppearance (brightness) and layout (display size).
    private var effectiveThickness: CGFloat = EdgeLightView.referenceThickness
    /// Visible band width at the current thickness (mask donut).
    private var visibleBandWidth: CGFloat {
        (Self.referenceThickness / 2 + 12) * (effectiveThickness / Self.referenceThickness)
    }

    // Container + donut mask. The mask is a small layer tree: the
    // donut shape, plus a radial-gradient "hole" composited with
    // destinationOut that erases the ring around the mouse pointer
    // (native Edge Light recedes near the pointer so edge content
    // stays readable). The mask applies to everything inside
    // ringContainer, including the neon conic fill.
    private let ringContainer = CALayer()
    private let maskContainer = CALayer()
    private let ringMask = CAShapeLayer()
    private let pointerHole = CAGradientLayer()

    // Normal strokes (temperature / neon static)
    private let coreStroke = CAShapeLayer()
    private let featherStroke = CAShapeLayer()
    private let bloomStroke = CAShapeLayer()

    // Neon “3 sectors” layer, clipped by ringContainer.mask (donut even-odd)
    private let neonFillLayer = CAGradientLayer()

    // Layout cache: rebuildPaths is only needed when the size or the
    // insets actually changed (layout() also fires for origin moves,
    // backing-scale changes, etc.).
    private var lastLayoutSize: CGSize?
    private var lastLayoutInsets: NSEdgeInsets?
    private var lastLayoutThickness: CGFloat?
    private var lastContentsScale: CGFloat = 0

    // Pointer recession state. Monitors exist only while the view is
    // in a window (light on); see installPointerMonitors().
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var lastPointerPoint: CGPoint?
    private var pointerHoleOpacity: Float = 0

    // Last applied appearance, so slider ticks that only change
    // brightness/temperature update colors in place instead of
    // stopping/restarting the blink / neon-move animations (which
    // reset their phase on every tick).
    private struct AppliedState: Equatable {
        var brightness: Double
        var temperatureK: Double
        var neonEnabled: Bool
        var neonPreset: SettingsStore.NeonPreset
        var neonMode: SettingsStore.NeonMode

        enum EffectiveMode { case temperature, neonStatic, blink, move }
        var effectiveMode: EffectiveMode {
            guard neonEnabled else { return .temperature }
            switch neonMode {
            case .static: return .neonStatic
            case .blink: return .blink
            case .move: return .move
            }
        }
    }
    private var lastApplied: AppliedState?

    // Begin time of the running neon-move color cycle, so its keyframe
    // colors (which bake in brightness alpha) can be replaced mid-drag
    // without resetting the cycle phase.
    private var neonMoveBeginTime: CFTimeInterval?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        ringContainer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(ringContainer)

        // Donut mask + pointer hole (destinationOut erases the donut
        // around the pointer; opacity 0 = no recession).
        ringMask.fillRule = .evenOdd
        ringMask.fillColor = NSColor.black.cgColor
        maskContainer.addSublayer(ringMask)

        pointerHole.type = .radial
        pointerHole.startPoint = CGPoint(x: 0.5, y: 0.5)
        pointerHole.endPoint = CGPoint(x: 1.0, y: 1.0)
        pointerHole.colors = [
            NSColor.black.withAlphaComponent(1.0).cgColor,
            NSColor.black.withAlphaComponent(0.85).cgColor,
            NSColor.black.withAlphaComponent(0.0).cgColor
        ]
        pointerHole.locations = [0.0, 0.45, 1.0] as [NSNumber]
        pointerHole.compositingFilter = "destinationOut"
        pointerHole.opacity = 0
        maskContainer.addSublayer(pointerHole)

        ringContainer.mask = maskContainer

        // Neon fill (conic)
        neonFillLayer.type = .conic
        neonFillLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        neonFillLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        neonFillLayer.isHidden = true
        ringContainer.addSublayer(neonFillLayer)

        // Strokes
        [bloomStroke, featherStroke, coreStroke].forEach { s in
            s.fillColor = NSColor.clear.cgColor
            s.lineJoin = .round
            s.lineCap = .round
            ringContainer.addSublayer(s)
        }

        // Bloom defaults
        bloomStroke.shadowOpacity = 1
        bloomStroke.shadowRadius = 80
        bloomStroke.shadowOffset = .zero

        updateAppearance(
            brightness: 0.55,
            temperatureK: 6500,
            neonEnabled: false,
            neonPreset: .blue,
            neonMode: .static,
            animated: false
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        removePointerMonitors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateContentsScale()
        // Pointer tracking only while the light is on screen. The
        // window is closed (not just ordered out) on teardown, which
        // lands here with window == nil; deinit is the backstop.
        if window != nil {
            installPointerMonitors()
        } else {
            removePointerMonitors()
            setPointerHoleOpacity(0, animated: false)
            lastPointerPoint = nil
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        // Window moved between Retina and non-Retina displays.
        updateContentsScale()
    }

    /// The screen rect inside the (bleeding) overlay window.
    private var contentRect: CGRect {
        CGRect(
            x: contentInsets.left,
            y: contentInsets.bottom,
            width: bounds.width - contentInsets.left - contentInsets.right,
            height: bounds.height - contentInsets.top - contentInsets.bottom
        )
    }

    override func layout() {
        super.layout()
        updateContentsScale()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if ringContainer.frame != bounds { ringContainer.frame = bounds }
        if maskContainer.frame != bounds { maskContainer.frame = bounds }
        if ringMask.frame != bounds { ringMask.frame = bounds }
        if neonFillLayer.frame != bounds { neonFillLayer.frame = bounds }

        // Thickness depends on display size and brightness; a change
        // in either invalidates the cached paths.
        refreshEffectiveThickness()
        let size = bounds.size
        let insetsChanged = lastLayoutInsets
            .map { !Self.insetsEqual(contentInsets, $0) } ?? true
        if size != lastLayoutSize || insetsChanged
            || effectiveThickness != lastLayoutThickness {
            lastLayoutSize = size
            lastLayoutInsets = contentInsets
            lastLayoutThickness = effectiveThickness
            rebuildPaths()
        }

        CATransaction.commit()
    }

    /// Recompute effective thickness from the current content size
    /// and last applied brightness. Returns true if it changed
    /// enough to need new paths (>0.01pt).
    @discardableResult
    private func refreshEffectiveThickness() -> Bool {
        let b = contentRect
        let minDim = min(b.width, b.height)
        guard minDim > 0, minDim.isFinite else { return false }
        let brightness = lastApplied?.brightness ?? 0.55
        let thickness = Self.baseThickness(minDimension: minDim)
            * Self.widthFactor(brightness: brightness)
        guard abs(thickness - effectiveThickness) > 0.01 else { return false }
        effectiveThickness = thickness
        return true
    }

    private static func insetsEqual(_ a: NSEdgeInsets, _ b: NSEdgeInsets) -> Bool {
        a.top == b.top && a.left == b.left && a.bottom == b.bottom && a.right == b.right
    }

    /// Shape/gradient layers rasterize at contentsScale; without this
    /// they render at 1x and get upscaled (soft ring) on Retina.
    private func updateContentsScale() {
        guard let scale = window?.backingScaleFactor,
              scale > 0, scale != lastContentsScale else { return }
        lastContentsScale = scale
        layer?.contentsScale = scale
        for sub in [ringContainer, maskContainer, ringMask, pointerHole,
                    coreStroke, featherStroke,
                    bloomStroke, neonFillLayer] as [CALayer] {
            sub.contentsScale = scale
            sub.setNeedsDisplay()
        }
    }

    private func rebuildPaths() {
        let b = contentRect

        // All proportions scale with the effective thickness, so the
        // band looks identical in shape at any display size and any
        // brightness-driven width.
        let thickness = effectiveThickness
        let scale = thickness / Self.referenceThickness
        let outerInset = -45 * scale
        let holePadding = 12 * scale
        let half = thickness / 2
        let outerRect = b.insetBy(dx: half + outerInset, dy: half + outerInset)

        // Degenerate geometry (tiny / mid-disconnect display, insets
        // larger than the view): clear stale paths instead of feeding
        // CGPath a zero/negative-size rounded rect.
        guard b.width.isFinite, b.height.isFinite,
              outerRect.width > 0, outerRect.height > 0 else {
            ringMask.path = nil
            coreStroke.path = nil
            featherStroke.path = nil
            bloomStroke.path = nil
            bloomStroke.shadowPath = nil
            return
        }

        // Native-like squarer corners. Clamped to the outer rect only
        // matters for degenerate sizes.
        let minDim = min(b.width, b.height)
        let radius = min(Self.cornerRadius(minDimension: minDim),
                         outerRect.width / 2, outerRect.height / 2)
        let outerPath = CGPath(
            roundedRect: outerRect,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )

        let combined = CGMutablePath()
        combined.addPath(outerPath)

        let innerRect = b.insetBy(
            dx: thickness + holePadding + outerInset,
            dy: thickness + holePadding + outerInset
        )
        // On a very small display the hole vanishes; the mask is then
        // just the outer shape (ring fills the area) rather than an
        // invalid negative-size inner path.
        if innerRect.width > 0, innerRect.height > 0 {
            // Inner corner follows the outer one, reduced by part of
            // the band width so the band reads uniform around the
            // corner without going square (full subtraction would
            // clamp to 0 at native radius + wide band).
            let innerRadius = min(
                max(0, radius - visibleBandWidth * 0.45),
                innerRect.width / 2, innerRect.height / 2
            )
            let innerPath = CGPath(
                roundedRect: innerRect,
                cornerWidth: innerRadius,
                cornerHeight: innerRadius,
                transform: nil
            )
            combined.addPath(innerPath)
        }
        ringMask.path = combined

        coreStroke.path = outerPath
        featherStroke.path = outerPath
        bloomStroke.path = outerPath

        coreStroke.lineWidth = thickness
        featherStroke.lineWidth = thickness * featherMultiplier
        bloomStroke.lineWidth = thickness * bloomMultiplier
        bloomStroke.shadowRadius = 80 * scale

        bloomStroke.shadowPath = outerPath

        // Pointer hole sized off the visible band (~1.6x radius).
        let holeDiameter = visibleBandWidth * 3.2
        if pointerHole.bounds.size != CGSize(width: holeDiameter, height: holeDiameter) {
            pointerHole.bounds = CGRect(x: 0, y: 0,
                                        width: holeDiameter, height: holeDiameter)
        }
    }

    // MARK: - Public API

    func updateAppearance(brightness: Double,
                          temperatureK: Double,
                          neonEnabled: Bool,
                          neonPreset: SettingsStore.NeonPreset,
                          neonMode: SettingsStore.NeonMode,
                          animated: Bool) {

        let state = AppliedState(
            brightness: brightness,
            temperatureK: temperatureK,
            neonEnabled: neonEnabled,
            neonPreset: neonPreset,
            neonMode: neonMode
        )
        guard state != lastApplied else { return }
        let previous = lastApplied
        lastApplied = state

        // Brightness drives band WIDTH like the native slider (see
        // widthFactor), so a brightness change rebuilds the paths.
        // That is three CGPaths + line widths — cheap enough per
        // slider tick, and it touches neither the blink opacity
        // animation nor the neon-move color cycle, so their phase
        // survives the drag exactly as before.
        if refreshEffectiveThickness(), !bounds.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            lastLayoutThickness = effectiveThickness
            rebuildPaths()
            CATransaction.commit()
        }

        // Alpha curve, gentler than before now that width carries
        // most of the brightness change: low brightness is dimmer
        // AND narrower, full brightness never blows out. Floor of
        // 0.30 keeps the minimum setting visible as a faint band,
        // like the native slider's minimum.
        let b = min(max(brightness, 0), 1)
        let a = min(1.0, 0.30 + 0.70 * CGFloat(pow(b, 0.65)))

        // Same effective mode as last time (typical slider drag): update
        // colors only. Blink (opacity) and neon-move (color cycle)
        // animations keep running untouched, so their phase survives.
        if let previous, previous.effectiveMode == state.effectiveMode {
            switch state.effectiveMode {
            case .temperature:
                guard previous.brightness != brightness
                        || previous.temperatureK != temperatureK else { return }
                let base = NSColor(kelvin: temperatureK)
                let glow = base.blended(withFraction: 0.20, of: .white) ?? base
                applySolid(color: glow, intensity: a, animated: animated)

            case .neonStatic, .blink:
                // Temperature is irrelevant in neon modes.
                guard previous.brightness != brightness
                        || previous.neonPreset != neonPreset else { return }
                applyNeonStatic(intensity: a, preset: neonPreset, animated: animated)
                // Defensive: if the blink animation was dropped while
                // the layer was off-screen, restart it (it wasn't
                // running, so there is no phase to preserve).
                if state.effectiveMode == .blink,
                   ringContainer.animation(forKey: "neonBlink.opacity") == nil {
                    startBlink()
                }

            case .move:
                guard previous.brightness != brightness
                        || previous.neonPreset != neonPreset else { return }
                applyNeonMove(intensity: a, lead: neonPreset, animated: animated)
                // The cycle's keyframe colors bake in the brightness
                // alpha, so they must be replaced — but with the
                // original beginTime, keeping the cycle phase.
                refreshNeonMoveAnimation(intensity: a, lead: neonPreset)
            }
            return
        }

        // Effective mode changed (or first apply): full reset + start.
        // Reset transforms to avoid “tercampur”
        ringContainer.transform = CATransform3DIdentity
        neonFillLayer.transform = CATransform3DIdentity
        coreStroke.transform = CATransform3DIdentity
        featherStroke.transform = CATransform3DIdentity
        bloomStroke.transform = CATransform3DIdentity

        stopBlink()
        stopNeonMove()

        switch state.effectiveMode {
        case .neonStatic:
            applyNeonStatic(intensity: a, preset: neonPreset, animated: animated)

        case .blink:
            applyNeonStatic(intensity: a, preset: neonPreset, animated: animated)
            startBlink()

        case .move:
            applyNeonMove(intensity: a, lead: neonPreset, animated: animated)
            startNeonMove(intensity: a, lead: neonPreset)

        case .temperature:
            neonFillLayer.isHidden = true
            ringContainer.opacity = 1.0

            let base = NSColor(kelvin: temperatureK)
            let glow = base.blended(withFraction: 0.20, of: .white) ?? base
            applySolid(color: glow, intensity: a, animated: animated)
        }
    }

    // MARK: - Solid

    private func applySolid(color: NSColor, intensity a: CGFloat, animated: Bool) {
        neonFillLayer.isHidden = true

        coreStroke.isHidden = false
        featherStroke.isHidden = false
        bloomStroke.isHidden = false

        let apply = { [weak self] in
            guard let self else { return }
            self.coreStroke.strokeColor = color.withAlphaComponent(a).cgColor
            self.featherStroke.strokeColor = color.withAlphaComponent(a * 0.40).cgColor
            self.bloomStroke.strokeColor = color.withAlphaComponent(a * 0.28).cgColor
            self.bloomStroke.shadowColor = color.withAlphaComponent(a * 1.00).cgColor
        }

        if animated {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            apply()
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            apply()
            CATransaction.commit()
        }
    }

    private func applyNeonStatic(intensity a: CGFloat,
                                 preset: SettingsStore.NeonPreset,
                                 animated: Bool) {
        ringContainer.opacity = 1.0
        let solid = neonSolidColor(for: preset)
        applySolid(color: solid, intensity: a, animated: animated)
    }

    // MARK: - Neon colors

    private func neonSolidColor(for preset: SettingsStore.NeonPreset) -> NSColor {
        switch preset {
        case .blue:
            return NSColor(calibratedRed: 0.20, green: 0.75, blue: 1.00, alpha: 1.0)
        case .purple:
            return NSColor(calibratedRed: 0.70, green: 0.25, blue: 1.00, alpha: 1.0)
        case .gold:
            return NSColor(calibratedRed: 1.00, green: 0.82, blue: 0.22, alpha: 1.0)
        }
    }

    private func neonTrio(lead: SettingsStore.NeonPreset) -> [NSColor] {
        let blue = neonSolidColor(for: .blue)
        let purple = neonSolidColor(for: .purple)
        let gold = neonSolidColor(for: .gold)

        switch lead {
        case .blue: return [blue, purple, gold]
        case .purple: return [purple, gold, blue]
        case .gold: return [gold, blue, purple]
        }
    }

    // MARK: - Blink

    private func startBlink() {
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.25
        anim.duration = 0.55
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ringContainer.add(anim, forKey: "neonBlink.opacity")
    }

    private func stopBlink() {
        ringContainer.removeAnimation(forKey: "neonBlink.opacity")
        ringContainer.opacity = 1.0
    }

    // MARK: - Neon Move (NO rotation)

    private func applyNeonMove(intensity a: CGFloat,
                               lead: SettingsStore.NeonPreset,
                               animated: Bool) {
        // ring shape stays (mask), only colors cycle
        coreStroke.isHidden = true
        featherStroke.isHidden = true
        bloomStroke.isHidden = false

        neonFillLayer.isHidden = false

        let trio = neonTrio(lead: lead)

        // Same transaction discipline as applySolid: previously these
        // color sets rode the default 0.25s implicit animation, so the
        // bloom lagged behind slider drags in move mode.
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.12)
        } else {
            CATransaction.setDisableActions(true)
        }
        bloomStroke.strokeColor = NSColor.white.withAlphaComponent(a * 0.10).cgColor
        bloomStroke.shadowColor = NSColor.white.withAlphaComponent(a * 0.85).cgColor

        // 3 sectors fixed by locations
        neonFillLayer.locations = [0.0, 0.333, 0.666, 1.0] as [NSNumber]
        neonFillLayer.colors = [
            trio[0].withAlphaComponent(a).cgColor,
            trio[1].withAlphaComponent(a).cgColor,
            trio[2].withAlphaComponent(a).cgColor,
            trio[0].withAlphaComponent(a).cgColor
        ]
        CATransaction.commit()
    }

    private func makeNeonMoveAnimation(intensity a: CGFloat,
                                       lead: SettingsStore.NeonPreset,
                                       beginTime: CFTimeInterval) -> CAKeyframeAnimation {
        let trio = neonTrio(lead: lead)

        let c0 = trio[0].withAlphaComponent(a).cgColor
        let c1 = trio[1].withAlphaComponent(a).cgColor
        let c2 = trio[2].withAlphaComponent(a).cgColor

        // Cycle colors across fixed sectors (chasing without rotating geometry)
        let kf = CAKeyframeAnimation(keyPath: "colors")
        kf.values = [
            [c0, c1, c2, c0],
            [c2, c0, c1, c2],
            [c1, c2, c0, c1],
            [c0, c1, c2, c0]
        ]
        kf.keyTimes = [0.0, 0.333, 0.666, 1.0] as [NSNumber]
        kf.duration = 1.6
        kf.repeatCount = .infinity
        // Use discrete for “switching lanes”; change to .linear if you want crossfade.
        kf.calculationMode = .discrete
        kf.beginTime = beginTime
        return kf
    }

    private func startNeonMove(intensity a: CGFloat, lead: SettingsStore.NeonPreset) {
        // IMPORTANT: no transform rotation at all
        neonFillLayer.removeAnimation(forKey: "neonFill.rotate")
        neonFillLayer.removeAnimation(forKey: "neonFill.colorsCycle")

        let begin = CACurrentMediaTime()
        neonMoveBeginTime = begin
        neonFillLayer.add(
            makeNeonMoveAnimation(intensity: a, lead: lead, beginTime: begin),
            forKey: "neonFill.colorsCycle"
        )
    }

    /// Replace the cycle's colors (new brightness/preset) while keeping
    /// the original beginTime, so the sector-switching phase is
    /// continuous across a slider drag instead of restarting at 0.
    private func refreshNeonMoveAnimation(intensity a: CGFloat,
                                          lead: SettingsStore.NeonPreset) {
        let begin = neonMoveBeginTime ?? CACurrentMediaTime()
        neonMoveBeginTime = begin
        neonFillLayer.removeAnimation(forKey: "neonFill.colorsCycle")
        neonFillLayer.add(
            makeNeonMoveAnimation(intensity: a, lead: lead, beginTime: begin),
            forKey: "neonFill.colorsCycle"
        )
    }

    private func stopNeonMove() {
        neonFillLayer.removeAnimation(forKey: "neonFill.rotate")
        neonFillLayer.removeAnimation(forKey: "neonFill.colorsCycle")
        neonFillLayer.isHidden = true
        neonMoveBeginTime = nil
    }

    // MARK: - Pointer recession
    //
    // Native Edge Light darkens/recedes around the mouse pointer
    // near the screen edges so content behind the band stays
    // readable. Implemented as the destinationOut radial-gradient
    // hole in the mask tree (see init): moving the hole layer and
    // fading its opacity erases a soft disc from the ring. It
    // applies to every fill inside ringContainer (temperature and
    // neon alike) and does not affect click-through (the window
    // still ignores mouse events) or capture exclusion (sharingType
    // is a window property).
    //
    // Mouse-moved monitors need no Accessibility permission (that
    // requirement is for keyboard events). The global monitor sees
    // movement while other apps are active — the normal case for
    // this menu bar app; the local monitor covers our own menu /
    // About panel being active. Each view checks the pointer
    // against its own screen, so on multi-monitor setups only the
    // display under the pointer recedes.

    private func installPointerMonitors() {
        guard globalMouseMonitor == nil else { return }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved]
        ) { [weak self] _ in
            self?.handlePointerMoved()
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved]
        ) { [weak self] event in
            self?.handlePointerMoved()
            return event
        }
        // Place the hole correctly right away if the pointer is
        // already parked at an edge when the light turns on.
        handlePointerMoved()
    }

    private func removePointerMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    private func handlePointerMoved() {
        guard let window else { return }
        let screenPoint = NSEvent.mouseLocation

        // Only react on our own display. window.screen is the screen
        // the overlay window is on; its frame is in the same global
        // screen coordinates as mouseLocation.
        if let screen = window.screen,
           !screen.frame.contains(screenPoint) {
            setPointerHoleOpacity(0, animated: true)
            lastPointerPoint = nil
            return
        }

        // Screen → window → view. The view is not flipped, so view
        // coordinates match the layer tree (maskContainer fills the
        // bounds with origin at zero).
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        let viewPoint = convert(windowPoint, from: nil)

        // Throttle: sub-2pt jitter doesn't need a layer update.
        if let last = lastPointerPoint,
           abs(viewPoint.x - last.x) < 2, abs(viewPoint.y - last.y) < 2 {
            return
        }
        lastPointerPoint = viewPoint

        // Distance from the pointer to the nearest screen edge
        // (negative when outside the content rect, e.g. in the
        // bleed area past the edge — treated as at the edge).
        let b = contentRect
        let edgeDistance = min(
            viewPoint.x - b.minX, b.maxX - viewPoint.x,
            viewPoint.y - b.minY, b.maxY - viewPoint.y
        )

        // Full recession while the pointer is inside the visible
        // band, fading out over one hole radius beyond it.
        let holeRadius = visibleBandWidth * 1.6
        let strength: CGFloat
        if edgeDistance <= visibleBandWidth {
            strength = 1
        } else if edgeDistance >= visibleBandWidth + holeRadius {
            strength = 0
        } else {
            strength = 1 - (edgeDistance - visibleBandWidth) / holeRadius
        }

        // Position tracks the pointer with actions disabled (no
        // animation pileup at mouse-move rates); only the opacity
        // transition is animated.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pointerHole.position = viewPoint
        CATransaction.commit()
        setPointerHoleOpacity(Float(strength), animated: true)
    }

    private func setPointerHoleOpacity(_ opacity: Float, animated: Bool) {
        guard abs(opacity - pointerHoleOpacity) > 0.01 else { return }
        pointerHoleOpacity = opacity
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.15)
        } else {
            CATransaction.setDisableActions(true)
        }
        pointerHole.opacity = opacity
        CATransaction.commit()
    }
}

extension NSEdgeInsets {
    static var zero: NSEdgeInsets { NSEdgeInsetsZero }
}

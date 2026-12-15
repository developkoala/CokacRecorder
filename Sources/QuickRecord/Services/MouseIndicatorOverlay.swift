import AppKit
import CoreGraphics
import OSLog
import QuickRecordCore

private let log = Logger(subsystem: "com.cokac.CokacRecorder", category: "InputOverlay")

/// Draws input over the recorded display while recording, so it shows up in the video:
/// - clicks and drags: a ring where a button goes down (left and right in different
///   colours), a circle that follows the cursor while the button is held, the drag path
///   as a line, and the words Click / Drag / Drop;
/// - keys (when turned on in settings): every key pressed, in a row at the place chosen
///   in settings (bottom centre by default), led by a keyboard symbol and with each new
///   key pressed in briefly, so the row is not taken for a caption.
///
/// Driven by input events only. Mouse events come from a global monitor, which needs no
/// permission. Keys come from a listen-only event tap, which needs Input Monitoring;
/// without it the keys are skipped and recording goes on. macOS does not pass keys typed
/// into password fields (secure input) to event taps, so those never show.
/// The overlay window ignores the mouse and never becomes key, so it changes nothing for
/// the app being used. It is recorded because ScreenRecordingService excludes
/// CokacRecorder's other windows one by one instead of the whole app.
@MainActor
final class MouseIndicatorOverlay {
    private let coordinator: RecordingCoordinator
    private let settings: SettingsStore
    private var window: NSWindow?
    private var indicator: IndicatorView?
    private var mouseMonitor: Any?
    private var keyTap: CFMachPort?
    private var keyTapSource: CFRunLoopSource?
    private var activeDisplayID: UInt32?

    init(coordinator: RecordingCoordinator, settings: SettingsStore) {
        self.coordinator = coordinator
        self.settings = settings
        coordinator.addObserver { [weak self] in self?.update() }
        // A setting changed during a recording applies to that recording at once.
        NotificationCenter.default.addObserver(forName: SettingsModel.settingsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stop()     // nothing to stop when not recording
                self.update()   // starts again only while recording, with the new settings
            }
        }
    }

    /// Window numbers of overlay windows, which the recording must keep.
    static var overlayWindowNumbers = Set<Int>()

    private var showsMouse: Bool { settings.settings.showsCursor && settings.settings.showsMouseClicks }
    private var showsKeys: Bool { settings.settings.showsKeystrokes }

    private func update() {
        if case .recording(let info) = coordinator.phase, showsMouse || showsKeys {
            if activeDisplayID != info.displayID { start(displayID: info.displayID) }
        } else if activeDisplayID != nil {
            stop()
        }
    }

    private func start(displayID: UInt32) {
        stop()
        guard let screen = NSScreen.screens.first(where: { DisplaySelectionService.displayID(of: $0) == displayID }) else {
            log.error("No screen for display \(displayID, privacy: .public)")
            return
        }
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.setFrame(screen.frame, display: false)
        let view = IndicatorView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.setScale(screen.backingScaleFactor)
        view.keyPosition = settings.settings.keystrokePosition
        view.keyFontSize = CGFloat(settings.settings.keystrokeFontSize)
        window.contentView = view
        window.orderFrontRegardless()
        Self.overlayWindowNumbers.insert(window.windowNumber)
        self.window = window
        self.indicator = view
        activeDisplayID = displayID

        if showsMouse { startMouse(origin: screen.frame.origin, view: view) }
        if showsKeys { startKeys() }
        log.notice("Input overlay on for display \(displayID, privacy: .public) (mouse \(self.showsMouse, privacy: .public), keys \(self.keyTap != nil, privacy: .public))")
    }

    private func startMouse(origin: NSPoint, view: IndicatorView) {
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseDragged, .rightMouseUp,
            .otherMouseDown, .otherMouseDragged, .otherMouseUp,
        ]) { [weak view] event in
            let global = NSEvent.mouseLocation
            let type = event.type
            let clickCount = event.clickCount
            MainActor.assumeIsolated {
                view?.handle(type: type, clickCount: clickCount, at: NSPoint(x: global.x - origin.x, y: global.y - origin.y))
            }
        }
    }

    private func startKeys() {
        guard CGPreflightListenEventAccess() else {
            log.error("Keys not shown: Input Monitoring is not granted")
            return
        }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: keyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log.error("Keys not shown: the event tap could not be created")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        keyTap = tap
        keyTapSource = source
    }

    /// The system turns a tap off when it is slow or on user input; turn it back on.
    fileprivate func reenableKeyTap() {
        if let keyTap { CGEvent.tapEnable(tap: keyTap, enable: true) }
    }

    fileprivate func keyPressed(keyCode: UInt32, flags: CGEventFlags, characters: String?) {
        var modifiers: UInt32 = 0
        if flags.contains(.maskCommand) { modifiers |= KeyCombo.Modifier.command }
        if flags.contains(.maskShift) { modifiers |= KeyCombo.Modifier.shift }
        if flags.contains(.maskAlternate) { modifiers |= KeyCombo.Modifier.option }
        if flags.contains(.maskControl) { modifiers |= KeyCombo.Modifier.control }
        indicator?.showKey(KeystrokeFormatter.token(keyCode: keyCode, modifiers: modifiers, characters: characters))
    }

    private func stop() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        if let keyTap {
            CGEvent.tapEnable(tap: keyTap, enable: false)
            CFMachPortInvalidate(keyTap)
        }
        if let keyTapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), keyTapSource, .commonModes) }
        keyTap = nil
        keyTapSource = nil
        if let window {
            Self.overlayWindowNumbers.remove(window.windowNumber)
            window.orderOut(nil)
        }
        window = nil
        indicator = nil
        activeDisplayID = nil
    }
}

/// Listen-only: always passes the event on unchanged. Runs on the main run loop.
private func keyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let overlay = Unmanaged<MouseIndicatorOverlay>.fromOpaque(userInfo).takeUnretainedValue()
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        MainActor.assumeIsolated { overlay.reenableKeyTap() }
    case .keyDown:
        // A held key repeats; show the press once.
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags
            let characters = NSEvent(cgEvent: event)?.characters
            MainActor.assumeIsolated {
                overlay.keyPressed(keyCode: keyCode, flags: flags, characters: characters)
            }
        }
    default:
        break
    }
    return Unmanaged.passUnretained(event)
}

/// Layer-backed drawing of one press at a time.
///
/// Every mark is drawn in stacked strokes — black outside, white inside, the button
/// colour in the middle — so it shows against any background: on a light screen the
/// black edge stands out, on a dark one the white edge does. A soft shadow adds depth.
/// The button colour only tells left (yellow), right (blue) and other (green) apart.
@MainActor
private final class IndicatorView: NSView {
    /// Strokes from bottom to top: (colour role, line width).
    private enum Ink { case black, white, button }
    private static let ringStrokes: [(Ink, CGFloat)] = [(.black, 8), (.white, 5), (.button, 2.5)]
    private static let trailStrokes: [(Ink, CGFloat)] = [(.black, 10), (.white, 7), (.button, 3.5)]
    private static let rippleStrokes: [(Ink, CGFloat)] = [(.black, 5), (.white, 3), (.button, 1.5)]

    private let pressGroup = CALayer()
    private var pressFill = CAShapeLayer()
    private var pressRings: [CAShapeLayer] = []
    private let trailGroup = CALayer()
    private var trailStrokes: [CAShapeLayer] = []
    private var trail = CGMutablePath()
    private var isDown = false
    private var didDrag = false
    private let radius: CGFloat = 18
    private var scale: CGFloat = 2

    /// "Click" / "Drag" / "Drop" next to the cursor: white outline, black pill with a
    /// button-coloured border, white bold text.
    private let labelGroup = CALayer()
    private let labelOutline = CALayer()
    private let labelPill = CALayer()
    private let labelText = CATextLayer()
    private let labelFont = NSFont.systemFont(ofSize: 15, weight: .bold)

    /// The row of keys at the bottom centre.
    private let keyRow = CALayer()
    private var strip = KeystrokeStrip()
    /// The caps' spacing, padding and corners were drawn for 22 pt text and scale with it.
    private static let baseKeyFontSize: CGFloat = 22
    var keyFontSize: CGFloat = 22
    private var keyFont: NSFont { NSFont.monospacedSystemFont(ofSize: keyFontSize, weight: .bold) }
    var keyPosition: KeystrokePosition = .bottomCenter
    /// How long the row stays after the last key before it fades (seconds): a display
    /// duration so the keys can be read in the video, not part of any decision.
    private static let keyHold: CFTimeInterval = 1.5
    private static let keyFade: CFTimeInterval = 0.5

    private var circlePath: CGPath {
        CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()

        trailStrokes = Self.trailStrokes.map { Self.strokeLayer(width: $0.1) }
        trailStrokes.forEach { trailGroup.addSublayer($0) }
        pressFill.path = circlePath
        pressFill.strokeColor = nil
        pressGroup.addSublayer(pressFill)
        pressRings = Self.ringStrokes.map { Self.strokeLayer(width: $0.1) }
        pressRings.forEach { $0.path = circlePath; pressGroup.addSublayer($0) }

        labelOutline.backgroundColor = NSColor.white.cgColor
        labelOutline.cornerRadius = 10
        labelPill.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        labelPill.cornerRadius = 8
        labelPill.borderWidth = 2
        labelText.font = labelFont
        labelText.fontSize = labelFont.pointSize
        labelText.foregroundColor = NSColor.white.cgColor
        labelText.alignmentMode = .center
        labelPill.addSublayer(labelText)
        labelGroup.addSublayer(labelOutline)
        labelGroup.addSublayer(labelPill)
        labelGroup.anchorPoint = .zero

        keyRow.opacity = 0
        keyRow.anchorPoint = .zero
        for group in [trailGroup, pressGroup, labelGroup, keyRow] {
            group.opacity = 0
            group.shadowColor = NSColor.black.cgColor
            group.shadowOpacity = 0.45
            group.shadowRadius = 3
            group.shadowOffset = .zero
            layer?.addSublayer(group)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static func strokeLayer(width: CGFloat) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.fillColor = nil
        shape.lineWidth = width
        shape.lineCap = .round
        shape.lineJoin = .round
        return shape
    }

    private static func cgColor(_ ink: Ink, button: NSColor) -> CGColor {
        switch ink {
        case .black: return NSColor.black.cgColor
        case .white: return NSColor.white.cgColor
        case .button: return button.cgColor
        }
    }

    /// Shape and text layers rasterize at their contentsScale: match the display so lines stay sharp.
    func setScale(_ scale: CGFloat) {
        self.scale = scale
        var all: [CALayer] = [trailGroup, pressGroup, pressFill, labelGroup, labelOutline, labelPill, labelText, keyRow]
        if let layer { all.append(layer) }
        all.append(contentsOf: pressRings as [CALayer])
        all.append(contentsOf: trailStrokes as [CALayer])
        all.forEach { $0.contentsScale = scale }
    }

    // MARK: Keys

    func showKey(_ token: KeystrokeToken) {
        // After the row has faded out, the next key starts a new row.
        if (keyRow.presentation()?.opacity ?? keyRow.opacity) == 0 { strip.clear() }
        strip.add(token)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutKeyRow()
        keyRow.removeAllAnimations()
        keyRow.opacity = 0
        let visible = CAKeyframeAnimation(keyPath: "opacity")
        let total = Self.keyHold + Self.keyFade
        visible.values = [1, 1, 0]
        visible.keyTimes = [0, NSNumber(value: Self.keyHold / total), 1]
        visible.duration = total
        keyRow.add(visible, forKey: "show")
        CATransaction.commit()
    }

    /// The row: a keyboard cap first, so the row reads as keys pressed and not as a
    /// caption, then one cap per token, in the same white-outline / black-pill style as
    /// the mouse label. The cap the last key changed is pressed in briefly.
    private func layoutKeyRow() {
        keyRow.sublayers?.forEach { $0.removeFromSuperlayer() }
        let font = keyFont
        let k = keyFontSize / Self.baseKeyFontSize
        let gap: CGFloat = 8 * k
        // Every cap is as tall as a line of text, so the icon cap matches the others.
        let lineHeight = ceil(NSAttributedString(string: "Ag", attributes: [.font: font]).size().height)
        var x: CGFloat = 0
        var height: CGFloat = 0
        var lastCap: CALayer?

        func place(_ cap: CALayer) {
            cap.frame.origin = CGPoint(x: x, y: 0)
            keyRow.addSublayer(cap)
            x += cap.frame.width + gap
            height = max(height, cap.frame.height)
            lastCap = cap
        }

        let iconCap = keyboardCap(lineHeight: lineHeight, k: k)
        // Never wider than the display between the side margins: older keys give way.
        let room = bounds.width - KeystrokePosition.sideMargin * 2
        strip.fit(maxWidth: room) { tokens in
            tokens.reduce(iconCap.frame.width) { $0 + gap + capWidth(contentWidth: titleWidth($1, font: font), k: k) }
        }
        place(iconCap)
        for token in strip.tokens {
            let title = Self.title(of: token)
            let textSize = NSSize(width: titleWidth(token, font: font), height: lineHeight)
            let label = CATextLayer()
            label.string = title
            label.font = font
            label.fontSize = font.pointSize
            label.foregroundColor = NSColor.white.cgColor
            label.alignmentMode = .center
            let bordered: Bool
            if case .key = token { bordered = true } else { bordered = false }
            place(makeCap(around: label, contentSize: textSize, bordered: bordered, k: k))
        }
        let width = max(0, x - gap)
        keyRow.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        keyRow.position = keyPosition.rowOrigin(rowSize: keyRow.bounds.size, in: bounds)
        if let lastCap { press(lastCap) }
    }

    private static func title(of token: KeystrokeToken) -> String {
        switch token {
        case .text(let typed): return typed.replacingOccurrences(of: " ", with: "␣")
        case .key(let name): return name
        }
    }

    private func titleWidth(_ token: KeystrokeToken, font: NSFont) -> CGFloat {
        ceil(NSAttributedString(string: Self.title(of: token), attributes: [.font: font]).size().width)
    }

    private static func capOutline(k: CGFloat) -> CGFloat { max(1, 2 * k) }
    private static func capPadding(k: CGFloat) -> NSSize { NSSize(width: 12 * k, height: 6 * k) }

    /// The width `makeCap` gives a cap around content this wide.
    private func capWidth(contentWidth: CGFloat, k: CGFloat) -> CGFloat {
        contentWidth + Self.capPadding(k: k).width * 2 + Self.capOutline(k: k) * 2
    }

    /// A cap holding `content`: white outline, black pill, an orange border for keys.
    private func makeCap(around content: CALayer, contentSize: NSSize, bordered: Bool, k: CGFloat) -> CALayer {
        let outline = Self.capOutline(k: k)
        let padding = Self.capPadding(k: k)
        let pill = NSSize(width: contentSize.width + padding.width * 2, height: contentSize.height + padding.height * 2)
        let cap = CALayer()
        cap.frame = CGRect(x: 0, y: 0, width: pill.width + outline * 2, height: pill.height + outline * 2)
        cap.backgroundColor = NSColor.white.cgColor
        cap.cornerRadius = 10 * k
        let inner = CALayer()
        inner.frame = CGRect(x: outline, y: outline, width: pill.width, height: pill.height)
        inner.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        inner.cornerRadius = 8 * k
        if bordered {
            inner.borderColor = NSColor.systemOrange.cgColor
            inner.borderWidth = max(1, 2 * k)
        }
        content.frame = CGRect(x: padding.width, y: padding.height, width: contentSize.width, height: contentSize.height)
        for l in [cap, inner, content] { l.contentsScale = scale }
        inner.addSublayer(content)
        cap.addSublayer(inner)
        return cap
    }

    /// The first cap: a white keyboard symbol, sized to the text.
    private func keyboardCap(lineHeight: CGFloat, k: CGFloat) -> CALayer {
        let icon = CALayer()
        let config = NSImage.SymbolConfiguration(pointSize: keyFontSize, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        icon.contents = image
        icon.contentsGravity = .resizeAspect
        let aspect = image.map { $0.size.width / max($0.size.height, 1) } ?? 1.5
        let size = NSSize(width: ceil(lineHeight * 0.8 * aspect), height: lineHeight)
        return makeCap(around: icon, contentSize: size, bordered: false, k: k)
    }

    /// Presses a cap in and lets it spring back, so each key shows the moment it is hit.
    private func press(_ cap: CALayer) {
        // Scale about the cap's centre: move the anchor without moving the cap.
        let frame = cap.frame
        cap.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        cap.frame = frame
        let squash = CAKeyframeAnimation(keyPath: "transform.scale")
        squash.values = [1, 0.86, 1.04, 1]
        squash.keyTimes = [0, 0.3, 0.7, 1]
        squash.duration = 0.18
        cap.add(squash, forKey: "press")
    }

    // MARK: Mouse

    func handle(type: NSEvent.EventType, clickCount: Int, at point: NSPoint) {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            press(at: point, color: Self.color(for: type), title: Self.title(for: type, clickCount: clickCount))
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            drag(to: point)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            release(at: point)
        default:
            break
        }
    }

    private static func title(for type: NSEvent.EventType, clickCount: Int) -> String {
        let base = type == .rightMouseDown ? "Right Click" : "Click"
        switch clickCount {
        case 2: return "Double " + base
        case 3...: return "Triple " + base
        default: return base
        }
    }

    private static func color(for type: NSEvent.EventType) -> NSColor {
        switch type {
        case .rightMouseDown: return .systemBlue
        case .otherMouseDown: return .systemGreen
        default: return .systemYellow
        }
    }

    private func press(at point: NSPoint, color: NSColor, title: String) {
        isDown = true
        didDrag = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for group in [pressGroup, trailGroup, labelGroup] { group.removeAllAnimations() }

        pressFill.fillColor = color.withAlphaComponent(0.35).cgColor
        for (ring, stroke) in zip(pressRings, Self.ringStrokes) {
            ring.strokeColor = Self.cgColor(stroke.0, button: color)
        }
        pressGroup.position = point
        pressGroup.opacity = 1

        for (line, stroke) in zip(trailStrokes, Self.trailStrokes) {
            line.strokeColor = Self.cgColor(stroke.0, button: color)
        }
        trail = CGMutablePath()
        trail.move(to: point)
        trailStrokes.forEach { $0.path = trail }
        trailGroup.opacity = 1

        labelPill.borderColor = color.cgColor
        setLabel(title, near: point)
        labelGroup.opacity = 1
        CATransaction.commit()
        ripple(at: point, color: color)
    }

    private func drag(to point: NSPoint) {
        guard isDown else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trail.addLine(to: point)
        trailStrokes.forEach { $0.path = trail }
        pressGroup.position = point
        // A drag is a dragged event while the button is down: no distance threshold.
        didDrag = true
        setLabel("Drag", near: point)
        CATransaction.commit()
    }

    private func release(at point: NSPoint) {
        guard isDown else { return }
        isDown = false
        if didDrag {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            setLabel("Drop", near: point)
            CATransaction.commit()
        }
        // Fade out as the visual end of the gesture; the word fades more slowly so
        // "Click" and "Drop" can be read in the video.
        fadeOut(pressGroup, duration: 0.35)
        fadeOut(trailGroup, duration: 0.35)
        fadeOut(labelGroup, duration: 0.8)
    }

    private func fadeOut(_ target: CALayer, duration: CFTimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = duration
        target.opacity = 0
        target.add(fade, forKey: "fade")
    }

    /// Puts the word above and to the right of the cursor, flipped inward at the
    /// screen's right and top edges.
    private func setLabel(_ title: String, near point: NSPoint) {
        let text = NSAttributedString(string: title, attributes: [.font: labelFont])
        let textSize = NSSize(width: ceil(text.size().width), height: ceil(text.size().height))
        let padding = NSSize(width: 10, height: 5)
        let outline: CGFloat = 2
        let pill = NSSize(width: textSize.width + padding.width * 2, height: textSize.height + padding.height * 2)
        let size = NSSize(width: pill.width + outline * 2, height: pill.height + outline * 2)
        let offset: CGFloat = radius + 8
        var origin = NSPoint(x: point.x + offset, y: point.y + offset)
        if origin.x + size.width > bounds.width { origin.x = point.x - offset - size.width }
        if origin.y + size.height > bounds.height { origin.y = point.y - offset - size.height }

        labelText.string = title
        labelGroup.bounds = CGRect(origin: .zero, size: size)
        labelGroup.position = origin
        labelOutline.frame = labelGroup.bounds
        labelPill.frame = CGRect(x: outline, y: outline, width: pill.width, height: pill.height)
        labelText.frame = CGRect(x: padding.width, y: padding.height, width: textSize.width, height: textSize.height)
    }

    /// A ring that expands from the press point, in the same stacked strokes.
    private func ripple(at point: NSPoint, color: NSColor) {
        let ring = CALayer()
        ring.position = point
        ring.opacity = 0
        ring.contentsScale = scale
        for stroke in Self.rippleStrokes {
            let shape = Self.strokeLayer(width: stroke.1)
            shape.path = circlePath
            shape.strokeColor = Self.cgColor(stroke.0, button: color)
            shape.contentsScale = scale
            ring.addSublayer(shape)
        }
        layer?.addSublayer(ring)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = 2.4
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.45
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: "ripple")
        CATransaction.commit()
    }
}

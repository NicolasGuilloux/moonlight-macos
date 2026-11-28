//
//  StreamStatsOverlay.swift
//  Moonlight for macOS
//
//  The statistics shown over the stream, like the performance overlay of Moonlight on other
//  computers: the video stream received, frame rates, losses and latencies over the last second.
//

import AppKit

@objc(StreamStatsOverlay)
final class StreamStatsOverlay: NSView {
    /// User defaults key: show the statistics when a stream starts. ⌃⌥⇧S shows or hides them during a stream.
    @objc static let defaultsKey = "showStreamStats"

    @objc static var showsByDefault: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey)
    }

    private let label = NSTextField(labelWithString: "")
    private var timer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        layer?.cornerRadius = 8
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    /// Clicks go through to the stream.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    /// Adds the overlay in the top left corner of a view.
    @objc func attach(to view: NSView) {
        guard superview !== view else {
            return
        }
        removeFromSuperview()
        view.addSubview(self, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
        ])
    }

    @objc var isShown: Bool {
        get { !isHidden }
        set {
            isHidden = !newValue
            timer?.invalidate()
            timer = nil
            if newValue {
                refresh()
                timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    self?.refresh()
                }
            }
        }
    }

    @objc func stop() {
        isShown = false
    }

    private func refresh() {
        // The video layer is replaced when the decoder resets; stay above it.
        if let superview, superview.subviews.last !== self {
            superview.addSubview(self, positioned: .above, relativeTo: nil)
        }
        guard let stats = StreamStats.current() else {
            label.stringValue = String(localized: "Waiting for the video…")
            return
        }
        label.stringValue = Self.lines(for: stats).joined(separator: "\n")
    }

    static func lines(for stats: StreamStats) -> [String] {
        let codec = stats.hevc ? (stats.hdr ? "H.265 10-bit HDR" : "H.265") : "H.264"
        // Built apart, so the numbers don't get thousands separators.
        let size = "\(stats.width)×\(stats.height)"
        var lines = [String(localized: "Video stream: \(size) at \(stats.targetFps) FPS, \(codec)")]
        guard stats.receivedFps > 0 || stats.renderedFps > 0 else {
            return lines
        }
        lines.append(String(localized: "Received from the network: \(decimal(stats.receivedFps)) FPS"))
        lines.append(String(localized: "Sent to the screen: \(decimal(stats.renderedFps)) FPS"))
        lines.append(String(localized: "Frames lost on the network: \(decimal(stats.networkDropPercent)) %"))
        if stats.hasRtt {
            lines.append(String(localized: "Network latency: \(stats.rttMs) ms (± \(stats.rttVarianceMs) ms)"))
        }
        if stats.hasHostLatency {
            lines.append(String(localized: "Host processing latency: \(decimal(stats.minHostLatencyMs)) / \(decimal(stats.maxHostLatencyMs)) / \(decimal(stats.averageHostLatencyMs)) ms (min / max / average)"))
        }
        lines.append(String(localized: "Average frame receive time: \(decimal(stats.averageReceiveMs)) ms"))
        lines.append(String(localized: "Average wait before decoding: \(decimal(stats.averageQueueMs)) ms"))
        return lines
    }

    private static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}

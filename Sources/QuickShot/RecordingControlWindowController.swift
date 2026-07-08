import AppKit

final class RecordingControlWindowController: NSWindowController {
    var onStart: (() -> Void)?
    var onPauseToggle: (() -> Void)?
    var onStop: (() -> Void)?

    private let statusLabel = NSTextField(labelWithString: "准备录屏")
    private let startButton = NSButton(title: "开启", target: nil, action: nil)
    private let pauseButton = NSButton(title: "暂停", target: nil, action: nil)
    private let stopButton = NSButton(title: "结束", target: nil, action: nil)
    private var timer: Timer?
    private var startedAt: Date?
    private var pausedAt: Date?
    private var pausedDuration: TimeInterval = 0

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 64),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "录屏控制"
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isMovableByWindowBackground = true
        self.init(window: window)
        buildContent()
        update(isRecording: false, isPaused: false)
        window.center()
    }

    private func buildContent() {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 10, right: 10)
        root.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.distribution = .fillEqually

        startButton.target = self
        startButton.action = #selector(start)
        pauseButton.target = self
        pauseButton.action = #selector(togglePause)
        stopButton.target = self
        stopButton.action = #selector(stop)

        buttons.addArrangedSubview(startButton)
        buttons.addArrangedSubview(pauseButton)
        buttons.addArrangedSubview(stopButton)

        root.addArrangedSubview(statusLabel)
        root.addArrangedSubview(buttons)
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    func update(isRecording: Bool, isPaused: Bool) {
        updateTimerState(isRecording: isRecording, isPaused: isPaused)
        statusLabel.stringValue = statusText(isRecording: isRecording, isPaused: isPaused)
        startButton.isEnabled = !isRecording
        pauseButton.isEnabled = isRecording
        pauseButton.title = isPaused ? "继续" : "暂停"
        stopButton.isEnabled = isRecording
    }

    func markStarting() {
        statusLabel.stringValue = "正在启动..."
        startButton.isEnabled = false
        pauseButton.isEnabled = false
        stopButton.isEnabled = false
    }

    @objc private func start() {
        onStart?()
    }

    @objc private func togglePause() {
        onPauseToggle?()
    }

    @objc private func stop() {
        onStop?()
    }

    private func updateTimerState(isRecording: Bool, isPaused: Bool) {
        if isRecording, startedAt == nil {
            startedAt = Date()
            pausedAt = nil
            pausedDuration = 0
            startTimer()
        }

        if isRecording, isPaused, pausedAt == nil {
            pausedAt = Date()
        } else if isRecording, !isPaused, let pausedAt {
            pausedDuration += Date().timeIntervalSince(pausedAt)
            self.pausedAt = nil
        }

        if !isRecording {
            stopTimer()
            startedAt = nil
            pausedAt = nil
            pausedDuration = 0
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refreshElapsedText()
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func refreshElapsedText() {
        guard let startedAt else { return }
        let now = pausedAt ?? Date()
        let elapsed = max(0, now.timeIntervalSince(startedAt) - pausedDuration)
        statusLabel.stringValue = "正在录屏 \(format(elapsed))"
    }

    private func statusText(isRecording: Bool, isPaused: Bool) -> String {
        guard isRecording else { return "准备录屏" }
        guard let startedAt else { return isPaused ? "已暂停" : "正在录屏 00:00" }
        let now = pausedAt ?? Date()
        let elapsed = max(0, now.timeIntervalSince(startedAt) - pausedDuration)
        return isPaused ? "已暂停 \(format(elapsed))" : "正在录屏 \(format(elapsed))"
    }

    private func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

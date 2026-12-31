import Cocoa

private final class TitlebarLoadingContainerView: NSView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onLayout?()
    }
}

// Shared thin determinate-to-indeterminate titlebar progress bar placed left of WindowPinHelper.
final class TitlebarLoadingController: NSTitlebarAccessoryViewController {
    private let trackWidth: CGFloat
    private let containerWidth: CGFloat
    private let trackHeight: CGFloat = 5
    private let trackView = NSView()
    private let fillView = NSView()
    private var progressTimer: Timer?
    private var progress: CGFloat = 0
    private var generation: UInt64 = 0
    private var isLoading = false

    init(trackWidth: CGFloat = 96, containerWidth: CGFloat = 108) {
        self.trackWidth = trackWidth
        self.containerWidth = containerWidth
        super.init(nibName: nil, bundle: nil)
        self.layoutAttribute = .right
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    override func loadView() {
        let container = TitlebarLoadingContainerView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: 32))
        container.onLayout = { [weak self] in
            self?.layoutTrack()
        }

        trackView.wantsLayer = true
        trackView.layer?.cornerRadius = trackHeight / 2
        trackView.layer?.masksToBounds = true
        trackView.alphaValue = 0
        trackView.isHidden = true

        fillView.wantsLayer = true
        fillView.layer?.cornerRadius = trackHeight / 2
        fillView.frame = NSRect(x: 0, y: 0, width: 0, height: trackHeight)
        trackView.addSubview(fillView)
        container.addSubview(trackView)
        self.view = container
        layoutTrack()
    }

    private func layoutTrack() {
        let bounds = view.bounds
        guard bounds.height > 0 else { return }
        let x = max(0, floor((bounds.width - trackWidth) / 2))
        let y = round((bounds.height - trackHeight) / 2)
        trackView.frame = NSRect(x: x, y: y, width: trackWidth, height: trackHeight)
        trackView.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.14).cgColor
        fillView.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        if !isLoading && trackView.isHidden {
            fillView.frame = NSRect(x: 0, y: 0, width: 0, height: trackHeight)
        }
    }

    func beginLoading() {
        generation &+= 1
        progressTimer?.invalidate()
        progressTimer = nil
        isLoading = true
        progress = 0.08
        layoutTrack()

        trackView.isHidden = false
        trackView.alphaValue = 1
        fillView.frame = NSRect(x: 0, y: 0, width: trackWidth * progress, height: trackHeight)

        let timer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { [weak self] _ in
            guard let self = self, self.isLoading else { return }
            self.progress += (0.88 - self.progress) * 0.045
            self.fillView.frame = NSRect(x: 0, y: 0, width: self.trackWidth * self.progress, height: self.trackHeight)
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    func completeAndHide(completion: @escaping () -> Void) {
        generation &+= 1
        let gen = generation
        progressTimer?.invalidate()
        progressTimer = nil
        isLoading = false

        guard !trackView.isHidden else {
            completion()
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let fillDuration: TimeInterval = reduceMotion ? 0.04 : 0.18
        let fadeDuration: TimeInterval = reduceMotion ? 0.04 : 0.20

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fillDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fillView.animator().frame = NSRect(x: 0, y: 0, width: trackWidth, height: trackHeight)
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.generation == gen else { return }
                completion()
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = fadeDuration
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.trackView.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    DispatchQueue.main.async {
                        guard let self = self, self.generation == gen else { return }
                        self.trackView.isHidden = true
                        self.fillView.frame = NSRect(x: 0, y: 0, width: 0, height: self.trackHeight)
                    }
                })
            }
        })
    }

    func cancelImmediate() {
        generation &+= 1
        progressTimer?.invalidate()
        progressTimer = nil
        isLoading = false
        trackView.alphaValue = 0
        trackView.isHidden = true
        fillView.frame = NSRect(x: 0, y: 0, width: 0, height: trackHeight)
    }
}

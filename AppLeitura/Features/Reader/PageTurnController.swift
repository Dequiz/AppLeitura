import ReadiumNavigator
import UIKit

/// Envolve o `EPUBNavigatorViewController` com uma virada de página 3D interativa
/// que acompanha o dedo (com perspectiva, brilho na dobra e sombra projetada),
/// preservando seleção de texto, destaques e rolagem vertical do Readium.
final class PageTurnContainerViewController: UIViewController, UIGestureRecognizerDelegate {
    let navigator: EPUBNavigatorViewController
    var isPageTurnEnabled = true {
        didSet {
            if !isPageTurnEnabled { cancelInteractionImmediately() }
            updateGestureStates()
        }
    }
    var isScrollMode = false {
        didSet {
            if isScrollMode { cancelInteractionImmediately() }
            updateGestureStates()
        }
    }
    var paperColor: UIColor = .systemBackground

    private enum Direction { case forward, backward }

    private lazy var panGesture: UIPanGestureRecognizer = {
        let gesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        gesture.maximumNumberOfTouches = 1
        gesture.delegate = self
        return gesture
    }()

    private lazy var tapGesture: UITapGestureRecognizer = {
        let gesture = UITapGestureRecognizer(target: self, action: #selector(handleEdgeTap(_:)))
        gesture.delegate = self
        gesture.cancelsTouchesInView = false
        return gesture
    }()

    private var overlay: PageFoldOverlayView?
    private var activeDirection: Direction?
    private var navigationTask: Task<Bool, Never>?
    private var navigationSucceeded = false
    private var isAnimating = false
    private var displayLink: CADisplayLink?
    private var animationStart: CFTimeInterval = 0
    private var animationDuration: CFTimeInterval = 0
    private var animationFrom: CGFloat = 0
    private var animationTo: CGFloat = 0
    private var animationCompletion: (() -> Void)?
    private var currentProgress: CGFloat = 0

    init(navigator: EPUBNavigatorViewController) {
        self.navigator = navigator
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(navigator)
        navigator.view.frame = view.bounds
        navigator.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(navigator.view)
        navigator.didMove(toParent: self)

        view.addGestureRecognizer(panGesture)
        view.addGestureRecognizer(tapGesture)
        updateGestureStates()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        cancelInteractionImmediately()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        cancelInteractionImmediately()
    }

    private var canUsePageTurn: Bool {
        isPageTurnEnabled && !isScrollMode
    }

    private func updateGestureStates() {
        let active = canUsePageTurn
        panGesture.isEnabled = active
        tapGesture.isEnabled = active
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard canUsePageTurn, !isAnimating, navigator.currentSelection == nil else { return false }
        if gestureRecognizer === panGesture {
            let velocity = panGesture.velocity(in: view)
            return abs(velocity.x) > abs(velocity.y) * 1.15 && abs(velocity.x) > 10
        }
        if gestureRecognizer === tapGesture {
            let point = tapGesture.location(in: view)
            let edge = view.bounds.width * 0.16
            return point.x <= edge || point.x >= view.bounds.width - edge
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard canUsePageTurn, gestureRecognizer === panGesture else { return false }
        // Evita que o UIScrollView horizontal interno do Readium dispute o arraste de página.
        if otherGestureRecognizer is UIPanGestureRecognizer,
           let otherView = otherGestureRecognizer.view,
           otherView.isDescendant(of: navigator.view) {
            return true
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === tapGesture
    }

    // MARK: - Interação por toque nas bordas

    @objc private func handleEdgeTap(_ gesture: UITapGestureRecognizer) {
        guard canUsePageTurn, !isAnimating, navigator.currentSelection == nil, overlay == nil else { return }
        let x = gesture.location(in: view).x
        let edge = view.bounds.width * 0.16
        if x >= view.bounds.width - edge {
            performAutomatedTurn(.forward)
        } else if x <= edge {
            performAutomatedTurn(.backward)
        }
    }

    private func performAutomatedTurn(_ direction: Direction) {
        guard !isAnimating else { return }
        isAnimating = true
        let initialSnapshot = capturePageSnapshot()

        if UIAccessibility.isReduceMotionEnabled {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let moved = await self.stepNavigator(direction)
                if moved, let initialSnapshot {
                    let fade = UIImageView(image: initialSnapshot)
                    fade.frame = self.view.bounds
                    self.view.addSubview(fade)
                    UIView.animate(withDuration: 0.22, animations: { fade.alpha = 0 }) { _ in
                        fade.removeFromSuperview()
                        self.isAnimating = false
                    }
                } else {
                    self.isAnimating = false
                }
            }
            return
        }

        let fold = installOverlay(
            frontImage: direction == .forward ? initialSnapshot : nil,
            underlayImage: direction == .backward ? initialSnapshot : nil,
            initialProgress: direction == .forward ? 0 : 1
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            let moved = await self.stepNavigator(direction)
            guard moved else {
                self.cleanupOverlay()
                self.isAnimating = false
                return
            }
            if direction == .backward {
                await self.waitNextRenderFrame()
                fold.updateFrontImage(self.capturePageSnapshot())
                fold.clearUnderlay()
            }
            self.animateFold(
                from: direction == .forward ? 0 : 1,
                to: direction == .forward ? 1 : 0,
                duration: 0.36
            ) { [weak self] in
                self?.cleanupOverlay()
                self?.isAnimating = false
            }
        }
    }

    // MARK: - Interação arrastando com o dedo

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let width = max(view.bounds.width, 1)
        let translation = gesture.translation(in: view)
        let velocity = gesture.velocity(in: view)

        switch gesture.state {
        case .began:
            guard !isAnimating else { return }
            let direction: Direction = velocity.x <= 0 ? .forward : .backward
            beginInteractiveTurn(direction)

        case .changed:
            guard let direction = activeDirection, let overlay else { return }
            let raw: CGFloat
            switch direction {
            case .forward:
                raw = max(0, min(1, -translation.x / width))
            case .backward:
                raw = max(0, min(1, 1 - max(0, translation.x) / width))
            }
            // Leve resistência elástica se o livro já estiver no início ou no fim.
            let visual: CGFloat
            if !navigationSucceeded && navigationTask == nil {
                visual = direction == .forward ? raw * 0.14 : 1 - (1 - raw) * 0.14
            } else {
                visual = raw
            }
            currentProgress = visual
            overlay.setProgress(visual)

        case .ended, .cancelled, .failed:
            guard let direction = activeDirection else { return }
            let cancelled = gesture.state != .ended
            finishInteractiveTurn(direction: direction, velocityX: velocity.x, cancelled: cancelled)

        default:
            break
        }
    }

    private func beginInteractiveTurn(_ direction: Direction) {
        activeDirection = direction
        navigationSucceeded = false
        let initialSnapshot = capturePageSnapshot()

        let startProgress: CGFloat = direction == .forward ? 0 : 1
        currentProgress = startProgress
        let fold = installOverlay(
            frontImage: direction == .forward ? initialSnapshot : nil,
            underlayImage: direction == .backward ? initialSnapshot : nil,
            initialProgress: startProgress
        )

        navigationTask = Task { @MainActor [weak self] in
            guard let self else { return false }
            let moved = await self.stepNavigator(direction)
            guard !Task.isCancelled else { return false }
            self.navigationSucceeded = moved
            if moved && direction == .backward {
                await self.waitNextRenderFrame()
                if !Task.isCancelled {
                    fold.updateFrontImage(self.capturePageSnapshot())
                }
            }
            return moved
        }
    }

    private func finishInteractiveTurn(direction: Direction, velocityX: CGFloat, cancelled: Bool) {
        isAnimating = true
        let pendingTask = navigationTask
        navigationTask = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            let moved: Bool
            if let pendingTask {
                moved = await pendingTask.value
            } else {
                moved = self.navigationSucceeded
            }

            let shouldComplete: Bool
            if cancelled || !moved {
                shouldComplete = false
            } else if direction == .forward {
                shouldComplete = self.currentProgress > 0.28 || velocityX < -380
            } else {
                shouldComplete = (1 - self.currentProgress) > 0.28 || velocityX > 380
            }

            let target: CGFloat
            if direction == .forward {
                target = shouldComplete ? 1 : 0
            } else {
                target = shouldComplete ? 0 : 1
            }

            let distance = abs(target - self.currentProgress)
            let duration = max(0.14, min(0.32, Double(distance) * 0.34))

            self.animateFold(from: self.currentProgress, to: target, duration: duration) { [weak self] in
                guard let self else { return }
                if !shouldComplete && moved {
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let reverse: Direction = direction == .forward ? .backward : .forward
                        _ = await self.stepNavigator(reverse)
                        await self.waitNextRenderFrame()
                        self.cleanupOverlay()
                        self.activeDirection = nil
                        self.isAnimating = false
                    }
                } else {
                    self.cleanupOverlay()
                    self.activeDirection = nil
                    self.isAnimating = false
                }
            }
        }
    }

    // MARK: - Helpers de Navegação e Snapshot

    private func stepNavigator(_ direction: Direction) async -> Bool {
        let options = NavigatorGoOptions(animated: false)
        switch direction {
        case .forward:
            return await navigator.goForward(options: options)
        case .backward:
            return await navigator.goBackward(options: options)
        }
    }

    private func capturePageSnapshot() -> UIImage? {
        let bounds = navigator.view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let renderer = UIGraphicsImageRenderer(bounds: bounds)
        return renderer.image { _ in
            navigator.view.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
    }

    private func waitNextRenderFrame() async {
        try? await Task.sleep(for: .milliseconds(32))
    }

    private func installOverlay(
        frontImage: UIImage?,
        underlayImage: UIImage?,
        initialProgress: CGFloat
    ) -> PageFoldOverlayView {
        cleanupOverlay()
        let fold = PageFoldOverlayView(
            frame: view.bounds,
            frontImage: frontImage,
            underlayImage: underlayImage,
            paperColor: paperColor
        )
        fold.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        fold.setProgress(initialProgress)
        view.addSubview(fold)
        overlay = fold
        return fold
    }

    private func animateFold(
        from start: CGFloat,
        to end: CGFloat,
        duration: CFTimeInterval,
        completion: @escaping () -> Void
    ) {
        stopDisplayLink()
        animationFrom = start
        animationTo = end
        animationDuration = max(duration, 0.01)
        animationStart = CACurrentMediaTime()
        animationCompletion = completion

        let link = CADisplayLink(target: self, selector: #selector(stepAnimation))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func stepAnimation() {
        let elapsed = CACurrentMediaTime() - animationStart
        let t = min(1, max(0, elapsed / animationDuration))
        // Curva cúbica ease-out para desaceleração natural da folha.
        let eased = 1 - pow(1 - t, 3)
        let value = animationFrom + (animationTo - animationFrom) * CGFloat(eased)
        currentProgress = value
        overlay?.setProgress(value)

        if t >= 1 {
            let done = animationCompletion
            stopDisplayLink()
            done?()
        }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        animationCompletion = nil
    }

    private func cleanupOverlay() {
        stopDisplayLink()
        overlay?.removeFromSuperview()
        overlay = nil
    }

    private func cancelInteractionImmediately() {
        navigationTask?.cancel()
        navigationTask = nil
        activeDirection = nil
        navigationSucceeded = false
        isAnimating = false
        cleanupOverlay()
    }
}

/// Camada visual 3D que renderiza a folha virando com perspectiva, brilho na dobra e sombra projetada.
private final class PageFoldOverlayView: UIView {
    private let underlayView = UIImageView()
    private let castShadowLayer = CAGradientLayer()
    private let pageContainer = UIView()
    private let frontImageView = UIImageView()
    private let pageShadingLayer = CAGradientLayer()
    private let spineEdgeLayer = CAGradientLayer()
    private var progress: CGFloat = 0

    init(frame: CGRect, frontImage: UIImage?, underlayImage: UIImage?, paperColor: UIColor) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true

        underlayView.contentMode = .scaleToFill
        underlayView.image = underlayImage
        underlayView.isHidden = underlayImage == nil
        addSubview(underlayView)

        castShadowLayer.colors = [
            UIColor.black.withAlphaComponent(0.38).cgColor,
            UIColor.black.withAlphaComponent(0.14).cgColor,
            UIColor.clear.cgColor
        ]
        castShadowLayer.locations = [0, 0.45, 1]
        castShadowLayer.startPoint = CGPoint(x: 0, y: 0.5)
        castShadowLayer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(castShadowLayer)

        pageContainer.backgroundColor = paperColor
        pageContainer.clipsToBounds = true
        pageContainer.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        addSubview(pageContainer)

        frontImageView.contentMode = .scaleToFill
        frontImageView.image = frontImage
        pageContainer.addSubview(frontImageView)

        // Sombreamento sutil que escurece a folha conforme ela gira para longe da luz.
        pageShadingLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.18).cgColor
        ]
        pageShadingLayer.startPoint = CGPoint(x: 0, y: 0.5)
        pageShadingLayer.endPoint = CGPoint(x: 1, y: 0.5)
        pageContainer.layer.addSublayer(pageShadingLayer)

        // Brilho suave na borda que simula a espessura e curvatura do papel.
        spineEdgeLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.white.withAlphaComponent(0.28).cgColor,
            UIColor.black.withAlphaComponent(0.22).cgColor
        ]
        spineEdgeLayer.locations = [0, 0.72, 1]
        spineEdgeLayer.startPoint = CGPoint(x: 0, y: 0.5)
        spineEdgeLayer.endPoint = CGPoint(x: 1, y: 0.5)
        pageContainer.layer.addSublayer(spineEdgeLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateFrontImage(_ image: UIImage?) {
        frontImageView.image = image
    }

    func clearUnderlay() {
        underlayView.isHidden = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        underlayView.frame = bounds
        applyTransform()
    }

    func setProgress(_ value: CGFloat) {
        progress = max(0, min(1, value))
        applyTransform()
    }

    private func applyTransform() {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        pageContainer.layer.transform = CATransform3DIdentity
        pageContainer.frame = bounds
        frontImageView.frame = pageContainer.bounds
        pageShadingLayer.frame = pageContainer.bounds
        spineEdgeLayer.frame = CGRect(x: max(0, w - 28), y: 0, width: 28, height: h)

        // Rotação 3D a partir da lombada esquerda (0° até ~105°) com perspectiva realista.
        var transform = CATransform3DIdentity
        transform.m34 = -1.0 / (w * 2.1)
        let angle = -progress * (.pi * 0.58)
        transform = CATransform3DRotate(transform, angle, 0, 1, 0)
        // Pequeno deslocamento horizontal no final para a folha sair completamente da tela.
        if progress > 0.78 {
            let tail = (progress - 0.78) / 0.22
            transform = CATransform3DTranslate(transform, -tail * 24, 0, 0)
        }
        pageContainer.layer.transform = transform

        let shadowIntensity = Float(sin(Double(progress) * .pi))
        pageShadingLayer.opacity = Float(progress) * 0.85
        spineEdgeLayer.opacity = shadowIntensity * 0.9

        // Sombra projetada sobre a página seguinte, acompanhando a borda projetada da folha.
        let projectedEdgeX = max(0, w * cos(progress * (.pi * 0.52)))
        let shadowWidth = max(24, w * 0.16 * CGFloat(shadowIntensity))
        castShadowLayer.frame = CGRect(x: projectedEdgeX, y: 0, width: shadowWidth, height: h)
        castShadowLayer.opacity = shadowIntensity

        CATransaction.commit()
    }
}

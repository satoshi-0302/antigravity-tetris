import AppKit
import SwiftUI
import UserNotifications

// MARK: - Theme

enum AppTheme: String, CaseIterable {
    case classic, neon, pastel

    var displayName: String {
        switch self {
        case .classic: return "Classic"
        case .neon: return "Neon"
        case .pastel: return "Pastel"
        }
    }

    var background: Color {
        switch self {
        case .classic: return Color.black
        case .neon: return Color(red: 0.03, green: 0.0, blue: 0.08)
        case .pastel: return Color(red: 0.10, green: 0.08, blue: 0.14)
        }
    }

    var gridLine: Color {
        switch self {
        case .classic: return Color.white.opacity(0.07)
        case .neon: return Color.cyan.opacity(0.12)
        case .pastel: return Color.purple.opacity(0.10)
        }
    }

    var textTint: Color {
        switch self {
        case .classic: return .white
        case .neon: return .cyan
        case .pastel: return Color(red: 0.9, green: 0.75, blue: 1.0)
        }
    }

    func blockColor(for kind: TetrominoKind) -> Color {
        switch self {
        case .classic:
            return kind.color
        case .neon:
            switch kind {
            case .i: return Color(red: 0.0, green: 1.0, blue: 1.0)
            case .j: return Color(red: 0.2, green: 0.4, blue: 1.0)
            case .l: return Color(red: 1.0, green: 0.45, blue: 0.0)
            case .o: return Color(red: 1.0, green: 0.9, blue: 0.0)
            case .s: return Color(red: 0.0, green: 1.0, blue: 0.3)
            case .t: return Color(red: 0.85, green: 0.0, blue: 1.0)
            case .z: return Color(red: 1.0, green: 0.1, blue: 0.2)
            }
        case .pastel:
            switch kind {
            case .i: return Color(red: 0.60, green: 0.88, blue: 0.98)
            case .j: return Color(red: 0.65, green: 0.75, blue: 1.00)
            case .l: return Color(red: 1.00, green: 0.80, blue: 0.65)
            case .o: return Color(red: 1.00, green: 0.97, blue: 0.72)
            case .s: return Color(red: 0.70, green: 0.98, blue: 0.78)
            case .t: return Color(red: 0.88, green: 0.70, blue: 0.98)
            case .z: return Color(red: 1.00, green: 0.72, blue: 0.72)
            }
        }
    }
}

// MARK: - Visual Effect Background

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    init(material: NSVisualEffectView.Material = .underWindowBackground, blendingMode: NSVisualEffectView.BlendingMode = .behindWindow) {
        self.material = material
        self.blendingMode = blendingMode
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

// MARK: - Layout

private enum TetrisLayout {
    static let columns: CGFloat = 10
    static let referenceRows: CGFloat = 20
    static let bottomVisibilitySafetyRows = 0
    static let minimumCellSize: CGFloat = 4
    static let pixelScale: CGFloat = 0.70
    static let outerPadding: CGFloat = 8
    static let minimumVisibleHeight: CGFloat = 480

    static func cellSize(for visibleHeight: CGFloat) -> CGFloat {
        let clampedHeight = max(minimumVisibleHeight, visibleHeight)
        let base = floor((clampedHeight - (outerPadding * 2)) / referenceRows)
        return max(minimumCellSize, floor(base * pixelScale))
    }

    static func rowCount(for visibleHeight: CGFloat) -> Int {
        let clampedHeight = max(minimumVisibleHeight, visibleHeight)
        let cell = cellSize(for: clampedHeight)
        let playableHeight = max(CGFloat(80.0), clampedHeight - (outerPadding * 2))
        let fullRows = max(Int(referenceRows), Int(floor(playableHeight / cell)))
        return max(1, fullRows - bottomVisibilitySafetyRows)
    }

    static func defaultRows() -> Int {
        let visibleHeight = NSScreen.main?.visibleFrame.height ?? minimumVisibleHeight
        return rowCount(for: visibleHeight)
    }

    static func windowFrame(in visible: NSRect, side: WindowDockSide, rows: Int) -> NSRect {
        let cell = cellSize(for: visible.height)
        let rowCount = CGFloat(max(1, rows))
        let width = floor((columns * cell) + (outerPadding * 2))
        let height = floor((rowCount * cell) + (outerPadding * 2))
        return NSRect(
            x: side == .left ? visible.minX : visible.maxX - width,
            y: visible.maxY - height,
            width: width,
            height: height
        )
    }

    static func minimumContentWidth() -> CGFloat {
        floor((columns * minimumCellSize) + (outerPadding * 2))
    }
}

// MARK: - Particle

private struct Particle: Identifiable {
    let id = UUID()
    var x: CGFloat
    var y: CGFloat
    var color: Color
    var size: CGFloat
    var vx: CGFloat
    var vy: CGFloat
    var life: CGFloat   // 1.0 → 0.0
}

// MARK: - TetrisView

struct TetrisView: View {
    @StateObject private var game: TetrisGame
    @StateObject private var audio = AudioManager()
    @AppStorage("autoPauseWhenInactive") private var autoPauseWhenInactive = true
    @AppStorage("controlScheme") private var controlSchemeRaw = ControlScheme.wasd.rawValue
    @AppStorage("theme") private var themeRaw = AppTheme.classic.rawValue

    @State private var lastKnownLines = 0
    @State private var lastKnownLevel = 1
    @State private var lastKnownCombo = -1
    @State private var actionObserverTokens: [NSObjectProtocol] = []
    @State private var keyEventMonitor: Any?

    // VFX
    @State private var lineClearFxProgress: CGFloat = 1
    @State private var lineClearFxStrength: CGFloat = 0
    @State private var lineClearFxSeed = 0
    @State private var lineClearShakeX: CGFloat = 0
    @State private var particles: [Particle] = []
    @State private var particleTimer: Timer?
    @State private var gridPulse: CGFloat = 0

    // Floating label
    @State private var floatingLabel: String = ""
    @State private var floatingLabelOpacity: Double = 0
    @State private var floatingLabelY: CGFloat = 0

    // Game over animation
    @State private var gameOverWaveRow: Int = -1
    @State private var gameOverTimer: Timer?

    var theme: AppTheme { AppTheme(rawValue: themeRaw) ?? .classic }

    init() {
        _game = StateObject(
            wrappedValue: TetrisGame(
                columns: Int(TetrisLayout.columns),
                rows: TetrisLayout.defaultRows()
            )
        )
    }

    var body: some View {
        GeometryReader { proxy in
            gameBoardGeometryContainer(proxy: proxy)
        }
        .background(WindowDockingView(side: game.dockSide, rows: TetrisLayout.defaultRows()))
        .onAppear {
            registerGameActionObservers()
            audio.resumeMusicIfNeeded()
            lastKnownLines = game.linesCleared
            lastKnownLevel = game.level
            syncTempo()
            withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                gridPulse = 1
            }
        }
        .onChange(of: game.linesCleared) { _, newValue in
            let clearedNow = max(0, newValue - lastKnownLines)
            if clearedNow > 0 { triggerLineClearEffect(clearedLines: clearedNow) }
            lastKnownLines = newValue
        }
        .onChange(of: game.comboCount) { _, combo in
            if combo > 0 {
                audio.play(.combo(level: combo))
                showFloatingLabel("COMBO ×\(combo + 1)", color: .orange)
            }
        }
        .onChange(of: game.lastMoveWasTSpin) { _, isTSpin in
            if isTSpin { audio.play(.tSpin); showFloatingLabel("T-SPIN!", color: .purple) }
        }
        .onChange(of: game.b2bActive) { _, active in
            if active { showFloatingLabel("BACK-TO-BACK!", color: .yellow) }
        }
        .onChange(of: game.level) { _, newLevel in
            if newLevel > lastKnownLevel {
                audio.play(.levelUp)
                showFloatingLabel("LEVEL \(newLevel)!", color: .green)
                lastKnownLevel = newLevel
            }
            syncTempo()
        }
        .onChange(of: game.stackHeight) { _, _ in syncTempo() }
        .onChange(of: game.isGameOver) { _, isGameOver in
            if isGameOver {
                audio.play(.gameOver)
                triggerGameOverAnimation()
                sendGameOverNotification()
            }
        }
        .onDisappear {
            clearGameActionObservers()
            audio.stopMusic()
            particleTimer?.invalidate()
            gameOverTimer?.invalidate()
        }
    }

    private func gameBoardGeometryContainer(proxy: GeometryProxy) -> some View {
        let playableWidth = max(80.0, proxy.size.width - (TetrisLayout.outerPadding * 2))
        let playableHeight = max(80.0, proxy.size.height - (TetrisLayout.outerPadding * 2))
        let widthLimitedCell = floor(playableWidth / CGFloat(game.columns))
        let heightCappedCell = floor(playableHeight / TetrisLayout.referenceRows)
        let cell = max(TetrisLayout.minimumCellSize, min(widthLimitedCell, heightCappedCell))
        let targetRows = max(Int(TetrisLayout.referenceRows), Int(floor(playableHeight / cell)) - TetrisLayout.bottomVisibilitySafetyRows)
        let boardSize = CGSize(width: cell * CGFloat(game.columns), height: cell * CGFloat(game.rows))

        let holdCellSize = max(4.0, floor(cell * 0.36))
        let holdTopPad = max(18.0, floor(cell * 1.2))
        let nextCellSize = max(4.0, floor(cell * 0.36))
        let nextTopPad = max(18.0, floor(cell * 1.2))

        return ZStack(alignment: .topLeading) {
            VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
            theme.background.opacity(0.72)  // tinted glass overlay

            BoardView(game: game, cellSize: cell, boardSize: boardSize, theme: theme, gameOverWaveRow: gameOverWaveRow)
                .overlay {
                    // Particles
                    if !particles.isEmpty {
                        ParticleView(particles: particles, boardSize: boardSize)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    // Row flash VFX
                    if lineClearFxStrength > 0 {
                        LineClearFXOverlay(
                            progress: lineClearFxProgress,
                            lines: game.lastClearedRowIndices,
                            boardSize: boardSize,
                            cellSize: cell
                        )
                        .allowsHitTesting(false)
                    }
                }
                .overlay {
                    // Lock delay gauge at bottom of active piece
                    if let piece = game.activePiece, game.lockDelayProgress > 0 {
                        LockDelayGauge(piece: piece, cellSize: cell, progress: game.lockDelayProgress, boardSize: boardSize)
                            .allowsHitTesting(false)
                    }
                }
                .offset(x: lineClearShakeX)
                .overlay(alignment: .topLeading) {
                    scoreLine
                        .padding(.top, 3)
                        .padding(.leading, 4)
                }
                .overlay(alignment: .topLeading) {
                    HoldOverlay(kind: game.holdPiece, cellSize: holdCellSize, theme: theme)
                        .padding(.top, holdTopPad)
                        .padding(.leading, 4)
                        .opacity(0.46)
                }
                .overlay(alignment: .topTrailing) {
                    NextOverlay(queue: Array(game.nextQueue.prefix(3)), cellSize: nextCellSize, theme: theme)
                        .padding(.top, nextTopPad)
                        .padding(.trailing, 4)
                        .opacity(0.46)
                }
                .overlay(alignment: .center) {
                    // Floating combo / special label
                    if floatingLabelOpacity > 0 {
                        Text(floatingLabel)
                            .font(.system(size: max(12, cell * 1.1), weight: .black, design: .monospaced))
                            .foregroundStyle(.white)
                            .shadow(color: .white, radius: 4)
                            .opacity(floatingLabelOpacity)
                            .offset(y: floatingLabelY)
                    }
                }
        }
        .padding(TetrisLayout.outerPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .onAppear { syncRowsIfNeeded(targetRows) }
        .onChange(of: targetRows) { _, v in syncRowsIfNeeded(v) }
    }

    // MARK: - HUD

    private var scoreLine: some View {
        HStack(spacing: 8) {
            Text("S:\(game.score)")
            Text("HI:\(game.highScore)")
            Text("L:\(game.linesCleared)")
            Text("LV:\(game.level)")
        }
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
        .foregroundStyle(theme.textTint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 5))
    }

    // MARK: - Sync

    private func syncTempo() {
        audio.updateMusicTempo(stackHeight: game.stackHeight, boardHeight: game.rows, level: game.level)
    }

    private func syncRowsIfNeeded(_ targetRows: Int) {
        guard targetRows != game.rows else { return }
        game.resizeRows(to: targetRows)
        syncTempo()
    }

    // MARK: - VFX Triggers

    private func triggerLineClearEffect(clearedLines: Int) {
        audio.play(.lineClear)

        // Spawn particles from cleared rows
        spawnParticles(rowColors: game.lastClearedRowColors, rowIndices: game.lastClearedRowIndices)

        let intensity = CGFloat(min(4, max(1, clearedLines)))
        lineClearFxStrength = intensity
        lineClearFxSeed = Int.random(in: 0...100_000)
        lineClearFxProgress = 0
        lineClearShakeX = intensity * 2.6

        withAnimation(.easeOut(duration: 0.06)) { lineClearShakeX = -(intensity * 1.8) }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.55)) { lineClearShakeX = 0 }
        withAnimation(.easeOut(duration: 0.42)) { lineClearFxProgress = 1 }

        let activeSeed = lineClearFxSeed
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) {
            guard lineClearFxSeed == activeSeed else { return }
            lineClearFxStrength = 0
        }
    }

    private func spawnParticles(rowColors: [[TetrominoKind?]], rowIndices: [Int]) {
        guard !rowColors.isEmpty else { return }
        let cols = game.columns

        // Estimate cell size for particle positioning
        let screenH = NSScreen.main?.visibleFrame.height ?? 800
        let cell = TetrisLayout.cellSize(for: screenH)

        var newParticles: [Particle] = []
        for (rowIdx, row) in zip(rowIndices, rowColors) {
            for col in 0..<min(cols, row.count) {
                guard let kind = row[col] else { continue }
                let color = kind.color
                let px = (CGFloat(col) + 0.5) * cell
                let py = (CGFloat(rowIdx) + 0.5) * cell
                let count = Int.random(in: 1...2)
                for _ in 0..<count {
                    let vx = CGFloat.random(in: -2...2)
                    let vy = CGFloat.random(in: 0.5...3.5)
                    newParticles.append(Particle(x: px, y: py, color: color, size: CGFloat.random(in: 2...4), vx: vx, vy: vy, life: 1.0))
                }
            }
        }
        particles.append(contentsOf: newParticles)

        particleTimer?.invalidate()
        let t = Timer(timeInterval: 0.033, repeats: true) { [weak particleTimer] _ in
            Task { @MainActor in
                self.particles = self.particles.compactMap { p -> Particle? in
                    var n = p
                    n.x += n.vx
                    n.y += n.vy
                    n.vy += 0.12
                    n.life -= 0.04
                    return n.life > 0 ? n : nil
                }
                if self.particles.isEmpty { particleTimer?.invalidate() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        particleTimer = t
    }

    private func showFloatingLabel(_ text: String, color: Color) {
        floatingLabel = text
        floatingLabelOpacity = 1.0
        floatingLabelY = 0

        withAnimation(.easeOut(duration: 0.8)) {
            floatingLabelOpacity = 0
            floatingLabelY = -30
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            floatingLabelY = 0
        }
    }

    private func triggerGameOverAnimation() {
        gameOverWaveRow = 0
        gameOverTimer?.invalidate()
        gameOverTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { _ in
            Task { @MainActor in
                if gameOverWaveRow < game.rows {
                    gameOverWaveRow += 1
                } else {
                    gameOverTimer?.invalidate()
                }
            }
        }
    }

    private func sendGameOverNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Game Over!"
        content.body = "Score: \(game.score)  Lines: \(game.linesCleared)  Level: \(game.level)"
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - Observers

    private func registerGameActionObservers() {
        guard actionObserverTokens.isEmpty else { return }
        registerKeyEventMonitorIfNeeded()

        let center = NotificationCenter.default
        actionObserverTokens = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    guard autoPauseWhenInactive else { return }
                    if game.pause() { audio.play(.pause) }
                }
            },
            // Auto-pause when window is minimized to Dock
            center.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    if game.pause() { audio.play(.pause) }
                }
            },
            center.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in audio.resumeMusicIfNeeded() }
            },
            center.addObserver(forName: .tetrisMoveLeft, object: nil, queue: .main) { _ in
                Task { @MainActor in if game.moveLeft() { audio.play(.move) } }
            },
            center.addObserver(forName: .tetrisMoveRight, object: nil, queue: .main) { _ in
                Task { @MainActor in if game.moveRight() { audio.play(.move) } }
            },
            center.addObserver(forName: .tetrisSoftDrop, object: nil, queue: .main) { _ in
                Task { @MainActor in if game.softDrop() { audio.play(.softDrop) } }
            },
            center.addObserver(forName: .tetrisHardDrop, object: nil, queue: .main) { _ in
                Task { @MainActor in if game.hardDrop() > 0 { audio.play(.hardDrop) } }
            },
            center.addObserver(forName: .tetrisRotateClockwise, object: nil, queue: .main) { _ in
                Task { @MainActor in if game.rotateClockwise() { audio.play(.rotate) } }
            },
            center.addObserver(forName: .tetrisRotateCounterClockwise, object: nil, queue: .main) { _ in
                Task { @MainActor in if game.rotateCounterClockwise() { audio.play(.rotate) } }
            },
            center.addObserver(forName: .tetrisHold, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    if game.holdCurrentPiece() {
                        audio.play(.hold)
                        syncTempo()
                    }
                }
            },
            center.addObserver(forName: .tetrisTogglePause, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    if game.isPaused {
                        if game.resume() { audio.play(.resume); audio.resumeMusicIfNeeded() }
                    } else if game.pause() {
                        audio.play(.pause)
                    }
                }
            },
            center.addObserver(forName: .tetrisRestart, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    game.startNewGame()
                    lastKnownLines = 0
                    lastKnownLevel = 1
                    particles = []
                    particleTimer?.invalidate()
                    gameOverWaveRow = -1
                    gameOverTimer?.invalidate()
                    audio.play(.restart)
                    audio.resumeMusicIfNeeded()
                    syncTempo()
                }
            },
            center.addObserver(forName: .tetrisToggleMusic, object: nil, queue: .main) { _ in
                Task { @MainActor in audio.musicEnabled.toggle() }
            },
            center.addObserver(forName: .tetrisToggleEffects, object: nil, queue: .main) { _ in
                Task { @MainActor in audio.effectsEnabled.toggle() }
            },
            center.addObserver(forName: .tetrisDockLeft, object: nil, queue: .main) { _ in
                Task { @MainActor in game.dockSide = .left }
            },
            center.addObserver(forName: .tetrisDockRight, object: nil, queue: .main) { _ in
                Task { @MainActor in game.dockSide = .right }
            }
        ]
    }

    private func clearGameActionObservers() {
        let center = NotificationCenter.default
        actionObserverTokens.forEach(center.removeObserver)
        actionObserverTokens.removeAll()
        if let keyEventMonitor {
            NSEvent.removeMonitor(keyEventMonitor)
            self.keyEventMonitor = nil
        }
    }

    private func registerKeyEventMonitorIfNeeded() {
        guard keyEventMonitor == nil else { return }
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            handleKeyEvent(event) ? nil : event
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        // Any key restarts on game over
        if game.isGameOver {
            NotificationCenter.default.post(name: .tetrisRestart, object: nil)
            return true
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.command) || modifiers.contains(.control) || modifiers.contains(.option) { return false }
        guard let name = keyEventToAction(event) else { return false }
        NotificationCenter.default.post(name: name, object: nil)
        return true
    }

    private func keyEventToAction(_ event: NSEvent) -> Notification.Name? {
        switch event.keyCode {
        case 49: return .tetrisHardDrop
        case 8:  return .tetrisHold
        case 35: return .tetrisTogglePause
        case 15: return .tetrisRestart
        default: break
        }
        let scheme = ControlScheme(rawValue: controlSchemeRaw) ?? .wasd
        switch scheme {
        case .wasd:
            guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return nil }
            switch chars {
            case "a": return .tetrisMoveLeft
            case "d": return .tetrisMoveRight
            case "s": return .tetrisSoftDrop
            case "w": return .tetrisRotateClockwise
            case "q": return .tetrisRotateCounterClockwise
            default: return nil
            }
        case .arrows:
            switch event.keyCode {
            case 123: return .tetrisMoveLeft
            case 124: return .tetrisMoveRight
            case 125: return .tetrisSoftDrop
            case 126: return .tetrisRotateClockwise
            default:
                guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return nil }
                return chars == "z" ? .tetrisRotateCounterClockwise : nil
            }
        }
    }
}

// MARK: - Particle View

private struct ParticleView: View {
    let particles: [Particle]
    let boardSize: CGSize

    var body: some View {
        Canvas { context, _ in
            for p in particles {
                let rect = CGRect(x: p.x - p.size / 2, y: p.y - p.size / 2, width: p.size, height: p.size)
                context.opacity = p.life
                context.fill(Path(rect), with: .color(p.color))
            }
        }
        .frame(width: boardSize.width, height: boardSize.height)
        .clipped()
        .allowsHitTesting(false)
    }
}

// MARK: - Lock Delay Gauge

private struct LockDelayGauge: View {
    let piece: ActivePiece
    let cellSize: CGFloat
    let progress: Double
    let boardSize: CGSize

    var body: some View {
        let blocks = piece.blocks
        let maxY = blocks.map(\.y).max() ?? 0
        let minX = blocks.filter { $0.y == maxY }.map(\.x).min() ?? 0
        let maxX = blocks.filter { $0.y == maxY }.map(\.x).max() ?? 0

        let gx = CGFloat(minX) * cellSize
        let gy = CGFloat(maxY + 1) * cellSize
        let gw = CGFloat(maxX - minX + 1) * cellSize
        let gh = max(2, cellSize * 0.12)

        Rectangle()
            .fill(
                LinearGradient(
                    colors: [Color.green, .yellow, .red],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .opacity(0.85)
            )
            .frame(width: gw * (1 - progress), height: gh)
            .position(x: gx + gw * (1 - progress) / 2, y: gy + gh / 2)
            .frame(width: boardSize.width, height: boardSize.height, alignment: .topLeading)
    }
}

// MARK: - Line Clear FX

private struct LineClearFXOverlay: View {
    let progress: CGFloat
    let lines: [Int]
    let boardSize: CGSize
    let cellSize: CGFloat

    private var clampedProgress: CGFloat { min(max(progress, 0), 1) }
    private var fadeOut: CGFloat { 1 - clampedProgress }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white.opacity(Double(fadeOut * 0.08)).blendMode(.screen)

            ForEach(lines, id: \.self) { row in
                let yPos = CGFloat(row) * cellSize

                Rectangle()
                    .fill(Color.white)
                    .frame(width: boardSize.width, height: cellSize)
                    .offset(y: yPos)
                    .opacity(Double(fadeOut))
                    .blendMode(.screen)
                    .shadow(color: .white, radius: cellSize * 0.5)

                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Color.clear, Color.cyan.opacity(0.8), Color.white, Color.cyan.opacity(0.8), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: boardSize.width, height: cellSize * 1.5)
                    .offset(y: yPos - (cellSize * 0.25))
                    .opacity(Double(fadeOut * 0.8))
                    .blendMode(.screen)
                    .blur(radius: cellSize * 0.3)
            }
        }
        .frame(width: boardSize.width, height: boardSize.height, alignment: .topLeading)
        .clipped()
    }
}

// MARK: - Board View

private struct BoardView: View {
    @ObservedObject var game: TetrisGame
    let cellSize: CGFloat
    let boardSize: CGSize
    let theme: AppTheme
    let gameOverWaveRow: Int

    var body: some View {
        let activeCells = Set(game.activePiece?.blocks ?? [])
        let ghostCells = Set(game.ghostBlocks())
        let activeKind = game.activePiece?.kind

        ZStack(alignment: .topLeading) {
            Rectangle().fill(theme.background)
            Rectangle().stroke(theme.gridLine, lineWidth: 1)

            ForEach(0..<game.rows, id: \.self) { row in
                ForEach(0..<game.columns, id: \.self) { column in
                    cellView(
                        point: GridPoint(x: column, y: row),
                        activeCells: activeCells,
                        ghostCells: ghostCells,
                        activeKind: activeKind,
                        gameOver: row < gameOverWaveRow
                    )
                    .frame(width: cellSize, height: cellSize)
                    .position(
                        x: (CGFloat(column) * cellSize) + (cellSize / 2),
                        y: (CGFloat(row) * cellSize) + (cellSize / 2)
                    )
                }
            }
        }
        .drawingGroup()  // Offload rendering to GPU compositor
        .frame(width: boardSize.width, height: boardSize.height)
    }

    @ViewBuilder
    private func cellView(
        point: GridPoint,
        activeCells: Set<GridPoint>,
        ghostCells: Set<GridPoint>,
        activeKind: TetrominoKind?,
        gameOver: Bool
    ) -> some View {
        if gameOver {
            // Game over collapse: replaced with a falling gray block
            block(color: Color.gray.opacity(0.4), isGhost: true)
        } else if let kind = activeKind, activeCells.contains(point) {
            block(color: theme.blockColor(for: kind), isGhost: false)
        } else if let placedKind = game.board[point.y][point.x] {
            block(color: theme.blockColor(for: placedKind), isGhost: false)
        } else if ghostCells.contains(point) {
            // Colored ghost matching active piece
            if let kind = activeKind {
                block(color: theme.blockColor(for: kind).opacity(0.25), isGhost: true)
            }
        } else {
            Rectangle()
                .fill(theme.background)
                .overlay(Rectangle().stroke(theme.gridLine, lineWidth: 0.5))
        }
    }

    private func block(color: Color, isGhost: Bool) -> some View {
        let fillOpacity: Double = isGhost ? 0.28 : 0.96
        let highlightOpacity: Double = isGhost ? 0.08 : 0.44
        let edgeShadowOpacity: Double = isGhost ? 0.08 : 0.42
        let glowOpacity: Double = isGhost ? 0.06 : 0.22

        let c1 = color.opacity(fillOpacity)
        let c2 = color.opacity(fillOpacity * 0.86)
        let c3 = color.opacity(fillOpacity * 0.64)
        let gradient = LinearGradient(colors: [c1, c2, c3], startPoint: .topLeading, endPoint: .bottomTrailing)

        let topH = max(1, cellSize * 0.12)
        let bottomH = max(1, cellSize * 0.14)
        let strokeColor = Color.white.opacity(isGhost ? 0.18 : 0.10)
        let shadowRadius = isGhost ? CGFloat(0) : max(1, cellSize * 0.16)
        let shadowY = max(0.5, cellSize * 0.05)

        return Rectangle()
            .fill(gradient)
            .overlay(alignment: .top)      { Rectangle().fill(Color.white.opacity(highlightOpacity)).frame(height: topH) }
            .overlay(alignment: .leading)  { Rectangle().fill(Color.white.opacity(highlightOpacity * 0.74)).frame(width: topH) }
            .overlay(alignment: .bottom)   { Rectangle().fill(Color.black.opacity(edgeShadowOpacity)).frame(height: bottomH) }
            .overlay(alignment: .trailing) { Rectangle().fill(Color.black.opacity(edgeShadowOpacity * 0.82)).frame(width: bottomH) }
            .overlay(Rectangle().stroke(strokeColor, lineWidth: 1))
            .shadow(color: color.opacity(glowOpacity), radius: shadowRadius, x: 0, y: shadowY)
    }
}

// MARK: - Piece Preview

private struct PiecePreview: View {
    let kind: TetrominoKind
    let cellSize: CGFloat
    let theme: AppTheme

    var body: some View {
        let points = Set(kind.rotations[0])
        VStack(spacing: 1) {
            ForEach(0..<4, id: \.self) { row in
                HStack(spacing: 1) {
                    ForEach(0..<4, id: \.self) { column in
                        let filled = points.contains(GridPoint(x: column, y: row))
                        Rectangle()
                            .fill(filled ? theme.blockColor(for: kind) : Color.clear)
                            .frame(width: cellSize, height: cellSize)
                    }
                }
            }
        }
    }
}

// MARK: - Next / Hold Overlays

private struct NextOverlay: View {
    let queue: [TetrominoKind]
    let cellSize: CGFloat
    let theme: AppTheme

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(queue.enumerated()), id: \.offset) { _, kind in
                PiecePreview(kind: kind, cellSize: cellSize, theme: theme)
            }
        }
    }
}

private struct HoldOverlay: View {
    let kind: TetrominoKind?
    let cellSize: CGFloat
    let theme: AppTheme

    var body: some View {
        if let kind {
            PiecePreview(kind: kind, cellSize: cellSize, theme: theme)
        } else {
            Rectangle()
                .fill(Color.clear)
                .frame(width: cellSize * 4, height: cellSize * 4)
        }
    }
}

// MARK: - Window Docking

private struct WindowDockingView: NSViewRepresentable {
    let side: WindowDockSide
    let rows: Int

    func makeNSView(context: Context) -> DockingNSView {
        let view = DockingNSView()
        view.side = side
        view.rows = rows
        return view
    }

    func updateNSView(_ nsView: DockingNSView, context: Context) {
        nsView.side = side
        nsView.rows = rows
        nsView.applyDockingIfNeeded()
    }
}

private final class DockingNSView: NSView {
    var side: WindowDockSide = .right
    var rows: Int = Int(TetrisLayout.referenceRows)
    private var hasAppliedInitialFrame = false
    private var lastAppliedSide: WindowDockSide = .right

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyDockingIfNeeded()
    }

    func applyDockingIfNeeded() {
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let window = self.window,
                  let screen = window.screen ?? NSScreen.main
            else { return }

            // One-time window transparency setup
            if !hasAppliedInitialFrame {
                window.isOpaque = false
                window.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.0)
                window.hasShadow = true
            }

            let visible = screen.visibleFrame
            let targetContent = TetrisLayout.windowFrame(in: visible, side: side, rows: rows)
            let sizingFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContent.size))
            let fixedHeight = sizingFrame.height
            let minWidthFrame = window.frameRect(
                forContentRect: NSRect(origin: .zero, size: NSSize(width: TetrisLayout.minimumContentWidth(), height: targetContent.height))
            ).width
            let maxWidthFrame = visible.width
            let preferredWidth = !hasAppliedInitialFrame || side != lastAppliedSide ? sizingFrame.width : window.frame.width
            let targetWidth = min(max(preferredWidth, minWidthFrame), maxWidthFrame)

            var targetFrame = window.frame
            targetFrame.size.width = targetWidth
            targetFrame.size.height = fixedHeight
            targetFrame.origin = CGPoint(
                x: side == .left ? visible.minX : visible.maxX - targetWidth,
                y: visible.maxY - fixedHeight
            )

            if abs(window.frame.minX - targetFrame.minX) > 0.5 ||
               abs(window.frame.minY - targetFrame.minY) > 0.5 ||
               abs(window.frame.width - targetFrame.width) > 0.5 ||
               abs(window.frame.height - targetFrame.height) > 0.5 {
                window.setFrame(targetFrame, display: true, animate: true)
            }

            window.minSize = NSSize(width: minWidthFrame, height: fixedHeight)
            window.maxSize = NSSize(width: maxWidthFrame, height: fixedHeight)
            hasAppliedInitialFrame = true
            lastAppliedSide = side
        }
    }
}

import Foundation
import Combine
import SwiftUI

struct ActivePiece {
    var kind: TetrominoKind
    var position: GridPoint
    var rotationIndex: Int
    
    var blocks: [GridPoint] {
        kind.rotations[rotationIndex].map { $0 + position }
    }
}

enum WindowDockSide: String, Codable {
    case left
    case right
}

@MainActor
final class TetrisGame: ObservableObject {
    @Published var columns: Int
    @Published var rows: Int
    
    @Published var board: [[TetrominoKind?]]
    @Published var activePiece: ActivePiece?
    @Published var nextQueue: [TetrominoKind] = []
    @Published var holdPiece: TetrominoKind?
    
    @Published var score: Int = 0
    @Published var linesCleared: Int = 0
    @Published var lastClearedRowIndices: [Int] = []
    @Published var lastClearedRowColors: [[TetrominoKind?]] = []   // for particles
    @Published var level: Int = 1
    @Published var isGameOver: Bool = false
    @Published var isPaused: Bool = false
    @Published var stackHeight: Int = 0
    
    // Combo & special move state
    @Published var comboCount: Int = -1
    @Published var lastMoveWasTSpin: Bool = false
    @Published var b2bActive: Bool = false
    @Published var lockDelayProgress: Double = 0  // 0=full, 1=locked
    
    // High score
    @AppStorage("highScore") var highScore: Int = 0
    @AppStorage("dockSide") var dockSideRaw: String = WindowDockSide.right.rawValue
    
    var dockSide: WindowDockSide {
        get { WindowDockSide(rawValue: dockSideRaw) ?? .right }
        set { dockSideRaw = newValue.rawValue }
    }
    
    private var randomizer = TetrominoRandomizer()
    private var canHold: Bool = true
    private var gravityTimer: Timer?
    private var lockTimer: Timer?
    private var lockDelayTimer: Timer?
    private var isInLockPhase: Bool = false
    private var lockResetCount: Int = 0
    private let maxLockResets = 15
    private let lockDelaySeconds: Double = 0.35
    private var lastClearWasSpecial: Bool = false
    private var sessionStart: Date = Date()  // for B2B tracking
    
    init(columns: Int = 10, rows: Int = 20) {
        self.columns = columns
        self.rows = rows
        self.board = Array(repeating: Array(repeating: nil, count: columns), count: rows)
        startNewGame()
    }
    
    func startNewGame() {
        gravityTimer?.invalidate()
        lockTimer?.invalidate()
        lockDelayTimer?.invalidate()
        score = 0
        linesCleared = 0
        level = 1
        isGameOver = false
        isPaused = false
        holdPiece = nil
        canHold = true
        comboCount = -1
        lastMoveWasTSpin = false
        b2bActive = false
        lockDelayProgress = 0
        isInLockPhase = false
        lockResetCount = 0
        lastClearWasSpecial = false
        sessionStart = Date()
        randomizer = TetrominoRandomizer()
        nextQueue.removeAll()
        board = Array(repeating: Array(repeating: nil, count: columns), count: rows)
        ensureQueue()
        spawnPiece()
        startGravityTimer()
        updateStackHeight()
    }
    
    func resizeRows(to newRows: Int) {
        guard newRows > 0, newRows != rows else { return }
        
        let delta = newRows - rows
        var newBoard = Array(repeating: Array<TetrominoKind?>(repeating: nil, count: columns), count: newRows)
        
        for y in 0..<min(rows, newRows) {
            let oldY = rows - 1 - y
            let newY = newRows - 1 - y
            newBoard[newY] = board[oldY]
        }
        
        board = newBoard
        rows = newRows
        
        if let currentPiece = activePiece {
            var updatedPiece = currentPiece
            updatedPiece.position.y += delta
            
            if collides(piece: updatedPiece) {
                while collides(piece: updatedPiece) && updatedPiece.position.y > 0 {
                    updatedPiece.position.y -= 1
                }
                if collides(piece: updatedPiece) {
                    lockPiece()
                } else {
                    activePiece = updatedPiece
                }
            } else {
                activePiece = updatedPiece
            }
        }
        updateStackHeight()
    }
    
    // MARK: - Timer Management
    
    private func startGravityTimer() {
        gravityTimer?.invalidate()
        guard !isGameOver && !isPaused else { return }
        
        // Level 10 = 3x speed: delay = 1.0 * (1/3)^((level-1)/9)
        // At L1: 1.0s, L10: ~0.333s, smoothly exponential between
        let exponent = Double(level - 1) / 9.0
        let delay = max(0.04, 1.0 * pow(1.0 / 3.0, exponent))
        
        let t = Timer(timeInterval: delay, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        gravityTimer = t
    }
    
    private func startLockDelay() {
        guard !isInLockPhase else { return }
        isInLockPhase = true
        lockDelayProgress = 0
        lockResetCount = 0
        
        let start = Date()
        lockDelayTimer?.invalidate()
        let t = Timer(timeInterval: 0.016, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isInLockPhase else { return }
                let elapsed = Date().timeIntervalSince(start)
                self.lockDelayProgress = min(1, elapsed / self.lockDelaySeconds)
                if elapsed >= self.lockDelaySeconds {
                    self.lockDelayTimer?.invalidate()
                    self.lockDelayTimer = nil
                    self.isInLockPhase = false
                    self.lockDelayProgress = 0
                    self.lockPiece()
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        lockDelayTimer = t
    }
    
    private func resetLockDelay() {
        guard isInLockPhase, lockResetCount < maxLockResets else { return }
        lockResetCount += 1
        lockDelayTimer?.invalidate()
        lockDelayTimer = nil
        isInLockPhase = false
        lockDelayProgress = 0
    }
    
    // MARK: - Pause / Resume
    
    @discardableResult
    func togglePause() -> Bool {
        if isPaused { return resume() }
        return pause()
    }
    
    @discardableResult
    func pause() -> Bool {
        guard !isGameOver, !isPaused else { return false }
        isPaused = true
        gravityTimer?.invalidate()
        lockDelayTimer?.invalidate()
        lockDelayTimer = nil
        isInLockPhase = false
        return true
    }
    
    @discardableResult
    func resume() -> Bool {
        guard !isGameOver, isPaused else { return false }
        isPaused = false
        startGravityTimer()
        return true
    }
    
    // MARK: - Tick
    
    func tick() {
        if attemptMove(dx: 0, dy: 1) {
            // moved down — cancel any lock delay
            if isInLockPhase {
                lockDelayTimer?.invalidate()
                lockDelayTimer = nil
                isInLockPhase = false
                lockDelayProgress = 0
            }
        } else {
            // can't fall — start lock delay if not already in it
            startLockDelay()
        }
    }
    
    // MARK: - Input Actions
    
    @discardableResult
    func moveLeft() -> Bool {
        guard !isPaused, !isGameOver else { return false }
        let moved = attemptMove(dx: -1, dy: 0)
        if moved && isInLockPhase { resetLockDelay() }
        return moved
    }
    
    @discardableResult
    func moveRight() -> Bool {
        guard !isPaused, !isGameOver else { return false }
        let moved = attemptMove(dx: 1, dy: 0)
        if moved && isInLockPhase { resetLockDelay() }
        return moved
    }
    
    @discardableResult
    func softDrop() -> Bool {
        guard !isPaused, !isGameOver else { return false }
        let success = attemptMove(dx: 0, dy: 1)
        if success {
            score += 1
            if isInLockPhase {
                lockDelayTimer?.invalidate()
                lockDelayTimer = nil
                isInLockPhase = false
                lockDelayProgress = 0
            }
        }
        return success
    }
    
    @discardableResult
    func hardDrop() -> Int {
        guard !isPaused, !isGameOver, let _ = activePiece else { return 0 }
        lockDelayTimer?.invalidate()
        lockDelayTimer = nil
        isInLockPhase = false
        lockDelayProgress = 0
        var dropDistance = 0
        while attemptMove(dx: 0, dy: 1) {
            dropDistance += 1
            score += 2
        }
        lockPiece()
        return dropDistance
    }
    
    @discardableResult
    func rotateClockwise() -> Bool {
        guard !isPaused, !isGameOver else { return false }
        let rotated = attemptRotation(direction: 1)
        if rotated && isInLockPhase { resetLockDelay() }
        return rotated
    }
    
    @discardableResult
    func rotateCounterClockwise() -> Bool {
        guard !isPaused, !isGameOver else { return false }
        let rotated = attemptRotation(direction: -1)
        if rotated && isInLockPhase { resetLockDelay() }
        return rotated
    }
    
    @discardableResult
    func holdCurrentPiece() -> Bool {
        guard !isPaused, !isGameOver, canHold, let current = activePiece else { return false }
        
        lockDelayTimer?.invalidate()
        lockDelayTimer = nil
        isInLockPhase = false
        lockDelayProgress = 0
        
        let previousHold = holdPiece
        holdPiece = current.kind
        canHold = false
        
        if let toSpawn = previousHold {
            activatePiece(kind: toSpawn)
        } else {
            spawnPiece()
        }
        return true
    }
    
    // MARK: - Mechanics
    
    func ghostBlocks() -> [GridPoint] {
        guard var ghost = activePiece else { return [] }
        while !collides(piece: ActivePiece(kind: ghost.kind, position: GridPoint(x: ghost.position.x, y: ghost.position.y + 1), rotationIndex: ghost.rotationIndex)) {
            ghost.position.y += 1
        }
        return ghost.blocks
    }
    
    private func ensureQueue() {
        while nextQueue.count < 7 {
            nextQueue.insert(randomizer.next(), at: 0)
        }
    }
    
    private func spawnPiece() {
        ensureQueue()
        let kind = nextQueue.removeLast()
        ensureQueue()
        activatePiece(kind: kind)
    }
    
    private func activatePiece(kind: TetrominoKind) {
        let rotations = kind.rotations[0]
        let minX = rotations.map { $0.x }.min() ?? 0
        let maxX = rotations.map { $0.x }.max() ?? 0
        let width = maxX - minX + 1
        
        let startX = (columns - width) / 2 - minX
        let newPiece = ActivePiece(kind: kind, position: GridPoint(x: startX, y: 0), rotationIndex: 0)
        
        if collides(piece: newPiece) {
            isGameOver = true
            activePiece = nil
            gravityTimer?.invalidate()
            lockDelayTimer?.invalidate()
            lockDelayTimer = nil
            if score > highScore { highScore = score }
            saveScoreToHistory()
        } else {
            activePiece = newPiece
            lastMoveWasTSpin = false
            startGravityTimer()
        }
    }
    
    private func saveScoreToHistory() {
        let duration = Int(Date().timeIntervalSince(sessionStart))
        let dateStr = ISO8601DateFormatter().string(from: Date())
        let line = "\(dateStr ),\(score),\(linesCleared),\(level),\(duration)\n"
        let csvURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/antigravity-tetris-scores.csv")
        if !FileManager.default.fileExists(atPath: csvURL.path) {
            let header = "date,score,lines,level,duration_seconds\n"
            try? header.write(to: csvURL, atomically: true, encoding: .utf8)
        }
        if let fileHandle = try? FileHandle(forWritingTo: csvURL) {
            fileHandle.seekToEndOfFile()
            if let data = line.data(using: .utf8) { fileHandle.write(data) }
            fileHandle.closeFile()
        }
    }
    
    private func attemptMove(dx: Int, dy: Int) -> Bool {
        guard var piece = activePiece else { return false }
        piece.position.x += dx
        piece.position.y += dy
        
        if !collides(piece: piece) {
            activePiece = piece
            if dx != 0 || dy < 0 { lastMoveWasTSpin = false }
            return true
        }
        return false
    }
    
    private func attemptRotation(direction: Int) -> Bool {
        guard var piece = activePiece else { return false }
        let totalRotations = piece.kind.rotations.count
        piece.rotationIndex = (piece.rotationIndex + direction + totalRotations) % totalRotations
        
        if !collides(piece: piece) {
            activePiece = piece
            lastMoveWasTSpin = checkTSpin(piece: piece)
            return true
        }
        
        // Wall kicks
        var kickedPiece = piece
        kickedPiece.position.x += 1
        if !collides(piece: kickedPiece) {
            activePiece = kickedPiece
            lastMoveWasTSpin = checkTSpin(piece: kickedPiece)
            return true
        }
        kickedPiece = piece
        kickedPiece.position.x -= 1
        if !collides(piece: kickedPiece) {
            activePiece = kickedPiece
            lastMoveWasTSpin = checkTSpin(piece: kickedPiece)
            return true
        }
        kickedPiece = piece
        kickedPiece.position.x += 2
        if !collides(piece: kickedPiece) {
            activePiece = kickedPiece
            lastMoveWasTSpin = checkTSpin(piece: kickedPiece)
            return true
        }
        kickedPiece = piece
        kickedPiece.position.x -= 2
        if !collides(piece: kickedPiece) {
            activePiece = kickedPiece
            lastMoveWasTSpin = checkTSpin(piece: kickedPiece)
            return true
        }
        return false
    }
    
    // T-spin: 3-corner rule
    private func checkTSpin(piece: ActivePiece) -> Bool {
        guard piece.kind == .t else { return false }
        // Center of T-piece relative to position
        let cx = piece.position.x + 1
        let cy = piece.position.y + 1
        let corners = [
            GridPoint(x: cx - 1, y: cy - 1),
            GridPoint(x: cx + 1, y: cy - 1),
            GridPoint(x: cx - 1, y: cy + 1),
            GridPoint(x: cx + 1, y: cy + 1)
        ]
        let filled = corners.filter { isOccupied($0) }.count
        return filled >= 3
    }
    
    private func isOccupied(_ point: GridPoint) -> Bool {
        if point.x < 0 || point.x >= columns || point.y >= rows { return true }
        if point.y < 0 { return false }
        return board[point.y][point.x] != nil
    }
    
    private func lockPiece() {
        guard let piece = activePiece else { return }
        
        for point in piece.blocks {
            guard point.y >= 0 && point.y < rows && point.x >= 0 && point.x < columns else { continue }
            board[point.y][point.x] = piece.kind
        }
        
        clearCompleteLines()
        updateStackHeight()
        canHold = true
        spawnPiece()
    }
    
    private func clearCompleteLines() {
        var linesToClear: [Int] = []
        for y in 0..<rows {
            if !board[y].contains(where: { $0 == nil }) {
                linesToClear.append(y)
            }
        }
        
        guard !linesToClear.isEmpty else {
            // No clear = reset combo
            comboCount = -1
            lastMoveWasTSpin = false
            return
        }
        
        // Save colors for particles before clearing
        lastClearedRowColors = linesToClear.map { board[$0] }
        
        var newBoard: [[TetrominoKind?]] = []
        for y in 0..<rows {
            if !linesToClear.contains(y) {
                newBoard.append(board[y])
            }
        }
        let emptyRows = Array(repeating: Array<TetrominoKind?>(repeating: nil, count: columns), count: linesToClear.count)
        board = emptyRows + newBoard
        
        lastClearedRowIndices = linesToClear
        let clearedCount = linesToClear.count
        linesCleared += clearedCount
        
        // Combo
        comboCount += 1
        
        // Determine if this is special (tetris or T-spin)
        let isTetris = clearedCount == 4
        let isTSpin = lastMoveWasTSpin && clearedCount >= 1
        let isSpecial = isTetris || isTSpin
        
        // Base score
        var baseScore: Int
        if isTSpin {
            switch clearedCount {
            case 1: baseScore = 800 * level
            case 2: baseScore = 1200 * level
            case 3: baseScore = 1600 * level
            default: baseScore = 400 * level
            }
        } else {
            switch clearedCount {
            case 1: baseScore = 100 * level
            case 2: baseScore = 300 * level
            case 3: baseScore = 500 * level
            case 4: baseScore = 800 * level
            default: baseScore = 0
            }
        }
        
        // Back-to-Back bonus (+50%)
        if isSpecial && lastClearWasSpecial {
            b2bActive = true
            baseScore = Int(Double(baseScore) * 1.5)
        } else {
            b2bActive = false
        }
        lastClearWasSpecial = isSpecial
        
        // Combo bonus
        if comboCount > 0 {
            baseScore += 50 * comboCount * level
        }
        
        score += baseScore
        
        // Level up every 2 lines
        let newLevel = (linesCleared / 2) + 1
        if newLevel > level {
            level = newLevel
            startGravityTimer()
        }
        
        if score > highScore { highScore = score }
    }
    
    private func collides(piece: ActivePiece) -> Bool {
        for point in piece.blocks {
            if point.x < 0 || point.x >= columns || point.y >= rows { return true }
            if point.y < 0 { continue }
            if board[point.y][point.x] != nil { return true }
        }
        return false
    }
    
    private func updateStackHeight() {
        for y in 0..<rows {
            if board[y].contains(where: { $0 != nil }) {
                stackHeight = rows - y
                return
            }
        }
        stackHeight = 0
    }
}

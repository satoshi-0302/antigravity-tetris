import AVFoundation

enum SoundEffect {
    case move, rotate, softDrop, hardDrop, hold, lineClear, gameOver, pause, resume, restart
    case combo(level: Int)
    case tSpin
    case levelUp
}

@MainActor
final class AudioManager: ObservableObject {
    var musicEnabled: Bool = UserDefaults.standard.object(forKey: "musicEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(musicEnabled, forKey: "musicEnabled")
            updateMusicState()
        }
    }
    var effectsEnabled: Bool = UserDefaults.standard.object(forKey: "effectsEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(effectsEnabled, forKey: "effectsEnabled") }
    }
    
    private let engine = AVAudioEngine()
    private let mixer = AVAudioMixerNode()
    private let musicPlayer = AVAudioPlayerNode()
    private let varispeed = AVAudioUnitVarispeed()
    private var sfxPlayers: [AVAudioPlayerNode] = []
    
    private var musicBuffer: AVAudioPCMBuffer?
    private var sfxBuffers: [String: AVAudioPCMBuffer] = [:]
    
    private var isPlayingMusic = false
    private var musicWatchdog: Timer?
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100.0, channels: 1)!
    
    init() {
        setupEngine()
        generateBuffers()
    }
    
    private func setupEngine() {
        engine.attach(mixer)
        engine.attach(varispeed)
        engine.attach(musicPlayer)
        
        // musicPlayer -> varispeed -> mixer
        engine.connect(musicPlayer, to: varispeed, format: format)
        engine.connect(varispeed, to: mixer, format: format)
        
        for _ in 0..<8 {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: mixer, format: format)
            sfxPlayers.append(player)
        }
        
        engine.connect(mixer, to: engine.mainMixerNode, format: format)
        
        do {
            try engine.start()
        } catch {
            print("Failed to start audio engine: \(error)")
        }
    }
    
    private func updateMusicState() {
        if musicEnabled && !isPlayingMusic {
            startMusicLoop()
        } else if !musicEnabled && isPlayingMusic {
            musicPlayer.pause()
            isPlayingMusic = false
        }
    }
    
    func play(_ effect: SoundEffect) {
        guard effectsEnabled else { return }
        let key = bufferKey(effect)
        guard let buffer = sfxBuffers[key] else { return }
        
        let availablePlayer = sfxPlayers.first(where: { !$0.isPlaying }) ?? sfxPlayers[0]
        availablePlayer.stop()
        availablePlayer.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        availablePlayer.play()
    }
    
    func stopMusic() {
        musicWatchdog?.invalidate()
        musicWatchdog = nil
        musicPlayer.stop()
        isPlayingMusic = false
    }
    
    func resumeMusicIfNeeded() {
        if musicEnabled && !isPlayingMusic {
            startMusicLoop()
        }
    }
    
    func updateMusicTempo(stackHeight: Int, boardHeight: Int, level: Int) {
        // Level 1 = 1.0x, Level 10 = 1.35x (subtle)
        let levelBoost = Double(level - 1) * 0.038
        // Stack danger push: up to +0.15x when >80% full
        let dangerRatio = Double(stackHeight) / Double(max(1, boardHeight))
        let dangerBoost = max(0, (dangerRatio - 0.5)) * 0.3
        let rate = min(1.6, 1.0 + levelBoost + dangerBoost)
        varispeed.rate = Float(rate)
    }
    
    private func startMusicLoop() {
        guard let buffer = musicBuffer else { return }
        musicPlayer.stop()
        scheduleNextLoop(buffer: buffer)
        if !musicPlayer.isPlaying {
            musicPlayer.play()
        }
        isPlayingMusic = true
        startWatchdog()
    }
    
    private func scheduleNextLoop(buffer: AVAudioPCMBuffer) {
        musicPlayer.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                guard self.isPlayingMusic, self.musicEnabled else { return }
                self.scheduleNextLoop(buffer: buffer)
            }
        }
    }
    
    private func startWatchdog() {
        musicWatchdog?.invalidate()
        musicWatchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.isPlayingMusic, self.musicEnabled else { return }
                if !self.musicPlayer.isPlaying {
                    if !self.engine.isRunning {
                        try? self.engine.start()
                    }
                    self.musicPlayer.play()
                }
            }
        }
    }
    
    // MARK: - Buffer Key
    
    private func bufferKey(_ effect: SoundEffect) -> String {
        switch effect {
        case .move: return "move"
        case .rotate: return "rotate"
        case .softDrop: return "softDrop"
        case .hardDrop: return "hardDrop"
        case .hold: return "hold"
        case .lineClear: return "lineClear"
        case .gameOver: return "gameOver"
        case .pause: return "pause"
        case .resume: return "resume"
        case .restart: return "restart"
        case .combo(let level): return "combo_\(min(level, 8))"
        case .tSpin: return "tSpin"
        case .levelUp: return "levelUp"
        }
    }
    
    // MARK: - Synthesis

    private func generateBuffers() {
        sfxBuffers["move"]      = generateSweep(from: 400, to: 200, duration: 0.05)
        sfxBuffers["rotate"]    = generateSweep(from: 300, to: 600, duration: 0.08)
        sfxBuffers["softDrop"]  = generateTone(freq: 200, duration: 0.03)
        sfxBuffers["hardDrop"]  = generateSweep(from: 800, to: 100, duration: 0.15)
        sfxBuffers["hold"]      = generateTone(freq: 880, duration: 0.1)
        sfxBuffers["lineClear"] = generateChord(freqs: [523, 659, 784], duration: 0.22)
        sfxBuffers["gameOver"]  = generateSweep(from: 400, to: 50, duration: 1.0)
        sfxBuffers["pause"]     = generateSweep(from: 880, to: 440, duration: 0.15)
        sfxBuffers["resume"]    = generateSweep(from: 440, to: 880, duration: 0.15)
        sfxBuffers["restart"]   = generateTone(freq: 1000, duration: 0.3)
        sfxBuffers["tSpin"]     = generateChord(freqs: [440, 554, 659, 880], duration: 0.3)
        sfxBuffers["levelUp"]   = generateSweep(from: 440, to: 1320, duration: 0.35)
        
        // Combo sounds: rising pitch with combo level (1–8)
        let baseComboFreqs: [Double] = [330, 370, 415, 466, 523, 587, 659, 740]
        for (i, freq) in baseComboFreqs.enumerated() {
            sfxBuffers["combo_\(i + 1)"] = generateSweep(from: freq, to: freq * 1.5, duration: 0.12)
        }
        
        musicBuffer = generateMelody()
    }
    
    private func generateTone(freq: Double, duration: Double) -> AVAudioPCMBuffer {
        let sampleRate = format.sampleRate
        let frameCount = AVAudioFrameCount(duration * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        let channelData = buffer.floatChannelData![0]
        let omega = 2.0 * .pi * freq / sampleRate
        for i in 0..<Int(frameCount) {
            let env = 1.0 - (Double(i) / Double(frameCount))
            channelData[i] = Float(sin(Double(i) * omega) * env * 0.3)
        }
        return buffer
    }
    
    private func generateChord(freqs: [Double], duration: Double) -> AVAudioPCMBuffer {
        let sampleRate = format.sampleRate
        let frameCount = AVAudioFrameCount(duration * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        let channelData = buffer.floatChannelData![0]
        for i in 0..<Int(frameCount) {
            let env = 1.0 - (Double(i) / Double(frameCount))
            var val: Double = 0
            for freq in freqs {
                val += sin(2.0 * .pi * freq * Double(i) / sampleRate)
            }
            channelData[i] = Float(val / Double(freqs.count) * env * 0.28)
        }
        return buffer
    }
    
    private func generateSweep(from startFreq: Double, to endFreq: Double, duration: Double) -> AVAudioPCMBuffer {
        let sampleRate = format.sampleRate
        let frameCount = AVAudioFrameCount(duration * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        let channelData = buffer.floatChannelData![0]
        var phase = 0.0
        for i in 0..<Int(frameCount) {
            let progress = Double(i) / Double(frameCount)
            let freq = startFreq + (endFreq - startFreq) * progress
            phase += 2.0 * .pi * freq / sampleRate
            let env = 1.0 - progress
            let val = sin(phase) > 0 ? 0.3 : -0.3
            channelData[i] = Float(val * env)
        }
        return buffer
    }

    private func generateMelody() -> AVAudioPCMBuffer {
        let notes: [Double] = [
            329.63, 246.94, 261.63, 293.66, 261.63, 246.94,
            220.00, 220.00, 261.63, 329.63, 293.66, 261.63,
            246.94, 261.63, 293.66, 329.63,
            261.63, 220.00, 220.00,
            293.66, 349.23, 440.00, 392.00, 349.23,
            329.63, 261.63, 293.66, 246.94,
            220.00, 220.00
        ]
        
        let noteDuration = 0.25
        let sampleRate = format.sampleRate
        let framesPerNote = Int(noteDuration * sampleRate)
        let totalFrames = AVAudioFrameCount(notes.count * framesPerNote)
        
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames)!
        buffer.frameLength = totalFrames
        let channelData = buffer.floatChannelData![0]
        
        var frame = 0
        for noteFreq in notes {
            let omega = 2.0 * .pi * noteFreq / sampleRate
            for i in 0..<framesPerNote {
                let env = 1.0 - (Double(i) / Double(framesPerNote))
                let val = (asin(sin(Double(i) * omega)) / .pi * 2.0)
                channelData[frame] = Float(val * env * 0.15)
                frame += 1
            }
        }
        return buffer
    }
}

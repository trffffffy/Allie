import AVFoundation
import AppKit
import Observation
import SwiftUI

struct VoiceMemo: Identifiable {
    let url: URL
    let createdAt: Date
    let duration: TimeInterval
    var id: String { url.path }
    var title: String { url.deletingPathExtension().lastPathComponent }
}

@MainActor
@Observable
final class VoiceMemoStore: NSObject, @preconcurrency AVAudioRecorderDelegate, @preconcurrency AVAudioPlayerDelegate {
    static let shared = VoiceMemoStore()

    private(set) var memos: [VoiceMemo] = []
    private(set) var isRecording = false
    private(set) var playingPath: String?
    private(set) var status = ""
    private(set) var recordingElapsed: TimeInterval = 0
    private(set) var inputLevel: CGFloat = 0

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private var meteringTimer: Timer?
    @ObservationIgnored private var recordingStartedAt: Date?

    private override init() {
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Allie/Voice Memos", isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        refresh()
    }

    func toggleRecording() {
        if isRecording {
            recorder?.stop()
            stopMetering()
            isRecording = false
            recorder = nil
            status = "Recording saved"
            refresh()
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginRecording()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    if granted { self.beginRecording() }
                    else { self.status = "Microphone access is off. Enable it in System Settings." }
                }
            }
        case .denied, .restricted:
            status = "Microphone access is off. Enable it in System Settings."
        @unknown default:
            status = "Microphone access is unavailable."
        }
    }

    func togglePlayback(_ memo: VoiceMemo) {
        if playingPath == memo.url.path {
            player?.stop()
            player = nil
            playingPath = nil
            return
        }
        player?.stop()
        do {
            let next = try AVAudioPlayer(contentsOf: memo.url)
            next.delegate = self
            next.prepareToPlay()
            guard next.play() else {
                status = "This recording could not be played."
                return
            }
            player = next
            playingPath = memo.url.path
            status = ""
        } catch {
            status = "This recording could not be played."
        }
    }

    private func beginRecording() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let url = directory.appendingPathComponent("Recording \(formatter.string(from: Date())).m4a")
            let next = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ])
            next.delegate = self
            next.isMeteringEnabled = true
            next.prepareToRecord()
            guard next.record() else {
                status = "Allie could not start recording."
                return
            }
            recorder = next
            isRecording = true
            recordingStartedAt = Date()
            recordingElapsed = 0
            inputLevel = 0
            meteringTimer?.invalidate()
            meteringTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.updateMeter() }
            }
            status = "Recording…"
        } catch {
            status = "Allie could not start recording."
        }
    }

    private func refresh() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory,
                                                                 includingPropertiesForKeys: [.creationDateKey],
                                                                 options: [.skipsHiddenFiles])) ?? []
        memos = urls.filter { $0.pathExtension.lowercased() == "m4a" }.compactMap { url in
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let duration = (try? AVAudioPlayer(contentsOf: url).duration) ?? 0
            return VoiceMemo(url: url, createdAt: date, duration: duration)
        }.sorted { $0.createdAt > $1.createdAt }
    }

    private func updateMeter() {
        guard isRecording, let recorder, let recordingStartedAt else { return }
        recorder.updateMeters()
        recordingElapsed = Date().timeIntervalSince(recordingStartedAt)
        let decibels = CGFloat(recorder.averagePower(forChannel: 0))
        // Ignore room noise so a quiet room leaves the waveform gray instead of red.
        inputLevel = decibels < -45 ? 0 : min(1, max(0, (decibels + 45) / 45))
    }

    private func stopMetering() {
        meteringTimer?.invalidate()
        meteringTimer = nil
        recordingStartedAt = nil
        recordingElapsed = 0
        inputLevel = 0
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        stopMetering()
        isRecording = false
        self.recorder = nil
        status = flag ? "Recording saved" : "Recording stopped unexpectedly."
        refresh()
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        playingPath = nil
        self.player = nil
    }
}

struct VoiceMemoFeatureView: View {
    let model: IslandModel
    @State private var store = VoiceMemoStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(DesignTokens.Palette.accent)
                    .frame(width: 38, height: 38)
                    .background(DesignTokens.Palette.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Voice Memos").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    Text(store.isRecording ? "Recording" : "Record and replay audio")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
            }

            if !store.status.isEmpty {
                Text(store.status).font(.system(size: 11)).foregroundStyle(.white.opacity(0.62))
                    .lineLimit(2)
            }

            if store.memos.isEmpty {
                ContentUnavailableView("No recordings yet", systemImage: "waveform", description: Text("Tap the red button to record a voice memo."))
                    .foregroundStyle(.white.opacity(0.7)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(store.memos) { memo in
                            HStack(spacing: 10) {
                                Button { store.togglePlayback(memo) } label: {
                                    Image(systemName: store.playingPath == memo.url.path ? "stop.fill" : "play.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(DesignTokens.Palette.accent)
                                        .frame(width: 32, height: 32).background(.white.opacity(0.07), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(store.playingPath == memo.url.path ? "Stop playback" : "Play \(memo.title)")

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(memo.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text("\(memo.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(TimerSection.format(memo.duration))")
                                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.52)).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "waveform").font(.system(size: 12)).foregroundStyle(.white.opacity(0.42))
                            }
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .scrollIndicators(.visible)
            }

            HStack {
                Spacer()
                Button(action: store.toggleRecording) {
                    ZStack {
                        Circle().fill(Color.red.opacity(0.18)).frame(width: 62, height: 62)
                        Circle().fill(Color.red).frame(width: 44, height: 44)
                        if store.isRecording {
                            RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 16, height: 16)
                        } else {
                            Circle().stroke(.white.opacity(0.85), lineWidth: 2).frame(width: 25, height: 25)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.isRecording ? "Stop recording" : "Start voice memo")
                Spacer()
            }
            .padding(.top, 2)
        }
        .padding(.top, 2)
        .onChange(of: store.isRecording) { _, recording in
            guard recording, model.isExpanded else { return }
            withIslandAnimation(Motion.close) { model.isExpanded = false }
        }
    }
}

/// Recording state takes over the closed notch with a live, input-metered voice memo capsule.
struct VoiceMemoActivityView: View {
    @Environment(\.notchGeometry) private var geometry
    @State private var store = VoiceMemoStore.shared

    var body: some View {
        HStack(spacing: 12) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: store.inputLevel == 0)) { timeline in
                HStack(spacing: 3) {
                    ForEach(0..<20, id: \.self) { index in
                        let phase = timeline.date.timeIntervalSinceReferenceDate * 8 + Double(index) * 0.73
                        let pulse = CGFloat(0.35 + 0.65 * abs(sin(phase)))
                        Capsule()
                            .fill(store.inputLevel > 0.04 ? Color.red : Color.white.opacity(0.24))
                            .frame(width: 3, height: store.inputLevel > 0.04
                                   ? max(5, 6 + store.inputLevel * 25 * pulse) : 3)
                    }
                }
                .frame(height: 34)
                .accessibilityLabel(store.inputLevel > 0.04 ? "Microphone input" : "No voice detected")
            }

            Spacer(minLength: 6)
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                Text(TimerSection.format(store.recordingElapsed))
                    .font(.system(size: 17, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.red)
                    .contentTransition(.numericText())
                    .accessibilityLabel("Recording for \(TimerSection.format(store.recordingElapsed))")
            }
            Button(action: store.toggleRecording) {
                Circle().strokeBorder(.white, lineWidth: 2.5)
                    .frame(width: 38, height: 38)
                    .overlay(RoundedRectangle(cornerRadius: 6).fill(Color.red).frame(width: 18, height: 18))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop recording")
        }
        .padding(.horizontal, 18)
        .padding(.top, geometry.bannerContentTop)
        .frame(maxWidth: .infinity, maxHeight: geometry.bannerContentHeight, alignment: .center)
        .background(.black)
        .accessibilityElement(children: .contain)
    }
}

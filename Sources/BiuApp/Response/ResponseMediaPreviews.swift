import AVFoundation
import AVKit
import SwiftUI

struct AudioResponsePreviewView: View {
  let url: URL
  @State private var player: AVAudioPlayer?
  @State private var loadError: String?
  @State private var isPlaying = false

  var body: some View {
    Group {
      if let loadError {
        MediaPlaybackErrorView(title: "Audio preview unavailable", message: loadError)
      } else if let player {
        TimelineView(.animation(minimumInterval: 0.25, paused: !isPlaying)) { _ in
          VStack(spacing: 16) {
            Image(systemName: "waveform.circle.fill")
              .font(.system(size: 54))
              .foregroundStyle(.tint)
            Text("Audio response")
              .font(.headline)
              .lineLimit(1)
              .truncationMode(.middle)
              .frame(maxWidth: 360)
            Slider(
              value: Binding(
                get: { player.currentTime },
                set: { player.currentTime = $0 }),
              in: 0...max(player.duration, 0.001))
            HStack {
              Text(Self.formatTime(player.currentTime))
              Spacer()
              Text(Self.formatTime(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            HStack(spacing: 18) {
              Button {
                player.currentTime = 0
              } label: {
                Image(systemName: "backward.end.fill")
              }
              .buttonStyle(.borderless)
              .accessibilityLabel("Restart audio")
              Button {
                if player.isPlaying {
                  player.pause()
                  isPlaying = false
                } else {
                  isPlaying = player.play()
                }
              } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                  .font(.system(size: 34))
              }
              .buttonStyle(.borderless)
              .accessibilityLabel(player.isPlaying ? "Pause audio" : "Play audio")
              Button {
                player.currentTime = player.duration
                player.pause()
                isPlaying = false
              } label: {
                Image(systemName: "forward.end.fill")
              }
              .buttonStyle(.borderless)
              .accessibilityLabel("End audio")
            }
          }
          .frame(maxWidth: 420)
          .padding(24)
        }
      } else {
        ProgressView()
      }
    }
    .task(id: url) {
      loadPlayer()
    }
    .onDisappear {
      player?.stop()
      player = nil
    }
  }

  private func loadPlayer() {
    player?.stop()
    do {
      let audioPlayer = try AVAudioPlayer(contentsOf: url)
      audioPlayer.prepareToPlay()
      player = audioPlayer
      loadError = nil
    } catch {
      player = nil
      loadError = error.localizedDescription
    }
  }

  private static func formatTime(_ value: TimeInterval) -> String {
    guard value.isFinite, value >= 0 else { return "0:00" }
    let seconds = Int(value.rounded(.down))
    return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
  }
}

struct VideoResponsePreviewView: NSViewRepresentable {
  let url: URL

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .floating
    view.showsFullScreenToggleButton = true
    view.videoGravity = AVLayerVideoGravity.resizeAspect
    view.player = AVPlayer(url: url)
    return view
  }

  func updateNSView(_ nsView: AVPlayerView, context: Context) {
    let currentURL = (nsView.player?.currentItem?.asset as? AVURLAsset)?.url
    guard currentURL != url else { return }
    nsView.player?.pause()
    nsView.player = AVPlayer(url: url)
  }

  static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
    nsView.player?.pause()
    nsView.player = nil
  }
}

struct MediaPlaybackErrorView: View {
  let title: LocalizedStringKey
  let message: String

  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "exclamationmark.triangle")
        .font(.title2)
        .foregroundStyle(.secondary)
      Text(title).font(.headline)
      Text(message)
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .textSelection(.enabled)
    }
    .frame(maxWidth: 420)
    .padding(24)
  }
}

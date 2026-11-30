import SwiftUI

/// How the user chooses replies without touching the screen, and which voice speaks.
struct AccessView: View {
  @ObservedObject var access: ScanAccess
  /// Observed directly for the practice readout, which updates several times a second.
  @ObservedObject var faceSwitch: FaceSwitch
  @ObservedObject var speaker: Speaker

  @Environment(\.dismiss) private var dismiss
  @AppStorage("hasOnboarded") private var hasOnboarded = true

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker("How you choose", selection: Binding(
            get: { choice },
            set: { choose($0) }
          )) {
            ForEach(availableChoices) { choice in
              Text(choice.title).tag(choice)
            }
          }
          .pickerStyle(.inline)
          .labelsHidden()
        } header: {
          Text("How you choose")
        } footer: {
          Text(choiceFooter)
        }

        if choice == .nodOrTap {
          Section {
            SignalPractice(reading: faceSwitch.shown, faceVisible: faceSwitch.faceVisible,
                           recognised: access.lastRecognised)
          } header: {
            Text("Try it")
          } footer: {
            Text("Nod or shake your head and check that it is seen. The camera image is analysed on this device and is never saved or sent anywhere.")
          }
        }

        if choice == .nodOrTap {
          Section {
            VStack(alignment: .leading, spacing: 8) {
              Text(movementLabel)
              Slider(value: Binding(
                get: { access.sensitivity },
                set: { access.setSensitivity($0) }
              ), in: 0 ... 1)
            }
          } header: {
            Text("Size of movement")
          } footer: {
            Text("Move the slider right if you can only move your head a little. Move it left if ordinary movements are being counted as nods or shakes.")
          }
        }

        if choice == .nodOrTap {
          Section {
            VStack(alignment: .leading, spacing: 8) {
              Text(String(format: "%.1f seconds to take it back", access.confirmDelay))
              Slider(value: Binding(
                get: { access.confirmDelay },
                set: { access.setConfirmDelay($0) }
              ), in: ScanAccess.confirmRange, step: 0.2)
            }
          } header: {
            Text("Before it is said")
          } footer: {
            Text("A ring closes around the reply for this long before it is said. Shake after a nod, or nod after a shake, to take it back. Make it longer if you need more time.")
          }
        }

        if choice == .nodOrTap {
          Section {
            Toggle("Offer a question to ask back", isOn: Binding(
              get: { access.offersQuestionBack },
              set: { access.setOffersQuestionBack($0) }
            ))
          } header: {
            Text("After a yes or a no")
          } footer: {
            Text("After your answer is said, Edgewise offers one question you could ask back. Nod to say it or shake to skip it. The question does not always fit.")
          }
        }

        // Only scanning moves by itself. With nods and shakes nothing moves until the user
        // does, so there is no speed to set.
        if choice == .scanning {
          Section {
            VStack(alignment: .leading, spacing: 8) {
              Text(String(format: "%.1f seconds on each item", access.interval))
              Slider(value: Binding(
                get: { access.interval },
                set: { access.setInterval($0) }
              ), in: ScanAccess.intervalRange, step: 0.2)
            }
          } header: {
            Text("Speed")
          }
        }

        if let problem = access.problem {
          Section {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
              .foregroundStyle(.orange)
          }
        }

        Section {
          LabeledContent("Current voice", value: speaker.voiceName)
          Button("Use my Personal Voice") { speaker.requestPersonalVoice() }
        } header: {
          Text("Voice")
        } footer: {
          Text("Personal Voice is created in Settings > Accessibility > Personal Voice.")
        }

        Section {
          Button("Show the introduction again") {
            dismiss()
            hasOnboarded = false
          }
        }

        Section {
          Text("Edgewise also works with the Eye Tracking and Dwell Control built into iPadOS (Settings > Accessibility > Eye Tracking), and with Switch Control.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
      .navigationTitle("Access")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
  }

  /// The three ways to choose. Nod or tap and Scanning turn hands-free choosing on.
  private enum Choice: String, CaseIterable, Identifiable {
    case nodOrTap, tapOnly, scanning

    var id: String { rawValue }

    var title: String {
      switch self {
      case .nodOrTap: "Nod or tap"
      case .tapOnly: "Tap only"
      case .scanning: "Scanning"
      }
    }
  }

  private var choice: Choice {
    guard access.isEnabled else { return .tapOnly }
    return access.method.usesFace ? .nodOrTap : .scanning
  }

  private func choose(_ choice: Choice) {
    switch choice {
    case .tapOnly:
      access.setEnabled(false)
    case .nodOrTap:
      access.setMethod(.nodShake)
      access.setEnabled(true)
    case .scanning:
      access.setMethod(.tapScan)
      access.setEnabled(true)
    }
  }

  /// Nodding needs a camera that can track the face.
  private var availableChoices: [Choice] {
    FaceSwitch.isSupported ? Choice.allCases : [.tapOnly, .scanning]
  }

  private var choiceFooter: String {
    var text: String
    switch choice {
    case .nodOrTap:
      text = "After a yes-or-no question, nod for yes or shake for no. For anything else, shake to move through the replies one at a time and nod to say the one on offer. Tapping still works."
    case .tapOnly:
      text = "Tap a reply to say it. Nods and shakes are ignored."
    case .scanning:
      text = "Replies and buttons are highlighted one at a time. Tap anywhere to choose the highlighted one. Type and Look are skipped."
    }
    if !FaceSwitch.isSupported {
      text += " This device cannot track a face, so nodding is not offered."
    }
    return text
  }

  private var movementLabel: String {
    let degrees = ScanAccess.headThreshold(for: access.sensitivity) * 180 / .pi
    return String(format: "A head movement of about %.0f degrees counts", degrees)
  }
}

/// Shows what the camera sees and which signal was just recognised, so the user (or whoever
/// sets the app up) can find a movement that works before relying on it in a conversation.
private struct SignalPractice: View {
  let reading: FaceReading?
  let faceVisible: Bool
  let recognised: ScanAccess.Recognised?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label(recognisedText, systemImage: recognisedSymbol)
        .font(.title3.weight(.semibold))
        .foregroundStyle(isFresh ? recognisedTint : Color.secondary)
        .animation(.easeOut(duration: 0.2), value: isFresh)

      Label(readout, systemImage: faceVisible ? "face.smiling" : "exclamationmark.triangle.fill")
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(faceVisible ? Color.secondary : Color.orange)
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }

  /// A recognised signal stays lit for a couple of seconds.
  private var isFresh: Bool {
    guard let recognised else { return false }
    return Date().timeIntervalSince(recognised.at) < 2.5
  }

  private var recognisedText: String {
    guard isFresh, let recognised else { return "Nod or shake your head" }
    switch recognised.signal {
    case .yes: return "Nod seen: yes"
    case .no: return "Shake seen: no"
    }
  }

  private var recognisedSymbol: String {
    guard isFresh, let recognised else { return "dot.viewfinder" }
    switch recognised.signal {
    case .yes: return "hand.thumbsup.fill"
    case .no: return "hand.thumbsdown.fill"
    }
  }

  private var recognisedTint: Color {
    switch recognised?.signal {
    case .no: return Theme.tint(for: .no)
    default: return Theme.tint(for: .yes)
    }
  }

  private var readout: String {
    guard faceVisible, let reading, reading.tracked else {
      return "No face in view. Face the front camera."
    }
    // No angles: they mean little to the user, and the recognised signal is shown above.
    return "Face in view. Nod or shake to try it."
  }
}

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
          Toggle("Choose without touching", isOn: Binding(
            get: { access.isEnabled },
            set: { access.setEnabled($0) }
          ))
        } footer: {
          Text("For people who cannot touch the screen or keep their gaze on one spot. Touch and the Eye Tracking built into iPadOS keep working either way.")
        }

        Section {
          Picker("How you choose", selection: Binding(
            get: { access.method },
            set: { access.setMethod($0) }
          )) {
            ForEach(availableMethods) { method in
              Text(method.title).tag(method)
            }
          }
          .pickerStyle(.inline)
          .labelsHidden()
        } header: {
          Text("How you choose")
        } footer: {
          Text(methodFooter)
        }

        if access.method.usesFace {
          Section {
            SignalPractice(method: access.method, reading: faceSwitch.shown,
                           faceVisible: faceSwitch.faceVisible,
                           recognised: access.lastRecognised)
          } header: {
            Text("Try it")
          } footer: {
            Text("Make the signal and watch it being recognised. The camera image is analysed on this device and is never saved or sent anywhere.")
          }
        }

        if access.method == .nodShake {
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
            Text("Move the slider to the right if only a small head movement is possible, and to the left if ordinary movements are being taken for signals.")
          }
        }

        if access.method.usesFace {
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
            Text("A reply is shown with a ring closing round it for this long before it is said. Make it longer if the opposite signal takes more time to make.")
          }
        }

        if access.method == .tapScan {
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
          LabeledContent("Speaking with", value: speaker.voiceName)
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
      .onAppear { access.setPractising(true) }
      .onDisappear { access.setPractising(false) }
      .onChange(of: access.method) { _, _ in
        access.setPractising(false)
        access.setPractising(true)
      }
    }
  }

  /// The two face signals need the face-tracking camera; without it only the tap is offered.
  private var availableMethods: [ScanAccess.Method] {
    FaceSwitch.isSupported ? ScanAccess.Method.allCases : [.tapScan]
  }

  private var methodFooter: String {
    var text = access.method.explanation
    if access.method.usesFace {
      text += " Before anything is said, the reply is shown with a ring closing round it; the opposite signal takes it back. Take both yes and no back and the other replies are offered one at a time. Type and Look are left out, because a keyboard and the camera cannot be operated this way."
    } else {
      text += " Type and Look are left out, because a keyboard and the camera cannot be operated by scanning."
    }
    if !FaceSwitch.isSupported {
      text += " Nodding and blinking need a device with a Face ID camera."
    }
    return text
  }

  private var movementLabel: String {
    let degrees = ScanAccess.headThreshold(for: access.sensitivity) * 180 / .pi
    return String(format: "A movement of about %.0f degrees counts", degrees)
  }
}

/// Shows what the camera sees and which signal was just recognised, so the user (or whoever
/// sets the app up) can find a movement that works before relying on it in a conversation.
private struct SignalPractice: View {
  let method: ScanAccess.Method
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
    guard isFresh, let recognised else {
      return method == .nodShake ? "Nod or shake your head" : "Close both eyes for half a second"
    }
    switch recognised.input {
    case .yes: return "Nod seen: yes"
    case .no: return "Shake seen: no"
    case .blink: return "Blink seen"
    }
  }

  private var recognisedSymbol: String {
    guard isFresh, let recognised else { return "dot.viewfinder" }
    switch recognised.input {
    case .yes: return "hand.thumbsup.fill"
    case .no: return "hand.thumbsdown.fill"
    case .blink: return "eye.fill"
    }
  }

  private var recognisedTint: Color {
    switch recognised?.input {
    case .no: return Theme.tint(for: .no)
    default: return Theme.tint(for: .yes)
    }
  }

  private var readout: String {
    guard faceVisible, let reading, reading.tracked else {
      return "No face in view. Face the front camera."
    }
    switch method {
    case .nodShake:
      return String(format: "Up-down %+.0f°   left-right %+.0f°",
                    reading.pitch * 180 / .pi, reading.yaw * 180 / .pi)
    case .blinks, .tapScan:
      return String(format: "Eyes %.0f%% closed", reading.eyesClosed * 100)
    }
  }
}

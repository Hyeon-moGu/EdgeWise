import SwiftUI

// The sheets opened from the conversation screen: typing, the other person's words, the camera.

/// Two ways to say something of your own. Speak says the typed words exactly, with no model
/// that could refuse them; Write it for me has a model draft four sentences from a word or
/// two, for when typing a whole sentence would take too long.
struct TypeToSpeakView: View {
  /// Replies currently on screen, offered as a starting point to edit.
  var suggestions: [String] = []
  let onSpeak: (String) -> Void
  /// True when Write it for me asks Gemini first, so the button can say so.
  var writesInCloud = false
  /// Called with the typed words when the user wants sentences drafted from them.
  var onExpand: ((String) -> Void)?
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @FocusState private var focused: Bool
  #if DEBUG
    /// Words a remote command typed (see `RemoteControl`), filled in when the sheet opens.
    static var prefill: String?
  #endif

  private var isEmpty: Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    NavigationStack {
      // Scrolls when the keyboard leaves too little room, so no line of text is cut short.
      ScrollView {
        VStack(spacing: 20) {
          TextField("A whole sentence, or just a word or two", text: $text, axis: .vertical)
            .font(.title)
            .lineLimit(2 ... 5)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
          Button {
            onSpeak(text)
            dismiss()
          } label: {
            Label("Speak", systemImage: "speaker.wave.2.fill")
              .font(.title2.weight(.semibold))
              .frame(maxWidth: .infinity, minHeight: 64)
          }
          .buttonStyle(.borderedProminent)
          .tint(Theme.tint(for: nil))
          .disabled(isEmpty)
          if let onExpand {
            Button {
              onExpand(text)
              dismiss()
            } label: {
              Label(writesInCloud ? "Write it for me · cloud" : "Write it for me",
                    systemImage: writesInCloud ? "cloud" : "lightbulb.fill")
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.bordered)
            .tint(Theme.tint(for: .hinted))
            .disabled(isEmpty)
            Text(writesInCloud
              ? "Speak says exactly what you typed. Write it for me sends a word or two, like “morning”, with the last few lines of the conversation to Google's Gemini model, which writes four full sentences to pick from. Words that touch something you keep on this device are written on this device instead."
              : "Speak says exactly what you typed. Write it for me turns a word or two, like “morning”, into four full sentences to pick from.")
              .font(.footnote)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
              Text("Or start from a suggestion and change it")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
              ForEach(suggestions, id: \.self) { suggestion in
                Button {
                  text = suggestion
                  focused = true
                } label: {
                  Text(suggestion)
                    .font(.title3)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.bordered)
              }
            }
          }
        }
        .padding(24)
      }
      .scrollBounceBehavior(.basedOnSize)
      .navigationTitle("Say it your way")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
      .onAppear {
        #if DEBUG
          if let words = Self.prefill {
            text = words
            Self.prefill = nil
          }
        #endif
        focused = true
      }
    }
  }
}

/// For the other person or a caregiver to type what was said, when listening is not an option.
struct PartnerWordsView: View {
  let onSubmit: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    NavigationStack {
      VStack(spacing: 20) {
        TextField("What did the other person say?", text: $text, axis: .vertical)
          .font(.title2)
          .lineLimit(2 ... 4)
          .textFieldStyle(.roundedBorder)
          .focused($focused)
          .submitLabel(.send)
        Button {
          onSubmit(text)
          dismiss()
        } label: {
          Label("Suggest replies", systemImage: "text.bubble")
            .font(.title3.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 60)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.tint(for: nil))
        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Spacer()
      }
      .padding(24)
      .navigationTitle("Their words")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
      .onAppear { focused = true }
    }
    .presentationDetents([.medium])
  }
}

/// The system camera (or the photo library where there is no camera, such as the simulator).
struct CameraPicker: UIViewControllerRepresentable {
  let onImage: (UIImage) -> Void
  @Environment(\.dismiss) private var dismiss

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera)
      ? .camera : .photoLibrary
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_: UIImagePickerController, context _: Context) {}

  func makeCoordinator() -> Coordinator {
    Coordinator(onImage: onImage, dismiss: { dismiss() })
  }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate,
    UINavigationControllerDelegate {
    private let onImage: (UIImage) -> Void
    private let dismiss: () -> Void

    init(onImage: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
      self.onImage = onImage
      self.dismiss = dismiss
    }

    func imagePickerController(_: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
      if let image = info[.originalImage] as? UIImage { onImage(image) }
      dismiss()
    }

    func imagePickerControllerDidCancel(_: UIImagePickerController) {
      dismiss()
    }
  }
}

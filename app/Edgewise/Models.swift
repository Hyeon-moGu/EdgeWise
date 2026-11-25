// The conversation types and the parsing rules live in the EdgewiseCore package, where they
// can be tested on a Mac. Re-exported so the rest of the app sees them without importing it.
@_exported import EdgewiseCore
import Foundation
import FoundationModels

/// What the cloud model returns for a photo: a short description that later on-device
/// requests can use as context, and replies about it.
@Generable
struct SceneReplies {
  @Guide(description: "One plain sentence describing what the photo shows, for example: A cafe menu with soups and sandwiches.")
  var scene: String

  @Guide(
    description: "Four different things the user could say about what is in the photo. First person, natural spoken English, under 10 words each.",
    .count(4)
  )
  var replies: [String]
}

/// One model request, kept for the Activity screen so the user can see what ran where and
/// what, if anything, left the device. No conversation text is stored here.
struct RouteEvent: Identifiable {
  enum Kind {
    case replies, photo, memory
    /// A reply the user gave before, shown again without asking any model.
    case recall
    /// The question offered after a yes-or-no answer, written on the device.
    case question
  }

  let id = UUID()
  let date = Date()
  let kind: Kind
  let source: ReplySource
  let seconds: Double
  /// Remembered facts included in the prompt.
  let factsUsed: Int
  /// Device-only facts that were relevant but left out because the request went to the cloud.
  let factsWithheld: Int
  /// Why the request ran where it did; nil for a recalled reply, which asks no model.
  var reason: RouteReason? = nil
}

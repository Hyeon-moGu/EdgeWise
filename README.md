<div align="center">

<img src="images/icon.png" width="104" alt="Edgewise app icon">

# Edgewise

**An iPad communication aid for people who are awake and follow everything, but cannot speak.**<br>
It drafts replies on the device while the other person is still talking,<br>
and says the one you pick with a nod.

![iPadOS 26+](https://img.shields.io/badge/iPadOS-26%2B-000000?logo=apple&logoColor=white)
![Firebase AI Logic 12.19.0](https://img.shields.io/badge/Firebase_AI_Logic-12.19.0-FFA000?logo=firebase&logoColor=white)
![On-device: Apple Foundation Models](https://img.shields.io/badge/on--device-Apple_Foundation_Models-5856D6)
![Cloud: Gemini](https://img.shields.io/badge/cloud-Gemini-4285F4?logo=googlegemini&logoColor=white)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-2EA44F)](LICENSE)

**[Demo video (2:56)](https://youtu.be/Msm2glQXa3c)** · **[TestFlight](https://testflight.apple.com/join/pQHW3c88)** · [Why](#why) · [How it works](#how-it-works) · [Hybrid inference](#hybrid-inference) · [Architecture](#architecture) · [Getting started](#getting-started) · [Testing](#testing)

</div>

Edgewise is for people who understand everything said to them but cannot answer aloud, such
as patients on a ventilator. Built with **Firebase AI Logic** hybrid inference, it gives two
models different jobs:

- **Apple's on-device model** drafts while the other person is still talking, learns facts
  about the user, and is the only model that sees the facts marked device-only.
- **Gemini** is asked first when the user turns the draft down, when a typed word or two is
  turned into sentences, and for photos. It is asked second when the on-device model is
  unavailable or cannot draft.

<p align="center">
  <img src="images/screens/reply-ready.png" width="860" alt="Edgewise on an iPad in nod-and-shake mode. The other person asked “Did you sleep well last night?”. The YES tile “Yes, I slept well.” has an orange ring closing round it and the badge “Shake to stop”. The NO tile “No, I did not sleep.” is beside it, and the two tiles below are empty. The top bar shows “On this device · 2.2 s” and “Nod seen”, the card shows “Ready before they finished”, and None of these is under the tiles.">
</p>
<p align="center"><sub>A nod has picked YES. With nod and shake, a yes-or-no question shows only the YES and NO tiles, because a nod or a shake answers it at once. “I'm not sure.” is behind None of these. The ring closes before the reply is spoken, and a shake stops it. The mark beside the app name says where the replies were written.</sub></p>

## Why

A breathing tube takes away a patient's voice, often while they are awake and following every
word. In one study, more than half of the patients on a ventilator in intensive care, 1,440 of
2,671 ventilated ICU patients, were awake, alert and responsive to speech
([Happ et al. 2015](https://pmc.ncbi.nlm.nih.gov/articles/PMC5935242)). Letter boards and
yes-or-no questions are slow, so the other person usually does the talking. Edgewise drafts
full-sentence answers while the question is still being asked, and a nod says one.

## What it does

| Ask for different replies | See what ran where |
|:---:|:---:|
| <img src="images/screens/different-replies.png" width="400" alt="Replies from Gemini to “How are you feeling this afternoon?” in nod-and-shake mode: “I feel calm right now.” is offered with “Say this? Nod”, then “My energy is pretty low.”, “How are your plans going?” and “I am not really sure.”. Beside the app name: “Cloud · you asked for different replies · 3 private facts stayed here” and “Nod: say it · Shake: next”."> | <img src="images/screens/activity.png" width="400" alt="The Activity tab of the Memory sheet: 2 requests on this device and 1 in the cloud, and the Use the cloud model switch, turned on"> |
| <sub>Asked for through None of these. The device-only facts that fit were left out of the request and are counted beside the app name.</sub> | <sub>Replies, photo descriptions and learned facts counted by where they ran, and the switch that turns the cloud off.</sub> |

| Feature | How it behaves |
|---|---|
| **Drafts ahead** | Speech is transcribed on the device, and replies are drafted from the words heard so far and shown as four tiles. |
| **Hands-free answers** | A nod is yes and a shake is no, read by ARKit face tracking on the device. A yes-or-no question is answered at once. Other replies are offered one at a time: nod to say it, shake for the next. Nothing moves until the user does. |
| **Take-back ring** | A reply chosen by nod or shake is shown with a closing ring for 1.6 s, adjustable from 1 to 3 s, before it is spoken, and the opposite gesture stops it. |
| **Different replies** | **None of these** > **Different replies · cloud**, or **More** > **A fresh set from the cloud** by touch, asks Gemini for a different set. If none comes, the replies already shown stay. |
| **Write it for me** | One or two words typed under **Type** become four full sentences that carry them. They stay until one is used or dismissed, or a new question is asked. |
| **Set answers** | A greeting, thanks, a goodbye, an apology or sympathy gets its usual answer in the first tiles. An offer worded “Do you want me to…?”, “Would you like me to…?”, “Need me to…?” or “Shall I…?” gets “Yes, please.” and “No, thank you.”. |
| **Look** | Gemini describes a photo, such as a menu or a form, and the replies are about it. |
| **Memory with tiers** | Facts about the user are kept only on the iPad. A fact learned from what the user said is shown as “Remembered: …” and starts device-only. The user marks the ones Gemini may see as shareable. |
| **Activity and the cloud switch** | Activity shows where recent replies, photo descriptions and learned facts ran, and how many facts each used or left out. One switch turns the cloud off. |
| **Last time, Phrases, Help** | What the user said to a similar remark before comes back as a **Last time** tile, without a model. Saved phrases are one step away, and **Help** says “I need help. Please come here.” |
| **Personal Voice** | Replies are spoken in the user's Personal Voice or the system voice. |

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/diagrams/pipeline-dark.svg">
    <img src="images/diagrams/pipeline-light.svg" width="100%" alt="One turn in five steps on the iPad: hear, route, draft, check, pick. The route step sends the request to Apple's on-device model first, or to Gemini in the cloud for a different set, typed words to be made into sentences or a photo, or when the on-device draft fails. Device-only facts go to the on-device model only.">
  </picture>
</p>
<details>
<summary><b>One turn, step by step</b></summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/diagrams/turn-dark.svg">
    <img src="images/diagrams/turn-light.svg" width="100%" alt="Sequence of one turn: PartnerListener passes the words heard so far to ConversationViewModel, which asks ReplyEngine for a draft and gets four lines streamed from the on-device model. The finished remark brings a new draft only if its words or kind changed since the early draft. The user nods at a reply tile, and it is spoken after a 1.6 second ring. When the reply was typed, or says yes to a yes-or-no question about the user, a lasting fact is learned on the device.">
  </picture>
</p>

</details>

## Hybrid inference

The route is chosen per request, from what the request is and what it would carry.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/diagrams/routes-dark.svg">
    <img src="images/diagrams/routes-light.svg" width="100%" alt="How the route of a request for replies is chosen. Cloud off: on-device only. No on-device model: Gemini. Typed words that name a device-only fact: on-device only. Write it for me and Different replies: Gemini, then on-device, with device-only facts left out. A device-only fact fits: on-device with the fact, then Gemini without it. Every other draft: on-device, then Gemini, in one HybridModel.">
  </picture>
</p>

| Request | Asked first | If that step fails or drafts too little | What the request carries |
|---|---|---|---|
| Replies to what was just said, the early draft from the words so far, and four replies of one kind from **More** | On-device, then Gemini, in one `HybridModel` | Gemini alone | The last three lines (the remark and the exchange before it), shareable facts that fit and, from **More**, the replies already shown unless they were drafted from a device-only fact |
| …when a device-only fact fits | On-device model alone | Gemini alone, built again without the fact | On the device: the fact too. To Gemini: shareable facts only |
| Different replies | Gemini, then on-device, in one `HybridModel` | On-device model alone | The last four lines, shareable facts, and the replies already shown unless a device-only fact fits or they were drafted from one. Device-only facts are left out and counted on screen |
| Write it for me | Gemini, then on-device, in one `HybridModel` | On-device model alone | The typed words, the remark, the last four lines, up to two shareable facts the words name. Asked again, also the sentences already shown unless a device-only fact fits or they were drafted from one |
| …when a typed word names a device-only fact | On-device model alone | None | Stays on the iPad |
| Look: a photo | Gemini alone | None | The photo, scaled down, and the last four lines. No remembered facts |

Whether a typed word names a device-only fact is checked against every remembered fact, not
only the few that fit the request, so a word like “riluzole” keeps the request on the iPad
even when the fact itself would not have been sent.

A request built for Gemini (one that asks it first or alone, or any request on an iPad without
the on-device model) carries four lines instead of three, and one more instruction: “Do not add
symptoms, medicines, people or events that the conversation and the notes do not mention.”
Every routed request also carries the drafting instructions and, once five sentences have been
typed, a one-line description of how the user talks. The sentences themselves are not sent.

Some requests are never routed. Learning a fact from the remark and the user's reply, and
writing a question to ask back after a yes or no given by nod or shake (**Access** > **Offer a
question to ask back**), run on the on-device model alone. A **Last time** tile uses no model.

**Two fallbacks, one in the SDK and one in the app.** Inside a request, `HybridModel` moves
from its primary to its secondary model when the primary is unavailable or throws before it
has streamed anything, including a Gemini request that times out after 6 s of silence. Outside
the SDK, `RoutePlan` keeps one
more step, and `DraftPrompt` builds that step's request again for the model that will receive
it. That is how a draft that started with a device-only fact can still be answered by Gemini
without the fact, and how a Gemini-first request comes back to the on-device model. A step
fails when its request throws or, when it asks Gemini first or alone, runs past 10 s. It
drafts too little when fewer than two replies result (set answers count) or no line of the
model's own passes the checks, or for Write it for me, when no sentence does.
When every step fails, the tiles show fixed replies (“Yes.”, “No.”, “Could you say that
again?”, “Give me a moment.”), or, after a request for a different set, the replies already
shown stay.

With the cloud switched off, every request for replies goes to the on-device model alone,
nothing is sent to Gemini, and Look is unavailable. Without an on-device model, every request
for replies goes to Gemini through the on-device-first `HybridModel`, typed words included.
Device-only facts are still left out. Early drafts and fact learning need the on-device model,
and the question to ask back is then the one drafted with the replies.

In Airplane Mode, listening, drafting and speaking continue on the device, and a request that
asks Gemini first is answered by the on-device model.

### Rules that hold on every route

- A **device-only fact** is only ever in a request pinned to the on-device model.
- A line of the conversation is left out of every request that may reach the cloud if the user
  said it from a draft made with a device-only fact or from a draft the device wrote alone
  with such a line in view, typed it to be spoken as written, or reused it from an earlier
  answer or a saved phrase.
- With the cloud switched off, nothing is sent to Gemini.
- `DraftPrompt` writes the text of every request that `RoutePlan` routes. The unit tests in
  [`RoutingTests.swift`](app/Core/Tests/EdgewiseCoreTests/RoutingTests.swift) build it for
  every route and every step and check that no device-only fact, and no line marked to stay on
  the device, is in a request that may reach Gemini. `HintPrivacyTests` there cover typed
  words that name a device-only fact.

The route and its reason are shown beside the app name, where device-only facts are called
private facts: “On this device · private facts in use”, “Cloud · you asked for different
replies · 3 private facts stayed here”.

<p align="center">
  <img src="images/screens/route-mark.png" width="860" alt="The top bar: the app name “Edgewise”, the mark “Cloud · you asked for different replies · 3 private facts stayed here”, and the hint “Nod: say it · Shake: next”">
</p>

### Guardrails, timeouts and warm-up

- **Guardrails:** each line a model writes is checked against its tile's role before it is
  shown. The YES tile never says no and the NO tile never says yes, the question tile must ask
  a question, and a medical question that nothing in the conversation or the facts brings up
  is dropped. Under “Should I…?”, “Can I…?”, “Could I…?” or “May I…?” the model's yes and no
  stay. Only a line in which the user would do the offered thing themselves (“Yes, I will open
  it.”) becomes “Yes, please.” or “No, thank you.”.
- **Timeouts:** Gemini may stay silent for 6 s before `HybridModel` hands the request to the
  on-device model. A step that asks Gemini first or alone ends after 10 s, and a photo may
  take 20 s.
- **Warm-up:** both models get a one-word request when the app opens, when listening starts
  and when the cloud switch changes, so the first reply does not wait for a model to load. The
  cloud one carries nothing from the conversation and is not sent with the cloud off.

### In the code

[`Routing.swift`](app/Core/Sources/EdgewiseCore/Routing.swift) holds `RoutePlan.decide`, which
picks the route, and `DraftPrompt`, which writes the request for each step of the route.
[`ReplyRequest.swift`](app/Core/Sources/EdgewiseCore/ReplyRequest.swift) gathers what a request
is built from: the closing line that quotes the remark, the facts and the roles of the four
tiles. [`ReplyEngine.swift`](app/Edgewise/ReplyEngine.swift) makes every model call.

```swift
// app/Edgewise/ReplyEngine.swift
private lazy var ai = FirebaseAI.firebaseAI(backend: .googleAI())   // Gemini Developer API

let model: any LanguageModelProvider
switch step {                                    // from RoutePlan.decide(…)
case .device:          model = onDeviceModel()   // FirebaseAI.SystemLanguageModel
case .deviceThenCloud: model = HybridModel(primary: onDeviceModel(), secondary: cloudModel())
case .cloudThenDevice: model = HybridModel(primary: cloudModel(), secondary: onDeviceModel())
case .cloud:           model = cloudModel()      // geminiModel(name:) from Remote Config
}
let session = ai.generativeModelSession(model: model, instructions: instructions())
let prompt = DraftPrompt.text(asked.draft, for: step, in: plan)   // built again for each step
for try await snapshot in session.streamResponse(to: prompt) {
  text = snapshot.content                        // parsed into tiles as lines arrive
  version = snapshot.rawResponse.modelVersion    // which model answered, shown on screen
}
```

### What else is used from Firebase

- **Which model answered** is read from `rawResponse.modelVersion`, so the screen says
  whether the on-device model or Gemini wrote the replies, even after a fallback inside
  `HybridModel`.
- **Availability:** `FirebaseAI.SystemLanguageModel.default.isAvailable` feeds
  `RoutePlan.decide`.
- **Photo:** one `respond(to:generating:)` call sends the image as `InlineDataPart` and gets
  `@Generable` structured output from Gemini.
- **Remote Config** supplies the Gemini model name, the drafting instructions and the
  end-of-turn pause, so they change without an app update.
- **App Check:** installed before `FirebaseApp.configure()`: App Attest in Release builds,
  including the TestFlight build, and the debug provider in Debug builds.

| Remote Config key | Default | Changes |
|---|---|---|
| `cloud_model_name` | `gemini-3.5-flash-lite` | the Gemini model for every cloud request |
| `reply_instructions` | built into the app | the instructions for reply drafts |
| `end_of_turn_pause_ms` | `900`, accepted from 300 to 3000 | the silence that ends the other person's turn |

> [!NOTE]
> The Firebase Apple SDK is pinned to 12.19.0 with `exactVersion` in `app/project.yml`. 12.19 is
> the last release line with `HybridModel`, `GenerativeModelSession` and
> `FirebaseAI.SystemLanguageModel`. 13.0.0 replaced them with `GeminiLanguageModel`, which
> needs Xcode 27 and iOS 27. Edgewise runs on iPadOS 26 and builds with Xcode 26.2.

## Architecture

| Part | Built with |
|---|---|
| Models | Apple Foundation Models and `gemini-3.5-flash-lite` on the Gemini Developer API, both through Firebase AI Logic |
| Firebase | Firebase Apple SDK 12.19.0: AI Logic, App Check, Remote Config |
| Speech in and out | SpeechAnalyzer, and AVSpeechSynthesizer with Personal Voice |
| Gestures and UI | ARKit face tracking and SwiftUI |

<details>
<summary><b>Project layout</b></summary>

```
app/
├── Edgewise.xcodeproj               checked in, generated from project.yml
├── project.yml                      XcodeGen spec: target, SDK pin, usage strings
├── Edgewise/                        SwiftUI app
│   ├── EdgewiseApp.swift              App Check, FirebaseApp.configure(), launch arguments
│   ├── ReplyEngine.swift              every model call, through Firebase AI Logic
│   ├── AppConfig.swift                Remote Config
│   ├── ConversationViewModel.swift    one conversation: listening, drafting, speaking, learning
│   ├── ConversationView.swift         the screen and hands-free choosing
│   ├── ReplyTiles.swift, StatusViews.swift, ActionRail.swift, ConversationSheets.swift,
│   │   Theme.swift                    tiles, route mark, side buttons, sheets, colours
│   ├── MemoryView.swift               Memory and Activity, the cloud switch
│   ├── AccessView.swift               hands-free settings
│   ├── OnboardingView.swift           introduction
│   ├── PartnerListener.swift          on-device speech-to-text with SpeechAnalyzer
│   ├── Speaker.swift                  AVSpeechSynthesizer, Personal Voice
│   ├── FaceSwitch.swift               head angles from ARKit face tracking
│   ├── ScanAccess.swift               nod and shake, or tap-anywhere choosing
│   ├── MemoryStore.swift, ChoiceStore.swift, PhraseStore.swift, StyleStore.swift,
│   │   LocalFiles.swift               files kept on the device
│   ├── Models.swift                   photo reply schema, Activity events
│   ├── Assets.xcassets                app icon and colours
│   ├── Edgewise.entitlements          App Attest, Release builds only
│   ├── PrivacyInfo.xcprivacy          privacy manifest
│   ├── ConversationViewModel+Debug.swift, EvaluationRun.swift
│   │                                  scripted runs, Debug only
│   └── Snapshot.swift                 scripted runs, remote test commands and screen
│                                      captures, Debug only
└── Core/                            Swift package EdgewiseCore: logic that needs no device
    ├── Package.swift
    ├── Sources/EdgewiseCore/
    │   ├── Routing.swift               RoutePlan, DraftPrompt: which model, what it is sent
    │   ├── ReplyRequest.swift          one request: closing line, facts, tile roles
    │   ├── RemarkKind.swift            yes-or-no, choice, open, statement: the tiles' roles
    │   ├── Conversation.swift          Turn, MemoryFact, Reply, tile roles
    │   ├── ReplyParser.swift, ReplyCheck.swift
    │   │                               model text to checked tiles
    │   ├── SocialFormula.swift         set answers to greetings, thanks, apologies
    │   ├── HintExpansion.swift, QuestionBack.swift, ShownReplies.swift
    │   │                               Write it for me, question back, replies already shown
    │   ├── FactRanker.swift, FactParser.swift, MemoryHygiene.swift
    │   │                               which facts to send, learn and keep
    │   ├── ChoiceRecall.swift, StyleProfile.swift
    │   │                               earlier replies offered again, how the user talks
    │   ├── GestureSelection.swift, AnswerSignals.swift, FaceGestures.swift,
    │   │   FaceSignalProcessor.swift, FaceRecording.swift
    │   │                               nod and shake: recognising, arming, taking back,
    │   │                               recorded movements for tests
    │   └── Evaluation.swift, DraftAudit.swift
    │                                   the question bank and its scoring
    └── Tests/EdgewiseCoreTests/        unit tests, routing rules in RoutingTests.swift
```

</details>

Design notes:

- Replies are streamed as four numbered lines and parsed as they arrive. Structured output
  from the on-device model was several times slower.
- Each remark gets its own short request that ends by quoting the remark. One long session
  drifted into earlier topics, and given more than the last three lines, the on-device model
  answered older remarks.
- Rules, not a model call, decide whether a remark is a yes-or-no question, a choice, an open
  question or a statement. The four tiles have fixed roles per kind: for a yes-or-no question
  they are yes, no, a question and not sure. Fixed roles let a nod speak the YES tile, and let
  set answers take their tiles before the model writes.

## Getting started

**Without building:** install the [TestFlight build](https://testflight.apple.com/join/pQHW3c88)
on an iPad with iPadOS 26 or later and Apple Intelligence turned on, then continue from step 6.

**Requirements**

- Xcode 26.2.
- An iPad on iPadOS 26 or later. For the on-device model: an iPad that supports Apple
  Intelligence, with Apple Intelligence turned on in Settings. Without it, replies come from
  Gemini.
- For nod and shake: a front camera that supports ARKit face tracking. Without one the app
  offers Scanning.
- The app listens and speaks in English. The first Listen downloads Apple's English speech
  model if the iPad does not have it.

**Steps**

1. Create a Firebase project and set up **AI Logic** with the Gemini Developer API.
2. Add an iOS app with the bundle identifier you will sign with, and put its
   `GoogleService-Info.plist` in `app/Edgewise/`. The file is git-ignored and the Xcode project
   already references it, so the build fails until it is there.
3. Open `app/Edgewise.xcodeproj`. Packages resolve on first open. Under Signing & Capabilities
   set your team and the same bundle identifier.
4. Run the **Debug** configuration on the iPad.
5. If App Check is enforced for AI Logic: copy the line `Firebase App Check debug token: …`
   from the Xcode console and register it in the Firebase console under App Check > Apps >
   Manage debug tokens.
6. In the introduction choose **Just trying it: use a sample profile**, a fictional user with
   shareable and device-only facts, and keep **Nod or tap** on the last page. Then tap
   **Listen**, or **Enter their words** to type what the other person says.
7. To answer with your head, nod for yes and shake for no. Tapping still works. **Access** >
   **How you choose** switches to **Tap only** or **Scanning**. Type and Look need touch, so
   they are left out of the hands-free choices.

### See the routes with the sample profile

| Do this | Route | Beside the app name |
|---|---|---|
| Say or enter “Do you want tea or coffee?” | On-device first, in `HybridModel` | On this device |
| “How are you feeling this afternoon?” | On-device only: device-only facts fit | On this device · private facts in use |
| then **More** > **A fresh set from the cloud** | Gemini first, those facts left out | Cloud · you asked for different replies · 3 private facts stayed here |
| **Type** > “morning” > **Write it for me · cloud** | Gemini first | Cloud · built on your words |
| **Type** > “riluzole” > **Write it for me · cloud** | On-device only | On this device · private facts in use |
| **Look**, then take a photo | Gemini alone | Cloud · photos need the cloud |
| **Memory** > **Activity**: turn off **Use the cloud model**, then ask anything | On-device only | On this device · cloud off |

## Testing

```bash
cd app/Core && swift test      # about 440 unit tests, no device needed
```

Debug builds accept launch arguments that run fictional conversations through the real models
and print the results. Set them under Product > Scheme > Edit Scheme… > Run > Arguments.

| Argument | Runs |
|---|---|
| `-selftest` | a scripted conversation: ordinary drafts, a draft with device-only facts, four replies of one kind, typed words, Different replies and fact learning |
| `-evaluate -runs 3` | a bank of 73 questions and 12 fact-learning probes, each draft scored line by line |
| `-evaluate -heldout -runs 1` | 40 questions no rule was tuned on |
| `-partnerscript` | eight scripted remarks arrive a few words at a time. Answer each with a nod or a shake |

## Data

- Speech is transcribed on the device, and audio is not stored.
- Facts, earlier replies, saved phrases and the sentences the user typed are files on the
  iPad, written with complete file protection and excluded from backups.
- Activity keeps no conversation text and is cleared when the app closes.
- There is no account and no server besides Firebase.

## License

[Apache-2.0](LICENSE)

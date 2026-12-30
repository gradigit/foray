import SwiftUI

struct FirstRunView: View {
  @ObservedObject var model: FirstRunModel
  /// A still frame for the top, for pictures.
  var still: CGImage?
  @Environment(\.accessibilityReduceMotion) private var calm

  var body: some View {
    Dressed {
      VStack(spacing: 0) {
        SceneTop(scene: model.scene, height: model.guiding ? 130 : 320, still: still)
        if model.guiding {
          GuideView(model: model).padding(.horizontal, 26).padding(.top, 14).padding(.bottom, 22)
        } else {
          step.id(model.step)
            .transition(calm ? .identity : .asymmetric(
              insertion: .opacity.combined(with: .offset(x: model.forward ? 14 : -14)), removal: .identity))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 44).padding(.top, 14)
          FirstRunBar(model: model).padding(.horizontal, 44).padding(.bottom, 22)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .animation(calm ? nil : .easeOut(duration: 0.22), value: model.step)
    }
  }
  @ViewBuilder private var step: some View {
    switch model.step {
    case .shortcut: ShortcutStep(model: model)
    case .trial: TrialStep(trial: model.trial)
    case .permission: PermissionStep(model: model)
    case .agent: AgentStep(model: model)
    case .done: LastStep(model: model)
    }
  }
}

/// Words on the left, the thing to do on the right.
private struct Halves<Words: View, Doing: View>: View {
  @ViewBuilder let words: Words
  @ViewBuilder let doing: Doing
  var body: some View {
    HStack(alignment: .top, spacing: 32) {
      VStack(alignment: .leading, spacing: 10) { words }.frame(width: 250, alignment: .topLeading)
      VStack(alignment: .leading, spacing: 12) { doing }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
  }
}

private struct FirstRunBar: View {
  @ObservedObject var model: FirstRunModel
  @ObservedObject private var trial: Trial
  @Environment(\.dress) private var dress
  init(model: FirstRunModel) { (self.model, trial) = (model, model.trial) }

  var body: some View {
    HStack(spacing: 8) {
      HStack(spacing: 7) {
        ForEach(FirstRunModel.Step.allCases, id: \.self) { step in
          Circle().fill(Color(nsColor: step == model.step ? dress.text : dress.dim.withAlphaComponent(0.35))).frame(width: 6, height: 6)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Step \(model.step.rawValue + 1) of \(FirstRunModel.Step.allCases.count)")
      Spacer()
      if model.step != .shortcut {
        Button("Back") { model.back() }.buttonStyle(.dressedText).keyboardShortcut("[", modifiers: .command).help("⌘[")
      }
      switch model.step {
      case .shortcut: onward(model.hit)
      case .trial: onward(trial.both)
      case .permission:
        if model.allowed {
          onward(true)
        } else {
          // Two equal answers
          Button("Not now") { model.next() }.buttonStyle(.dressed).keyboardShortcut(.cancelAction)
          Button("Set it up…") { model.setUp() }.buttonStyle(.dressed)
        }
      case .agent: onward(model.copied)
      case .done: Button("Start using Foray") { model.finish() }.buttonStyle(.dressedMain).keyboardShortcut(.defaultAction)
      }
    }
  }
  @ViewBuilder private func onward(_ ready: Bool) -> some View {
    if ready {
      Button("Continue") { model.next() }.buttonStyle(.dressedMain).keyboardShortcut(.defaultAction)
    } else {
      Button("Skip") { model.next() }.buttonStyle(.dressed).keyboardShortcut("]", modifiers: .command).help("⌘]")
    }
  }
}

// MARK: 1. The shortcut

private struct ShortcutStep: View {
  @ObservedObject var model: FirstRunModel
  var body: some View {
    let caps = MacShortcuts.caps(model.shortcut)
    Halves {
      Heading(model.hit ? "That’s it" : "Press these \(["", "", "two ", "three ", "four "][min(caps.count, 4)])keys")
      Quiet(model.hit ? "From now on they open Foray from anywhere, and close it again." : "They open Foray from anywhere, and close it again.")
    } doing: {
      HStack(spacing: 9) {
        ForEach(caps, id: \.id) { cap in Keycap(sign: cap.sign, name: cap.name, down: model.hit || model.held.contains(cap.id)) }
      }
      .accessibilityElement(children: .ignore).accessibilityLabel(caps.map { $0.name.isEmpty ? $0.sign : $0.name }.joined(separator: ", "))
      if model.choosing {
        HStack(spacing: 10) {
          Toned { Recorder(value: Binding(get: { model.shortcut }, set: { model.choose($0) }), clearable: false) }
          Button("Keep \(MacShortcuts.spoken(model.shortcut))") { model.choosing = false }.buttonStyle(.dressedText)
        }
        Quiet("Click the keys, then press your own. ⌘Space never arrives here while Spotlight uses it.", size: 12)
      } else {
        HStack(spacing: 4) {
          Button("Choose other keys") { model.choosing = true }.buttonStyle(.dressed)
          Button("Press them for me") { model.press() }.buttonStyle(.dressedText)
        }.opacity(model.hit ? 0 : 1)
      }
      if let note = model.note {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 4) {
            Quiet(note, size: 12)
            if note.hasPrefix("macOS also") {
              Button("Open Keyboard settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
              }.buttonStyle(.link).font(.system(size: 12))
            }
          }
        }
      }
    }
  }
}

private struct Keycap: View {
  let sign, name: String
  let down: Bool
  @Environment(\.dress) private var dress
  @Environment(\.accessibilityReduceMotion) private var calm
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous), wide = name == "space"
    ZStack {
      Text(sign).font(.system(size: 19, weight: .medium)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: name.isEmpty ? .center : .topTrailing)
      Text(name).font(.system(size: 12)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
    .foregroundStyle(Color(nsColor: down ? dress.mainText : dress.text))
    .padding(11).frame(maxWidth: wide ? .infinity : 78).frame(height: 78)
    .background(Color(nsColor: down ? dress.main : dress.key), in: shape)
    .overlay(shape.strokeBorder(Color(nsColor: dress.hair)))
    .offset(y: down && !calm ? 2 : 0)
    .animation(calm ? nil : .easeOut(duration: 0.08), value: down)
  }
}

// MARK: 2. Trying it

private struct TrialStep: View {
  @ObservedObject var trial: Trial
  var body: some View {
    Halves {
      Heading("Try it on your own things")
      if let typo = trial.typo {
        Goal(done: trial.forgave, before: "Find \(typo.name), spelled wrong", after: "Found, typo and all", example: typo.typed) { trial.query = typo.typed }
      }
      Goal(done: trial.counted, before: "Do a sum", after: "Did a sum", example: trial.sum) { trial.query = trial.sum }
      Quiet("In the launcher, Return opens the marked row.", size: 12)
    } doing: {
      TrialView(trial: trial)
    }
  }
}
private struct Goal: View {
  let done: Bool
  let before, after, example: String
  let act: () -> Void
  @Environment(\.dress) private var dress
  var body: some View {
    Button(action: act) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.system(size: 13))
          .foregroundStyle(Color(nsColor: done ? dress.good : dress.dim))
        VStack(alignment: .leading, spacing: 1) {
          Text(done ? after : before).font(.system(size: 13, weight: .medium))
          Text(example).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(nsColor: dress.dim))
        }
        Spacer(minLength: 0)
      }.contentShape(Rectangle())
    }
    .buttonStyle(.plain).help("Type it for me")
    .accessibilityLabel(done ? after : "\(before): \(example)").accessibilityHint("Types it for you")
  }
}

// MARK: 3. The permission

private struct PermissionStep: View {
  @ObservedObject var model: FirstRunModel
  private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
  var body: some View {
    Halves {
      Heading(model.allowed ? "Allowed" : "Let Foray paste for you?")
      Quiet(model.allowed ? "It works from now on, and updates keep it. You can take it back in System Settings at any time." : "macOS calls this “\(Permission.name(model.os))”.")
      if !model.allowed { Quiet("Without it, answers are copied instead of pasted, and searching and opening work as always.") }
    } doing: {
      Card {
        VStack(alignment: .leading, spacing: 9) {
          ForEach(Permission.uses, id: \.words) { use in
            Label { Text(use.words).font(.system(size: 13, weight: .medium)) } icon: { Image(systemName: use.symbol).frame(width: 18) }
          }
        }.padding(14)
      }
      if !model.allowed { Quiet("macOS warns strongly, because an app you allow could read and control your other apps. Foray does these three things with it.", size: 12) }
      Quiet("Later, the first time Foray looks for a tab in your browser or terminal, macOS asks about that app. That one is called Automation.", size: 12)
    }
    .onReceive(tick) { _ in model.look() }.onAppear { model.look() }
  }
}

/// Beside System Settings while someone is in there.
private struct GuideView: View {
  @ObservedObject var model: FirstRunModel
  @Environment(\.dress) private var dress
  private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
  var body: some View {
    let steps = Permission.steps(model.os)
    VStack(alignment: .leading, spacing: 12) {
      Heading("I’ll wait here", size: 23)
      VStack(alignment: .leading, spacing: 9) {
        ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
          HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text("\(i + 1)").font(.system(size: 13).monospacedDigit()).foregroundStyle(Color(nsColor: dress.dim)).frame(width: 14, alignment: .trailing)
            Text(step).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
          }.accessibilityElement(children: .combine)
        }
      }
      Card { Text("Not allowed yet").font(.system(size: 13, weight: .medium)).padding(12) }
      Quiet("Foray can’t see those steps. It notices the permission by itself and carries on.", size: 12)
      Spacer(minLength: 0)
      HStack(spacing: 8) {
        Button { model.next() } label: { Text("Not now").frame(maxWidth: .infinity) }.keyboardShortcut(.cancelAction)
        Button { Permission.openSettings() } label: { Text("Open System Settings").frame(maxWidth: .infinity) }
      }.buttonStyle(.dressed)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .onReceive(tick) { _ in model.look() }
  }
}

// MARK: 4 and 5. An agent, and two choices

private struct AgentStep: View {
  @ObservedObject var model: FirstRunModel
  var body: some View {
    Halves {
      Heading("Let your agent set it up")
      Quiet("Every setting is in one text file. Paste this line to Claude Code or Codex and finish the sentence.")
      Quiet("No agent? Settings has a page for everything.")
    } doing: {
      Card {
        Text((Home.agentLine as NSString).replacingOccurrences(of: NSHomeDirectory(), with: "~") + "…")
          .font(.system(size: 12.5, design: .monospaced)).lineSpacing(3).textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true).padding(14)
      }
      Button(model.copied ? "Copied. Paste it to your agent" : "Copy the line") { model.copyLine() }
        .buttonStyle(.dressed).keyboardShortcut(model.copied ? nil : .defaultAction)
      Quiet("A valid change applies at once. A broken file changes nothing.", size: 12)
    }
  }
}

private struct LastStep: View {
  @ObservedObject var model: FirstRunModel
  @Environment(\.dress) private var dress
  var body: some View {
    Halves {
      Heading("Ready when you are")
      Quiet("\(MacShortcuts.spoken(model.shortcut)) from now on. ⌘ and comma in the launcher opens its settings.")
      if !model.allowed { Quiet("Pasting is off. It is in Settings, Permissions.") }
    } doing: {
      Card {
        VStack(spacing: 0) {
          Choice(title: "Open Foray when you log in", detail: "So the shortcut always works.", on: $model.login)
          Color(nsColor: dress.hair).frame(height: 1)
          Choice(title: "Look for new versions once a day", detail: Updates.promise, on: $model.daily)
        }
      }
      if let trouble = model.trouble { Quiet(trouble, size: 12) }
    }
  }
}

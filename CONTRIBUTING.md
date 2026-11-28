# Contributing to NotchDeck

Thanks for helping! Bug reports, widget ideas and pull requests are all welcome.

## Getting set up

```bash
git clone --recursive https://github.com/AIvanov971/NotchDeck.git
cd NotchDeck
brew install cmake
Scripts/setup-signing.sh   # once: keeps macOS permissions across rebuilds
make run
```

You only need the Xcode Command Line Tools. If you prefer Xcode, open `Package.swift` and it works as a normal Swift package. To run the real app (with its Info.plist and permissions), use `make run`.

## Ground rules

- **Use `@ViewState`, not `@State`.** On the macOS 27 SDK, `@State` is a macro whose plugin only ships with full Xcode. `ViewState` (in `Shared/Components.swift`) is the same SwiftUI property wrapper, and it builds with the Command Line Tools too. For the same reason, don't use `#Preview`. Run `make previews` to render every notch state to `docs/screenshots/` instead.
- **Keep the notch light.** The app runs all the time, so avoid fast polling timers and heavy work on the main thread.
- **Privacy first.** Widgets never send data off the machine. Anything that reads personal data (calendar, clipboard) keeps it in memory unless the user clearly expects otherwise.
- **Ask for permissions lazily.** Request a permission only when the user turns on or uses the feature that needs it.

## Adding a widget

1. Create `Sources/NotchDeck/Widgets/<Name>/<Name>.swift` with an `@Observable` model and a SwiftUI view. Wrap the view in `Card { … }` so it matches the others.
2. Add the model to `NotchViewModel`, plus a toggle in `AppSettings` and `SettingsView`.
3. Show it in `HomeView`, or add a tab in `NotchViewModel.Tab` and `ExpandedView.content`.
4. If it has a "live" state, add a case to `NotchViewModel.Accessory` and draw it in `CollapsedView`.
5. Add sample data in `PreviewRenderer` and run `make previews`.

## Pull requests

- Keep each PR to one feature or fix, and add a screenshot for UI changes.
- Make sure `swift build` passes with no new warnings, and `swift test` passes.
- Say which MacBook model and macOS version you tested on.

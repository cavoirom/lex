# Lex for iPhone

Lex is a Vietnamese Telex keyboard for **iOS 27.0 or later**. It uses the English QWERTY layout
with number and symbol planes. A small `LEX` label on Space identifies the keyboard. Telex is always
on. Use the globe key to switch to another keyboard for plain English. Lex has no predictive text or
autocorrection and does not request Full Access.

Install **Lex.app** to get the keyboard extension. The app only shows setup instructions.
To test typing, enable the keyboard in Settings and use an app such as Notes.

## Prepare the build environment

Run all commands from `playground/ios-app`, the directory that contains this README.

| Task | Requirements |
| --- | --- |
| Test the engine or build the iOS libraries | Linux or macOS with Zig 0.16.0. |
| Test the Swift code | macOS with Zig 0.16.0 and `swiftc`. No simulator or signing account is necessary. |
| Build the app and extension | Apple silicon Mac, Xcode 27 with the iOS 27 SDK, and XcodeGen. The simulator library supports arm64 only. |
| Install on an iPhone | An iPhone running iOS 27 or later, an Apple Account in Xcode, and Developer Mode on the phone. |

Check the [macOS requirements for your Xcode version][xcode]. Open Xcode once to finish setup.
Install XcodeGen with `brew install xcodegen` if needed. Check the active tools:

```sh
zig version
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
xcodegen --version
```

## Run automated tests

```sh
zig build test --summary all
```

On both platforms, this runs the Zig engine tests. On macOS, it also compiles
[the Swift tests](test_ui/main.swift) with the UIKit-free code from
[Keyboard.swift](ios/Keyboard.swift) and links the Zig engine. The Swift tests check:

- Key positions, gaps between rows, field layouts and invalid sizes.
- Touch tracking, plane switches and Shift states.
- Telex input, Delete and edits to committed words, with a stand-in for the host text field.

They do not start UIKit or test keyboard presentation.

On Linux, `zig build` also produces both arm64 archives under `zig-out/lib/ios-device/` and
`zig-out/lib/ios-sim/`, plus `zig-out/include/lex.h`. The `app` and `xcframework` steps only print
a notice on Linux. Continue on macOS to install Lex.

## Choose an installation target

### Simulator: unsigned Debug build

Install an iOS 27 simulator runtime in Xcode. Build Lex and list the available devices:

```sh
zig build app
xcrun simctl list devices available
```

`zig build app` creates the XCFramework, generates the Xcode project and builds the app and
extension for a generic iOS Simulator destination. It does not start a simulator or install Lex.

Copy the UDID of an available iPhone simulator running iOS 27 into `SIM_UDID`. Use the same
Terminal session for the remaining commands. `bootstatus -b` starts the device if necessary.

```sh
SIM_UDID='REPLACE_WITH_SIMULATOR_UDID'
xcrun simctl bootstatus "$SIM_UDID" -b
open -a Simulator
xcrun simctl install "$SIM_UDID" ios/build/Build/Products/Debug-iphonesimulator/Lex.app
xcrun simctl launch "$SIM_UDID" com.cavoirom.lex.ios
```

Continue to [Enable Lex](#enable-lex). If the software keyboard stays hidden, turn off
**I/O → Keyboard → Connect Hardware Keyboard** in Simulator.

### iPhone 11 Pro: signed Release build

Use a physical phone to check startup, flicker and typing with two thumbs. This path does not
require a simulator build.

1. Sign in to Xcode with an Apple Account. A [Personal Team][account] is sufficient for local testing.
2. Connect the unlocked iPhone to the Mac, trust the Mac and [pair the device in Xcode][devices].
3. On the phone, open **Settings → Privacy & Security → Developer Mode**. Turn it on, restart the
   phone and confirm. Keep the phone unlocked during installation.
4. Find the phone's UDID and the Team ID for signing:

```sh
xcrun xctrace list devices
security find-certificate -c 'Apple Development' -p ~/Library/Keychains/login.keychain-db |
  openssl x509 -noout -subject -nameopt sep_multiline
```

Use the UDID under **Devices**, not **Simulators**. Use the `OU` value from the certificate for
your team. If you have several certificates, replace `Apple Development` with the full certificate
name. If you have none, create an Apple Development certificate in Xcode under **Manage Certificates**.

Replace both values below. Run the commands in the same Terminal session. The device destination
lets Xcode register the phone and sign both the app and its extension with the same team.

```sh
DEVICE_UDID='REPLACE_WITH_IPHONE_UDID'
TEAM_ID='REPLACE_WITH_TEAM_ID'

zig build xcframework
(cd ios && xcodegen generate --spec project.yaml)
xcodebuild \
  -project ios/Lex.xcodeproj \
  -scheme Lex \
  -configuration Release \
  -sdk iphoneos \
  -destination "platform=iOS,id=$DEVICE_UDID" \
  -derivedDataPath ios/build \
  -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  build
```

If Xcode cannot register a bundle ID, set both `PRODUCT_BUNDLE_IDENTIFIER` values in
[ios/project.yaml](ios/project.yaml) to IDs available to your team. Use the app ID followed by
`.keyboard` for the extension. Generate the project again, rebuild and use the new **app** ID
in the launch command.

After the build succeeds, install and launch the app:

```sh
xcrun devicectl device install app --device "$DEVICE_UDID" \
  ios/build/Build/Products/Release-iphoneos/Lex.app
xcrun devicectl device process launch --device "$DEVICE_UDID" com.cavoirom.lex.ios
```

If iOS asks you to trust the developer, open **Settings → General → VPN & Device Management**
and select the development account. When the provisioning profile expires, rebuild and reinstall.

## Enable Lex

1. On the simulator or phone, open **Settings → General → Keyboard → Keyboards → Add New Keyboard**.
2. Select **Lex**. It does not need Full Access.
3. Open a new note in Notes. Hold the globe key and select **Lex**.
4. Type `Tieengs Vieetj`. The note should show `Tiếng Việt`.

Use an ordinary text field for these checks. [iOS switches to the system keyboard in secure
fields][keyboard]. That switch alone does not indicate a Lex restart.

## Edit a committed word

Lex can continue a word that is already in the text, including pasted text. Put the cursor at the
end of the word and type a Telex key: `tiêng` and `s` give `tiếng`. Lex loads the word only when a
letter key is pressed. Cursor movement never changes text, and Delete only deletes.

The key starts a new word instead in these cases:

- A letter, a digit or a combining mark follows the cursor.
- Text is selected. The key replaces the selection.
- The word has more than 15 characters, or the engine rejects it, for example `test` or `xoong`. The
  engine does not check spelling.
- The host changed the text or the cursor during a word, and the last letter was typed less than
  0.5 s ago.
- Delete removed a selection, or the host still reports the deleted text. This lasts until the
  keyboard appears again.

The last two cases protect against stale text from the host. They cannot detect all stale text.

## Check the keyboard on a phone

Run these checks on the phone without a debugger attached. Compare the first appearance with
later appearances in the same field before changing apps.

| Action | Expected result |
| --- | --- |
| Open and dismiss the keyboard repeatedly. Switch to another keyboard and back. | The keys appear together without a blank frame, a color flash or a jump in position. |
| Switch between light and dark modes. Switch between `ABC`, `123` and `#+=`. | The keys match the keyboard background. `LEX` stays at the bottom right of Space. |
| Open Notes, a URL field and an email field. | The bottom row adds `.` for URL and web search fields, and `@` and `.` for email. If Lex shows Globe, email has only `@`. Return shows the field's label from the first frame until the keyboard closes. |
| Switch to another app and back several times. | Lex stays. iOS does not replace it with the system keyboard. |
| Tap just to either side of the midpoint between Q and W. | The left tap selects Q and the right tap selects W. |
| Touch Q, slide to the center of W and lift. Then slide from M onto Delete. | The text reads `qm`. Nothing is deleted. |
| Touch A, then B. Lift B before A. | The text reads `ab` in the order the fingers landed. |
| Hold N, type `guy`, then lift N. | Each letter appears on touch down. The text reads `nguy`. |
| Hold Delete, then release it, slide off it, touch another key or dismiss the keyboard. | Deletion repeats only while the key remains active. |
| On `123` or `#+=`, type `?` and Delete, then Space. Repeat with `'` and Return. | `?` and Delete keep the plane. Space, `'` and Return switch to `ABC`. |
| Hold Shift, type `PV`, then release Shift. | The text reads `PV`. After the release, Shift is off. |
| Tap Shift, then Space. Repeat with Return and Delete. | Each key acts and Shift is off. |
| Hold Shift and tap `123`, then release Shift. Turn on Caps Lock, tap `123` and `ABC`. | While Shift is held, `123` does nothing. After the release, Shift is on. After `ABC`, Shift is off. |
| Tap Shift three times quickly. | Caps Lock turns on, then off. |
| Hold Shift with two fingers. Lift one, type `P`, then lift the other. | The text reads `P`. Shift stays on until the second finger lifts, then it is off. |
| Touch Return, hold Shift, lift Return, then lift Shift. | A new line appears. After the release, Shift is off. |
| Hold Shift, touch Return, slide off it and lift. Then lift Shift. | No new line appears. After the release, Shift is off. |
| If Lex shows Globe, tap Shift, touch Globe, slide off it and lift. | The keyboard does not change. Shift stays on. |
| With VoiceOver on, activate Shift, then two letters. | Only the first letter is uppercase. |
| Type `tieeng`, Space, Delete, `s`. Type `Vieet`, Return, Delete, `j`. | The words read `tiếng` and `Việt`. |
| Type `hoaf binhf`. Move the cursor to the end of `hòa` and type `s`. | The text reads `hóa bình`. |
| Type `tieeng`. Move the cursor between `ê` and `n` and type `s`. | The text reads `tiêsng`. |
| Type `Mootj ann`. Select only the last `n`, then type Delete and `s`. | The text reads `Một ans`. |

If the keyboard disappears or flashes, record the iOS version, app, field type and steps that
triggered it. A screen recording can show a layout change. It cannot establish that the extension
process restarted.

Known issues:

- After a system keyboard, such as the phone pad in Contacts, iOS shows a snapshot of the previous
  Lex keys for about 100 ms, so `.` and `@` can briefly appear or disappear.
- Sometimes the app does not resize its content when Lex opens, so the keyboard covers the bottom of
  the screen. The cause is not known.

## How the keyboard works

[Lex.swift](ios/Lex.swift) creates the setup window through `SceneDelegate`. Only the keyboard
extension links `liblex`. All Swift implementation for the extension lives in
[Keyboard.swift](ios/Keyboard.swift).

- `KeyboardViewController` reads the field settings only in `textDidChange`. The first call comes
  before `viewWillAppear`. `viewIsAppearing` draws the keys from those settings, so the first frame
  shows the field's keys. Do not read the settings in `viewIsAppearing`: the read can race a host
  change and crash. Never read `documentIdentifier`, which crashes during host transitions.
- On dismissal or a change of field or cursor, the controller cancels active touches and repeated
  deletion, and ends the current word. It ignores a Return reset from a closing field. Its `deinit`
  removes the keyboard view, which UIKit can otherwise keep alive.
- `KeyboardView` reuses buttons across letters, numbers and symbols. Return and Globe act on
  release inside their key. All other keys act on touch down, and Delete then repeats.
- `KeyboardTouches` binds each finger to its original key. No finger waits for another. A slide
  never changes the key, and a slide off cancels Return or Globe and stops the Delete repeat.
- `ShiftKey` keeps the Shift state. Letters stay uppercase while Shift is held, and the release
  sets the next state. The [Shift key specification](docs/shift-key-specification.md) gives the
  rules.
- `KeyboardLayout` uses the same rectangles to draw keys and select the nearest key. Slight drift
  keeps a held Return, Globe or Delete active. `KeyPlane` returns to `ABC` after Space, `'` or
  Return.
- `KeyboardInput` sends letters to the engine and applies its deletions and replacement text through
  `UITextDocumentProxy`. Before each letter or Delete, it checks the text before the cursor against
  the current word, so an external edit ends the word. It also finds a committed word to continue.
- `LexEngine` wraps the C functions in [lex.h](src/lex.h). `lex_is_valid_word` must accept a
  committed word before `lex_init_utf16_string` loads it.

Only `KeyboardViewController`, `KeyboardView` and the key drawing code need UIKit. The macOS tests
compile all the other types.

The playground builds a local [engine snapshot](src/lex.zig). Make engine changes in the
[upstream source](../../src/lex.zig). [build.zig](build.zig) builds stripped `ReleaseSafe` archives
for both iOS targets and repacks them with Apple's `ar` before creating `zig-out/liblex.xcframework`.
Keep the deployment target in `build.zig` and `ios/project.yaml` in sync. XcodeGen regenerates
`ios/Lex.xcodeproj` and `ios/Generated/` from the YAML file, so edit the specification directly.

[xcode]: https://developer.apple.com/xcode/system-requirements/
[account]: https://developer.apple.com/help/account/basics/about-your-developer-account
[devices]: https://developer.apple.com/documentation/Xcode/running-your-app-on-simulated-or-physical-devices
[keyboard]: https://developer.apple.com/documentation/uikit/configuring-a-custom-keyboard-interface

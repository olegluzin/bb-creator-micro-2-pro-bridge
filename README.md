# BB Creator Micro 2 Pro Bridge

A macOS menu bar app that maps the pinned chats in BB to a Work Louder Creator Micro 2 Pro. A key opens the chat at the same position in Pinned. The key light shows activity, requests for a reply, and newly completed work.

Tested on an Apple silicon Mac with a Creator Micro 2 Pro running firmware 0.6.3 over Bluetooth. The bridge is independent of BB, Work Louder and OpenAI.

## Build and connect

1. Install the macOS Command Line Tools and verify that `bb thread list --json` works in a terminal.
2. In Work Louder Input, add a second layer with empty keys to the active profile. Keep any Codex or other assignments on a separate layer. Quit Input after configuring the layers so the bridge can communicate with the pad.
3. Build the application from this checkout.

   ```sh
   ./build.sh
   ```

4. Open `build/BB Creator Micro 2 Pro Bridge.app`. In **System Settings → Privacy & Security → Input Monitoring**, add the app and relaunch it. macOS requires this permission to open the pad's HID interface. The bridge only processes reports from a matching Creator Micro 2 device.
5. With the pad connected, tap its touch sensor to select layer 2. In the bridge window click **Настроить слой BB**. The app saves a local backup, installs the BB key assignments on layer 2, then reads the keymap back to verify the change.

The bridge looks for `bb` in `~/.bb/bin`, common installation directories, and `PATH`. To run the app with a custom CLI path, set `BB_CLI` to the executable path when launching its binary.

## Settings

In BB Desktop, open **Settings → Creator Micro 2 Pro Bridge** to switch the layout, enable the dial and stick, calibrate the chat keys, and adjust colors and brightness. Keep the companion app open on the same Mac. The same controls are also available from **BB Creator → Настройки…** in the macOS menu bar, or with **⌘,** while the bridge window is active.

Choose Automatic, Russian, or English under **Plugin language**. BB saves the choice for this client. The settings screen and plugin notifications use the new language immediately. Registered command names use it the next time you open a BB window.

- **Подсветка** sets the color and brightness for each chat state. Click **Применить** to save. Empty slots stay dark.
- **Калибровать кнопки…** starts key calibration on the BB layer. Press physical keys in the order you want, then click **Сохранить порядок**. A partial calibration keeps the remaining keys in their existing order.
- **Проверить подсветку** in the menu previews the configured activity, reply and completion colors on the first occupied key.

Drag entries in BB's **Pinned** list to change which chats occupy the keys. Up to 12 positions are available. The default palette uses white for occupied keys, a blue pulse for work in progress, amber for an interaction that needs a reply, and green for a new result. Opening the chat with its key acknowledges the green indicator.

## Six chats and command keys

On BB 0.50.1 or later, install the companion plugin from this checkout.

```sh
cd bb-plugin-creator-micro-commands
npm ci
bb plugin install .
```

With layer 2 selected, open the bridge settings and choose **Включить команды BB**. The top six keys keep their Pinned positions. The lower keys send function keys that the plugin handles while the BB window is active. **Использовать 12 кнопок чатов** restores the chat-only layout.

| Key | BB action |
| --- | --- |
| Lightning | Switch between Fast and standard speed for the selected model |
| Check | Allow once when the current chat has one eligible approval |
| Cross | Decline the current approval |
| Fork | Open an idle fork of the focused chat |
| Microphone | Press to record, then press again to transcribe into that draft using the configured BB voice service |
| Send | Submit the current draft through BB's composer |

The microphone uses BB's microphone permission. The Send key is separate from transcription. The lower keys are rebindable under **BB Settings → Keyboard** as `Creator Micro` commands.

## Dial and joystick

Select **Включить колёсико и джойстик** in the bridge settings with the six-chat layout active. With desktop BB in front, turn the dial to move between the draft actions and model controls, and press it to open a control or select an option. When a dial menu opens, the first chat key lights red and dismisses that menu. Hold the dial to open the bridge settings.

The joystick moves back (left) or forward (right) in BB history, shows or hides the sidebar (down), and toggles the native `/plan` action in the current draft (up). Plan is available in composers that offer it under **Prompt actions**. The second-layer mapping can be disabled in the bridge settings.

Tilt the stick fully in one direction, then let it return to the center. History actions require a previous or next location in the BB window. Open **BB Settings → Creator Micro 2 Pro Bridge** and click **Test hardware input** to see the last signal without running its action.

Preferences and keymap backups are stored locally in `~/Library/Application Support/BB Creator Micro 2 Pro Bridge`. A previously calibrated `bridge-key-order.json` next to the app is imported on first launch. The bridge continues running when its windows are closed. Use **Завершить BB Creator Micro 2 Pro Bridge** in the menu to stop it.

For ad hoc builds, macOS may need the Input Monitoring entry re-added after a rebuild changes the code signature. Set `BB_BRIDGE_SIGN_IDENTITY` at build time to sign with an existing signing identity.

Device protocol reference. [Creator Micro 2 HID documentation from micro-manager](https://github.com/schacon/micro-manager/blob/main/docs/hacking.md)

# Deskling

by [BA Tools](https://batools.org/)

Meet BAT, a little pet that lives on your Mac.

Deskling is free for macOS 14 or later. BAT plays offline and can connect to your OpenClaw assistant for text and voice chat.

[Download Deskling for Mac](https://github.com/ba-tools/deskling/releases/latest/download/Deskling.dmg) · [Release notes](https://github.com/ba-tools/deskling/releases/latest) · [Report an issue](https://github.com/ba-tools/deskling/issues)

## Install on a Mac

Open the Deskling disk image, drag **Deskling** onto **Applications**, eject the disk image, then open **Deskling** from Applications. The pet and its welcome bubble appear on your desktop. Use the bat in the menu bar to show it again after hiding it.

This release is ad-hoc signed. If macOS blocks the first launch, try opening Deskling once, then go to **System Settings → Privacy & Security → Open Anyway** and confirm. For later versions, choose **Check for Updates…** in the Deskling menu. Choose **About Deskling** for the version, website, GitHub repository, privacy information, and full MIT License.

Already using BAT? In BAT 0.1.1 or 0.1.2, choose **Check for Updates…**. Sparkle updates the app in place and keeps your settings. The existing file can still be named `BAT.app`; **About Deskling** shows the installed version. If your older build has no public update feed, quit BAT and install Deskling from the DMG.

## Features

- a menu-bar-only app (no Dock icon)
- **Show**, **Hide**, and **Quit** actions
- an animated pet in a transparent, chromeless panel
- floating placement 24 pt from the primary display's bottom-right usable edge
- visibility on every macOS Space, including alongside full-screen apps
- a menu action that demos all nine animation states
- one reversible magical-vortex transition for animated show and hide
- push-to-talk OpenClaw conversations with listening, thinking, and speaking states
- text chat with streamed OpenClaw responses and a growing, scrollable transcript
- persistent Text/Voice mode selection in both the menu and chatbox
- unread-response animation and message badge when the chatbox is closed
- chat-bubble placement above the dragged pet, with automatic on-screen fallbacks
- a right-click pet menu matching the menu-bar controls
- persistent Auto, Light, and Dark chatbox themes
- global keyboard shortcuts for pet visibility and push-to-talk
- drag-to-move placement with direction-aware running animation

Drag BAT anywhere within a display's usable area. BAT keeps that position through
show/hide cycles and returns to the default bottom-right position after relaunch.

## Meet BAT

Open Deskling and the pet waves hello. Choose **Make me jump**, drag BAT to a
comfortable spot, or use the bat in the menu bar to hide and show it. These
actions work offline without an account, microphone permission, or Docker.

The welcome bubble appears automatically once. Click BAT to reopen the last
bubble you chose, or choose **Meet BAT** from the menu to return to the pet
controls. Choose **Open chat** to connect your own OpenClaw gateway. BAT looks for a gateway on this Mac and then on the local network. Check the suggested address or enter your own, choose **Connect**, and approve the device if the gateway asks. Once connected, **Say hello** sends a first message. You can return to the pet with **Play offline**.

## Voice chat

Select **Voice** in the menu or chatbox, then choose **Talk** or press
**Control–Option–Space** to open the unified chatbox and begin talking. BAT appears automatically if it
is hidden, displays live transcription, detects the end of the utterance, sends
the transcript to your configured OpenClaw gateway, and reads the
streamed response aloud. Use the same Talk control or shortcut again to cancel.
OpenClaw receives the recognized text. Apple speech recognition may use Apple’s service when on-device recognition is unavailable.

Phase 3 (always-listening wake-word detection) is intentionally **not planned**.
BAT only accesses the microphone after an explicit click, menu action, or keyboard
shortcut—even when Voice mode is selected. Future phases can add follow-up
conversations, interruption support, and custom integrations without requiring
an always-on microphone.

OpenClaw pairing, gateway settings, and current
limitations are documented in [`docs/OPENCLAW.md`](docs/OPENCLAW.md).

Choose **Chat** from the menu bar to open the shared transcript. In Voice mode, the same chatbox opens with its voice controls ready;
listening begins only after choosing **Talk**. The bubble grows
until its fixed maximum transcript height, then becomes scrollable. It stays on
screen and automatically stays above BAT as the pet is dragged, falling back to
another edge only when there is not enough vertical room. The icon in the
chatbox's top-right corner switches between text and push-to-talk controls.
BAT remembers this choice. Responses are spoken whenever Voice mode is selected
and remain silent in Text mode.

If the chatbox is closed when a response finishes, BAT waves and displays an
unread-message badge. Clicking BAT opens the transcript at the newest response
and clears the badge. Closing the chatbox does not discard conversation history.

## Keyboard shortcuts

- **Control–Option–B** — show or hide BAT
- **Control–Option–Space** — open the chatbox; in Voice mode, start or cancel
  talking; in Text mode, focus the text input

These shortcuts are system-wide and work while another app is active.

## Local Pocket TTS

BAT uses the built-in Mac voice by default. Enable **Use local Pocket TTS voice** in the menu to use the service at `127.0.0.1:8124` with **Lola**. Speech begins as audio arrives rather
than waiting for the complete response. If Pocket TTS is unavailable before audio
starts, BAT automatically falls back to macOS TTS.

Start Pocket TTS with `docker compose up --build --detach` from
`Services/pocket-tts`. The separate Chatterbox Nano experiment remains under
`Services/chatterbox-tts`.

## Open and run

Open `Deskling.xcodeproj` in Xcode, allow Swift Package Manager to fetch the pinned Sparkle dependency, select your signing team for development, and run the **Deskling** scheme. To build a drag-to-Applications disk image locally with Xcode and no signing account, run `scripts/package-macos.sh`. See the [macOS release instructions](docs/RELEASING.md) for update signing and distribution.

From Terminal:

```sh
xcodebuild -project Deskling.xcodeproj -scheme Deskling -configuration Debug build
open ~/Library/Developer/Xcode/DerivedData/Deskling-*/Build/Products/Debug/Deskling.app
```

## Pet artwork

The preview opens with **Painted BAT**. Choose **Make me jump** to see BAT crouch, leave the ground, open its wings, and land. **Pet artwork** in the menu switches between the painted design and the original sprite artwork. BAT remembers the choice. The painted design honors the macOS Reduce Motion setting.

### Original sprite artwork

The original mascot source, key poses, individual frames, and packed atlases live under `Artwork/Pet`. Run `scripts/build-pet-spritesheet.sh` to rebuild the lossless WebP resource used by the app. The rendered height is controlled by `PetWindowController.petHeight`.

`Artwork/Pet/OpenPetsPackage/bat` contains the minimal `pet.json` and `spritesheet.webp` pair for importing the mascot into OpenPets.

### Pet artwork specification

For a static pet, supply a transparent-background PNG with:

- sRGB color space
- at least 340 px height; 512–1024 px height is preferred
- a portrait or near-square canvas, ideally around a 0.75–1.0 width-to-height ratio
- the pet tightly cropped with only intentional transparent padding
- the feet/base aligned consistently near the canvas bottom

The original sprite renders at 170 pt tall inside a 180 × 190 pt area. Pixel art is rendered with nearest-neighbor interpolation. Smooth illustration can use high-quality interpolation with a one-line view change.

The animation atlas follows OpenPets' 192 × 208 frame, 8-column, 9-row layout. It contains 57 populated frames for idle, right/left running, waving, jumping, failed, waiting/listening, speaking/working, and review/thinking states. Separate transparent PNG frames remain available for later hand refinement.

## Reference project

This app takes the focused desktop-window behavior from [OpenPets](https://github.com/alvinunreal/openpets): transparent/chromeless presentation, a floating always-on-top level, all-Spaces visibility, and a 24 pt bottom-right margin. It does not copy OpenPets' Electron, plugin, agent-integration, motion, or multi-pet layers.

The BAT mascot artwork is original; OpenPets-derived layout and timing conventions
remain covered by its MIT license. See `THIRD_PARTY_NOTICES.md`.

## Contributing

Bug reports, feature requests and pull requests are welcome. Build instructions are above. Run the Deskling scheme’s tests in Xcode before submitting a change. Deskling is available under the [MIT license](LICENSE).

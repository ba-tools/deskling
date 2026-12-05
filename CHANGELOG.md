# Changelog

## 0.1.2 · 2026-12-05

Use explicit SwiftUI binding setters for the artwork menu and gateway address so the public source also builds with Xcode 26.3.

## 0.1.1 · 2026-12-05

First public release for macOS 14 and later, with a universal drag-to-Applications download and signed in-app updates.

- Meet BAT, try a jump, or drag the pet to another part of your desktop. The pet works offline.
- Connect a local or nearby OpenClaw gateway for optional text and voice chat.
- Setup gives Bonjour a second chance to find gateways on first use. BAT reads its Keychain identity before opening the time-limited gateway handshake and shows device-approval guidance if OpenClaw closes the connection before confirming access.

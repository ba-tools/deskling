# Connect Deskling to OpenClaw

The desktop pet works offline. To add text and voice chat, you need a running OpenClaw gateway you own or have permission to use.

1. Choose **Open chat** in the welcome bubble or **Connect OpenClaw…** in the menu bar.
2. Deskling checks this Mac first, using port 18789 and any port set directly in the local OpenClaw config, the standard launch agent, or Deskling’s environment. If that finds nothing, Deskling looks for OpenClaw gateways advertising with Bonjour on the same local network. Allow Local Network access if macOS asks. If an advertised gateway has no verifiable direct TLS connection and the Tailscale Mac app is installed, Deskling checks whether the local Tailscale client knows that machine and tries its HTTPS address. Deskling fills in a single verified address, or offers **Choose gateway** when it finds several. You can always type an address. If the gateway is on another network or Deskling cannot verify a secure route, enter the HTTPS address supplied by its owner.
3. Choose **Connect**. If Deskling asks for a token or password, enter the credential supplied by the gateway owner in the secure field. For token authentication, **Copy token command** copies the command to run in Terminal on the gateway computer. Paste the resulting token into Deskling. Deskling uses it for setup. The device credential returned by OpenClaw is what Deskling saves in the Mac login Keychain.
4. If approval is required, open the gateway dashboard, find **Devices**, and approve the pending **Deskling** request for read and write access. Alternatively use **Copy command** and run the command on the gateway host. When no request ID is available, the command lists pending devices so you can identify Deskling. Return to Deskling and choose **Check again**.
5. Choose **Say hello** or type your first message. For voice, switch to **Voice** and choose **Talk**. Deskling requests microphone and speech-recognition permissions on first use.

**Play offline** takes you back to the pet. **OpenClaw Settings…** lets you change the gateway or disconnect. Deskling keeps the last working address until a replacement connects successfully. Disconnecting clears the saved address and visible conversation. To revoke the device credential, remove Deskling from the gateway’s devices.

## What is sent and saved

- During discovery Deskling waits for the OpenClaw WebSocket greeting and closes the connection. It sends no sign-in request and creates no pending device approval. Deskling only signs in after you choose **Connect**.
- Deskling sends typed text or the recognized transcript over a WebSocket. Speech recognition uses Apple’s on-device recognition where available and may use Apple’s service otherwise.
- A remote gateway requires TLS. A loopback gateway on the same Mac can use plain WebSocket. Enter gateway credentials in the separate secure field.
- Deskling stores the working address in app preferences. Each gateway address has its own Ed25519 identity and device token in the login Keychain. The setup token or password stays in memory during pairing. An existing personal alpha installation needs to enter its address and pair once with this version.
- Text and voice share the `bat` conversation on the gateway’s default agent. Other channels keep their own conversations. The local transcript lasts for the app session.
- Speech uses the built-in Mac voice by default. **Use local Pocket TTS voice** enables the optional Lola service. If that service is unavailable before playback begins, the Mac voice takes over.

If the gateway goes offline, the pet stays available. **Reconnect** checks the address again. Opening Deskling after a relaunch keeps the gateway idle until you reconnect or submit a turn.

[OpenClaw device approval](https://docs.openclaw.ai/cli/devices) · [Gateway protocol](https://docs.openclaw.ai/gateway/protocol)

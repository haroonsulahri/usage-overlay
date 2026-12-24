# Usage Overlay for macOS

Version 0.6.0 is an open-source public preview for Apple Silicon Macs running macOS 14 or later. The Swift code is covered by the repository’s [MIT license](../LICENSE).

## Get started

1. Download [the Apple Silicon ZIP and SHA256SUMS.txt](https://github.com/haroonsulahri/usage-overlay/releases/tag/macos-v0.6.0) into the same directory. Verify the ZIP there with `shasum -a 256 -c SHA256SUMS.txt`.
2. Unzip the app and move it to Applications. This preview is ad hoc signed. It has no Developer ID signature or Apple notarization. macOS may block the downloaded app. You can build it locally from the source below.
3. Sign in with Codex CLI or the ChatGPT desktop app. Open Usage Overlay and look for the percentage in the menu bar. Select **Settings…** to configure it. Changes save immediately.

Codex is enabled by default. The Claude and Cursor connections are experimental. They have been tested with sample responses but successful live account reads are unverified. Multi-display placement has been tested with simulated display layouts.

## Settings

- **General** controls visibility, position, Codex refresh frequency and launch at login. Keep the app in a stable location before registering it. If macOS requests approval, use Open Login Items.
- **Appearance** controls theme (System, Light or Dark), the rail icon and percentage, animated usage changes and the Other providers section. macOS Reduce Motion overrides the animation setting. Each provider can show Remaining or Used independently. Display choices never change alert thresholds.
- **Providers** enables optional Claude and Cursor connections. When an enabled provider is frontmost the rail follows it. Choose a default for other apps in the menu bar and enable Show Rail in All Apps for terminal use.
- **Notifications** requests macOS permission only when switched on. Set warning and critical percentages (70 and 90 by default) and use Send Test Notification. The first sample for each window establishes a baseline. A jump over both levels sends only the higher alert. Pausing clears the baseline.
- **Diagnostics** shows connection status, the last successful refresh, request duration and the next scheduled check. **Test** runs a real refresh for an enabled provider. **Disconnect** stops this app’s Codex requests until **Reconnect** or the next app launch. It does not sign you out or close any other Codex session.

### Updates and logs

Choose **Check for Updates** in the menu bar or Diagnostics. The app checks up to 100 recent public GitHub releases on request, ignoring drafts, prereleases and incompatible packages. Stable tags should use `macos-v0.6.0` or `v0.6.0` format with a macOS ZIP, DMG or PKG named for arm64, x86_64 or universal. When the API is rate limited, the public Atom feed can identify newer macos-v tags but cannot verify assets. **View Releases** opens GitHub. Nothing downloads or installs automatically.

**Show Logs in Finder** opens `~/Library/Logs/Usage Overlay/`. The current and previous logs each hold up to 256 KiB. Events use UTC timestamps, fixed event codes, provider names and optional elapsed milliseconds. No raw errors, usage readings, identities or credentials are recorded. **Clear Logs** asks before deleting the two app log files. Logging resumes with the next event.

### Provider setup

Claude requires a Claude Code login in the default Claude Code-credentials Keychain item. Claude Desktop alone may not provide this. Allow the Keychain read if prompted. Cursor requires a signed-in local editor with its standard state.vscdb file. Each integration checks every five minutes. These unofficial APIs may change. The app reads the saved access token only for enabled integrations, sends it to api.anthropic.com or api2.cursor.sh respectively, blocks redirects and does not save or renew tokens. Sign in again through the provider and refresh after expiry.

### Build from source

From the repository root, use the Swift toolchain included with Apple’s Command Line Tools.

```sh
cd macOS
swift run LimitsTests
./build.sh
"dist/Usage Overlay.app/Contents/MacOS/Overlay" --check
open "dist/Usage Overlay.app"
```

The build produces an ad hoc signed app and ZIP for the build machine's architecture in `dist/`. The tests are offline. The optional `--check` command requests live Codex limits and prints window counts.

### Using the rail

By default Codex starts at 100% remaining and counts down as you work. Claude and Cursor show usage consumed. Alerts are based on usage consumed for all providers. Hover over the rail for limit windows, live countdowns and local reset times. The detail card scales with the active window, scrolls when space is short, counts down each second and requests fresh data just after a reported reset. Click the rail, use the pin button or choose **Pin Details** in the menu to keep the card open. Unpin to return to hover mode. Pinning persists across launches and follows the selected provider.

**Hide in full screen** is off by default. When enabled, the app hides both panels when a frontmost app window covers the rail’s display. This uses window bounds, so a borderless window covering the entire screen also qualifies. The menu bar control stays available.

When enabled, **Other providers** shows the first available usage window for each other enabled provider. Hover over its row for the last update or connection status. These summaries reuse current readings and never start additional requests. With just one enabled provider the section is hidden.

The macOS bundle uses the repository’s Codex and Cursor images from `src/UsageOverlay/Assets/Logos` and Claude image from `docs/images/providers`. They identify the providers. Trademarks belong to their respective owners.

### Window and display tracking

**Follow active window** is on by default. The rail uses the visible part of the frontmost standard window and selects the display containing the largest part of it. It reads window geometry without requesting screen images or Accessibility control. When the active window is unavailable, placement falls back to the display. **Show rail in all apps** extends tracking to other apps using the default provider.

Drag inside the window to keep the same relative position through moves and resizes. Drag outside to turn tracking off and keep a fixed screen position. The original screen offsets from older versions remain available with tracking off. **Reset Rail Position** clears custom placement and restores edge alignment. Toggle tracking back on to follow windows again.

Use **Display** to choose a specific screen. If the chosen screen is unavailable, the rail uses another display until it returns. With tracking off and no saved position, automatic placement follows the pointer.

### Live Codex connection

The app looks for Codex in ~/.local/bin, /opt/homebrew/bin, /usr/local/bin and the ChatGPT or Codex application bundle. Sign in using Codex. Usage Overlay keeps one Codex App Server child running over stdio. Diagnostics shows **Listening** when connected. An account/rateLimits/updated event triggers a fresh main-limit read. An account/updated event also clears the previous reading and invalidates outstanding replies. The client checks auth.json modification time and size to restart on saved sign-in changes. It does not read credentials or request conversations.

Separate Codex sessions may not send events to this process. **Codex fallback refresh** checks every 60 seconds by default and can be changed in General. An interrupted connection retries after five seconds. Pause and Disconnect release the app’s own child process. Resume and Reconnect start a fresh session.

## Live integration checks

The regular app excludes the diagnostic switches. To create a local diagnostic bundle without changing the release ZIP, run the following from the macOS project directory.

```sh
./build.sh
swift build -c release --product Overlay -Xswiftc -DLIVE_TESTS
app=".build/Usage Overlay.app"
ditto "dist/Usage Overlay.app" "$app"
cp "$(swift build -c release --show-bin-path)/Overlay" "$app/Contents/MacOS/Overlay"
codesign --force --sign - "$app"
```

Quit the regular app first. Select one check at a time. The provider checks access the respective saved sign-in and contact the provider, so run them only for accounts you wish to test.

```sh
check=--notification-check
open -n -W --stdout "$PWD/.build/result.log" "$app" --args "$check"
cat .build/result.log
```

- `--notification-check` requests permission, submits a unique notification and verifies that it appears in Notification Center before removing just that test notification.
- `--login-check` temporarily registers the current bundle if no service is registered, checks whether macOS enabled it and unregisters it. Check that the result confirms restoration. macOS may immediately launch a normal instance. This does not test a logout and login.
- `--claude-check` and `--cursor-check` report counts only. Claude Desktop may include Claude Code even when the CLI is absent from PATH. A desktop login alone does not establish a Claude Code session.

# LappgNotch

**English** · [Tiếng Việt](README.vi.md)

A macOS app that shows CPU, GPU, RAM, network, battery, Focus and notifications from Claude Code and Hermes Agent right in the notch.
The notch interface is built on [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit).

<img src="docs/images/en/dashboard.png" width="760" alt="The open notch panel: network, Focus, battery, three Claude and Hermes sessions, CPU, GPU and RAM history">

The images on this page are rendered from the app's own interface with sample data.

There is also a [Windows 11 version](#windows-11-version).

Requirements: macOS 14 or later, Xcode with Swift 6. On Macs without a notch, the panel and notifications appear as a floating window (not yet tried on a real machine).

## Install

```bash
scripts/build-app.sh
```

```bash
open dist/LappgNotch.app
```

To keep it, copy `dist/LappgNotch.app` to `/Applications`.
The script signs with an Apple Development certificate if you have one, and ad hoc otherwise. The app is not notarized, so a build is only suited to the machine it was built on.

The app is in English by default. To switch to Vietnamese, choose it in **Settings…** → **General** and reopen the app.

## Updates

The app asks GitHub once a day whether there is a new version, and tells you once in the notch. It never installs anything by itself: click **Update and reopen** in **Settings…** and it downloads the new version, checks it against the SHA-256 on GitHub, replaces the old app and reopens.

- The request to `api.github.com` carries nothing about you or your Mac beyond what any web request does. Turn off **Check every day** to stop it; **Check for updates…** in the menu bar still works.
- After an update, macOS may ask again for Accessibility, Location and Full Disk Access, because releases are not signed with an Apple Developer ID.
- The app needs write access to the folder it is in. The SHA-256 protects against a damaged download, not against someone taking over the GitHub account.
- Version 0.2.0 and earlier do not have this feature: download the next version by hand once.

## Use

- At rest, the notch shows three bars for CPU, GPU and RAM and the CPU percentage on the left. The battery is on the right, along with the Claude or Hermes status when there is a session.
- Move the pointer to the notch to open the full panel: network, Focus and battery sit beside the notch, with Claude and Hermes sessions and CPU, GPU and RAM history below. To keep it open, choose **Keep panel open** in the menu bar.
- Click a notification or session to return to that conversation in the Claude or Hermes app. For sessions in a terminal or editor, that app comes to the front, but the right tab is not selected yet.
- Move the pointer over a notification to keep it on screen. Click × to dismiss it without opening anything.

<img src="docs/images/en/compact.png" width="760" alt="The compact notch when idle, when Claude is running, when Hermes is running and when Claude is waiting for you">

<details>
<summary>Settings window</summary>

<img src="docs/images/en/settings.png" width="460" alt="Every option in the Settings window">

</details>

## Network

<img src="docs/images/en/network.png" width="760" alt="The Network tab: Wi-Fi with Internet, Wi-Fi and VPN switches, network profiles, download and upload speed, IP address, router and DNS">

- Open the **Network** tab, or click the network icon to the left of the notch, to see the active interface, VPN, speed, IP, router and DNS.
- The notch tells you when the network drops, when you move between Wi-Fi and Ethernet, and when a VPN turns on or off. While offline, a red icon stays in the notch until you reconnect.

<img src="docs/images/en/network-hud.png" width="760" alt="The notch reporting offline, switched to Wi-Fi, Wi-Fi sign-in needed, no Internet, VPN on, and the red icon shown while offline">

- Turn on **Check for a working Internet connection** in Settings to also learn when Wi-Fi needs a sign-in or has no Internet. It is off by default, because it loads a small page from `captive.apple.com` every 5 minutes and after each network change (about every 20 seconds while there is a problem).

<img src="docs/images/en/network-states.png" width="760" alt="The Network tab when Wi-Fi needs a sign-in, with a Sign in button, and when offline">

- **VPN:** a switch for every VPN in System Settings, including those from other apps such as Tailscale.
- **Wi-Fi:** turn it on or off, scan, and choose a network. macOS only shows Wi-Fi names to apps with Location access. The app asks the first time you click **Choose network** and does not read your location. Passwords go straight to macOS and are not stored.

<img src="docs/images/en/network-wifi.png" width="760" alt="The Wi-Fi list: the current network, a saved network, an open network and a locked one">

- **Network profiles:** create them in Settings to switch IP and DNS quickly, for example between home and the office. The app saves the old settings first, checks the Internet through `captive.apple.com`, and restores them if the connection breaks or the app is closed midway.
- **Run scripts when the network changes** (off by default): runs the executable files in `~/Library/Application Support/LappgNotch/network.d` one after another, for at most 30 seconds each. Argument 1 is the interface; argument 2 is `up`, `down`, `vpn-up`, `vpn-down` or `connectivity-change`. The environment has `CONNECTIVITY_STATE`, `DEVICE_IP_IFACE`, `IP4_ADDRESS`, `IP4_GATEWAY` and `CONNECTION_ID`. Files that other users can edit are not run.

<img src="docs/images/en/network-profiles.png" width="760" alt="Settings: the network profile list, scripts on network change, and the profile editor with IP, router and DNS">

## HUD

<img src="docs/images/en/hud.png" width="760" alt="HUD for volume, mute, brightness, power connected, power disconnected and low battery">

When you change the volume or brightness, plug in or unplug, or the battery drops to 20% and 10%, the notch briefly shows the new level. Each kind has its own switch in **Settings…**.

- The macOS HUD still appears alongside by default. Turn on **Replace the macOS HUD** to let the app handle the volume and brightness keys; this needs Accessibility access. ⇧⌥ still makes small steps and ⌥ still opens System Settings.
- Brightness is only tracked on the built-in display, through Apple's private `DisplayServices` framework, so a later macOS version may break it. Gradual changes from the ambient light sensor are ignored.
- Devices whose volume cannot be set in software, such as many HDMI displays, have no volume HUD.

## Notifications from every app

Turn on **Settings…** → **Replace macOS notifications** to show notifications from Mail, Messages, Slack and others in the notch instead of as banners in the corner. It is off by default and needs Accessibility access.

- The app reads the banner, shows it in the notch and moves the banner off screen without closing it, so it still goes to Notification Center. The content is not written to disk or sent anywhere.
- The **Notifications** tab in the notch panel keeps the latest 100, including those from Claude and Hermes: app, time, title and text. The history is only in memory and is gone when you quit.
- Click a notification to open the same place the banner would. Once the banner has expired (about 5 seconds), it only opens the app.
- Apps with notifications off or blocked by Focus have no banner, so the notch stays silent too.
- Persistent alerts, such as calendar reminders, show in the notch for 12 seconds and then return to the corner so you do not miss them.
- Banners from the Claude and Hermes apps themselves are left alone, because the notch already has its own notifications for them.

<img src="docs/images/en/history.png" width="760" alt="The Notifications tab: history from Hermes, Claude, Mail and Calendar">

macOS has no official API for this. If a later version changes how banners are built, the app leaves them as they are.

## File shelf

<img src="docs/images/en/music-shelf.png" width="760" alt="The panel with a music card and a shelf holding two files">

Drag files from Finder to the notch and the panel opens so you can drop them on the shelf. From there, drag them to another app, double-click to open, or send them with AirDrop. The shelf only holds shortcuts: emptying it does not delete the original files. You can also add files with `open -a LappgNotch <file>`.

## Music

The panel shows the current track from Music or Spotify, with previous, play/pause and next buttons. The app only learns the track from the first change or play/pause after it opens. Music in a browser does not appear.

## Notifications from Claude Code

<img src="docs/images/en/alerts.png" width="760" alt="Six notifications: permission needed, turn finished, task done, stopped with an error, Hermes asking to run a command, Hermes with a question">

Open **Settings…** from the menu bar and click **Connect**. The app adds hooks to `~/.claude/settings.json`, keeps your other hooks, and makes a backup named `settings.json.lappgnotch-<time>.bak`. The file is rewritten with its keys in alphabetical order. **Disconnect** removes only the app's hooks.

| Notification | Hook event |
| --- | --- |
| Claude needs permission, has a question or is waiting for you | `PermissionRequest`, `Notification` |
| Claude finished, with the time taken and a short answer | `Stop` |
| Task 2/5 done | `TaskCreated`, `TaskCompleted` |
| Claude stopped with an error | `StopFailure` |

The hook passes JSON through the Unix socket `~/Library/Application Support/LappgNotch/hook.sock`, which only your account can access. The app opens no network port, sends no data out and does not store session content. If the app is not running, the hook exits at once and does not hold Claude up.

For sessions on a VM or server, see [Other machines over SSH](#other-machines-over-ssh). Claude cloud sessions do not appear.

## Notifications from Hermes Agent

Open **Settings…** → **Hermes Agent** → **Connect**. The app copies a small plugin to `~/.hermes/plugins/lappgnotch` and runs `hermes plugins enable lappgnotch`, so Hermes itself edits `config.yaml`. **Disconnect** runs `hermes plugins remove lappgnotch`.

| Notification | Hermes hook |
| --- | --- |
| Hermes needs permission, has a question or needs a password | `on_human_input_request`, `on_session_prompt` |
| Hermes finished, with the time taken and a short answer | `post_llm_call`, `on_session_end` |
| Task 2/5 done | `post_tool_call` of the `todo_list` tool |
| Hermes stopped with an error | `on_session_end` |

The plugin only observes, shares the socket with the Claude hooks and ignores every error, so Hermes works normally when the app is not running. Subagents do not appear as separate sessions. Only the default profile in `~/.hermes` is supported. Tested with Hermes Agent 1.0.8.

## Other machines over SSH

<img src="docs/images/en/remote.png" width="760" alt="A Claude session on dev-vm and a Hermes session on gpu-server in the notch, with a permission request from dev-vm">

Claude Code and Hermes on a VM or server also report to the notch, with the machine's name. Open **Settings…** → **Other machines over SSH**, type the address as you would after `ssh` (a name from `~/.ssh/config`, `user@host` or `ssh://user@host:port`) and click **Connect**.

You need:

- A login with an SSH key or ssh-agent; the app never asks for a password. For a new machine, run `ssh` to it once in Terminal to accept its host key.
- `python3` or `perl` on that machine, and an sshd that allows socket forwarding (the default).

What the app does:

- On the other machine it adds hooks to `~/.claude/settings.json` (with a backup next to the file), installs the script `~/.lappgnotch/hook`, and installs the Hermes plugin if Hermes is there. **Disconnect** removes these, unless another Mac still uses them.
- It keeps one `ssh -R` connection that forwards the socket `~/.lappgnotch/<id>.sock` to your Mac. No network port is opened. It reconnects after a network drop or sleep; events sent in between are lost.

Limits:

- Clicking a notification from another machine only dismisses it, unless that session was opened from the Claude app on this Mac.
- Claude Code or Hermes inside a container on that machine cannot see the hooks. Only the default Hermes profile is supported.
- Any `LocalForward` set for that machine in `~/.ssh/config` is opened by this connection too.

## Windows 11 version

<img src="docs/images/en/windows.png" width="760" alt="The Windows version: Overview panel, notification history and Network tab opened from the taskbar">

A small strip on the taskbar shows CPU, GPU, RAM and the progress of Claude Code and Hermes; click it to open the panel. It also has notification history for every app and a Network tab with VPN, Wi-Fi and network profiles. This is a preview; see [windows/README.md](windows/README.md) for setup and limits.

Ready-made downloads for macOS and Windows are on the [Releases](https://github.com/phamlap2808/LappgNotch/releases) page.

## Focus permission

macOS has no public API for the name of the current Focus. The app reads `~/Library/DoNotDisturb/DB`, for which macOS requires **Full Disk Access**. This is a broad permission and it is optional: without it the Focus icon shows a "?" and everything else still works.

This is an internal format that may change between macOS versions. A Focus turned on by a schedule may not be recorded there and can show as off.

## Where the numbers come from

- CPU: `host_processor_info`, averaged over all cores.
- GPU: `PerformanceStatistics` of `IOAccelerator` (not an officially documented API).
- RAM: app + wired + compressed, close to "Memory Used" in Activity Monitor.
- Network: the total of all `en*` interfaces.
- Battery: `IOPowerSources`.

Updated every 2 seconds.

## Development

```bash
swift test
```

Interface text is written in both languages side by side with `tr("Tiếng Việt", "English")`. Set `LAPPG_LANG=vi` or `LAPPG_LANG=en` to force one when testing.

Try installing and removing the plugin with a real Hermes in a temporary folder:

```bash
LAPPG_HERMES_HOME=/tmp/hermes-test swift test --filter HermesInstallTests
```

Try the whole SSH path with a real machine (install hooks, connect, wait for events, then remove):

```bash
LAPPG_SSH_HOST=my-vm LAPPG_SSH_SECONDS=30 swift test --filter RemoteLiveTests
```

`Sources/LappgCore` holds measurement and event handling; `Sources/LappgNotch` holds the interface.

## License

[GNU GPL v3](LICENSE) or later. Third-party components: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The file shelf, music controls, HUD replacement and full-screen hiding take ideas from [boring.notch](https://github.com/TheBoredTeam/boring.notch) (GPL v3).

The network features take ideas from [NetworkManager](https://github.com/NetworkManager/NetworkManager) (primary interface, connectivity levels, events on network changes); the code is written separately and uses none of that project's code.

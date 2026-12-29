# LappgNotch for Windows 11 (preview)

**English** · [Tiếng Việt](README.vi.md)

A small strip next to the system tray shows CPU, GPU, RAM and the progress of Claude Code and Hermes. Click it to open the panel.

<img src="../docs/images/en/windows.png" width="760" alt="Overview panel, notification history and Network tab">

Screenshots from a real Windows 11 desktop with sample data.

## Install

You need the [.NET 10 SDK](https://dotnet.microsoft.com/download).

```powershell
dotnet publish LappgNotch -c Release -o publish
publish\LappgNotch.exe
```

Put the app in its final place before connecting: the Claude hook calls `LappgNotch.exe` directly. If you move it, open the app once so it can repair the hook.

The app is in English by default. To switch to Vietnamese, right-click the tray icon, open **Ngôn ngữ / Language**, choose **Tiếng Việt** and reopen the app.

## Updates

The app asks GitHub once a day whether there is a new version. To update, right-click the tray icon and choose **Update to …**: the app downloads it, checks its SHA-256, replaces its own files and reopens. Other files in the folder are left alone.
Turn off **Check for updates every day** to stop the daily request. Version 0.2.0 and earlier do not have this: download the next version by hand once.

## Connect Claude Code and Hermes

Use the buttons in the panel, or right-click the tray icon. Choose the same item again to disconnect.

- **Claude Code:** the app adds hooks to `%USERPROFILE%\.claude\settings.json`, backs the file up first and keeps your other hooks.
- **Hermes:** the app copies a plugin to `%LOCALAPPDATA%\hermes\plugins\lappgnotch` and has the `hermes` command enable it.

Sessions that were already open may need a restart. Events travel through a named pipe that only your account can open, never over the network.
Assistants running in WSL or on other machines are not supported yet.

## Notifications from every app

Turn on **Replace Windows notifications** from the tray icon. Banners with their own buttons (calls, alarms) are left to Windows.
The **Notifications** tab keeps the latest 100 in memory until you quit.

## Network

<img src="../docs/images/en/windows-network.png" width="760" alt="Choosing Wi-Fi, Wi-Fi that needs a sign-in, and offline">

The **Network** tab shows the active adapter, VPN, speed, IP, router and DNS. From there you can also:

- **Turn VPNs on and off**, for those set up in Windows Settings and Tailscale. VPNs from other apps cannot be controlled yet.
- **Turn Wi-Fi on and off and choose a network.** Windows only shows network names when Location access is on. The app does not store passwords.
- **Switch network profiles** (IPv4 address and DNS). Windows asks for administrator approval each time. If the connection breaks, the app restores the old settings.

Options in the tray menu:

- **Notify when the network changes** (on by default): the strip tells you when the network drops, when you move between Wi-Fi and Ethernet, and when a VPN turns on or off.
- **Check for a working Internet connection** (off by default): detects Wi-Fi that needs a sign-in or has no Internet. When on, the app loads a small page
  from `www.msftconnecttest.com` every 5 minutes and after each network change, about every 20 seconds while there is a problem.
- **Network profiles…**: create, edit and delete profiles (shown below).
- **Run scripts when the network changes** (off by default): runs the `.cmd`, `.bat`, `.ps1` and `.exe` files in `%APPDATA%\LappgNotch\network.d` one after another, for at most 30 seconds each.
  Argument 1 is the adapter number; argument 2 is `up`, `down`, `vpn-up`, `vpn-down` or `connectivity-change`.
  Environment variables: `CONNECTIVITY_STATE`, `IP4_ADDRESS`, `IP4_GATEWAY`, `CONNECTION_ID` (the VPN name).

<img src="../docs/images/en/windows-profiles.png" width="680" alt="The Network profiles window: the list, and the editor with IP, router and DNS">

The ideas come from [NetworkManager](https://github.com/NetworkManager/NetworkManager); the code is written separately.

## Testing

`dotnet test Tests` runs on any operating system. `LappgNotch.exe --shots folder` tests on the real taskbar; it restarts
Explorer and switches between light and dark mode, so only run it on a virtual machine.

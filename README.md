# Sshuttle VPN — macOS Menu Bar App

A native macOS menu bar app for [sshuttle](https://github.com/sshuttle/sshuttle), modelled after the original 2011 GUI.

## What it looks like

- **Menu bar icon** — a shield that turns green (filled) when connected
- **Dropdown menu** — Connect / Disconnect / Preferences… / Quit
- **Preferences window** — SSH Server, SSH Username, Subnets, option checkboxes

## Requirements

| Requirement | How to get it |
|-------------|---------------|
| macOS 12 Monterey or later | — |
| Xcode Command Line Tools | `xcode-select --install` |
| sshuttle | `brew install sshuttle` **or** `pip3 install sshuttle` |

## Build

```bash
chmod +x build.sh
./build.sh
```

This produces `Sshuttle VPN.app` in the same directory.

## First launch

macOS may block the app because it isn't code-signed. Fix with:

```bash
xattr -cr "Sshuttle VPN.app"
open "Sshuttle VPN.app"
```

Or: right-click the .app → Open → Open anyway.

## Install permanently

```bash
cp -r "Sshuttle VPN.app" /Applications/
```

Then add it to **System Settings → General → Login Items** to start on login.

## Default settings

The app ships with your exact command pre-filled:

| Setting | Default |
|---------|---------|
| SSH Server | `77.42.42.150` |
| SSH Username | `felix` |
| Subnets | `0.0.0.0/0` |
| No latency control | ✅ on |
| Forward DNS | off |

Change anything via **Preferences…** in the menu.

## How it works

When you click **Connect**, the app runs:

```
sshuttle -r felix@77.42.42.150 0.0.0.0/0 --no-latency-control
```

(adjusted to whatever you have saved in Preferences)

The process is managed directly — no sudo wrapper needed as long as sshuttle can run with your current permissions (it handles privilege escalation internally via a helper script).

When you click **Disconnect** (or Quit), the process is terminated and any orphaned `sshuttle` processes are killed with `killall sshuttle`.

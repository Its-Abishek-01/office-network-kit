# Changelog

## v1.5.3

Compatible with v1.0 - v1.5: PCs can be updated one at a time and keep messaging each other.

**To get the whole fix on a PC, run `Update-Messenger.bat` (or `tools\Repair-This-PC.bat`) from this kit on it once.** The Update button in the messenger brings the waiting and the clearer message, but reserving the port needs one of these two.

### Fixed
- **"Office Messenger could not start: port 51515 is already in use on this PC."** Windows can hand that port to any program that goes online, for example a browser, and then the messenger gave up.
  - Setup, update and repair now **reserve the port** for the messenger, so Windows no longer gives it to other programs. Uninstalling gives it back.
  - If the port is busy anyway, the messenger **waits and opens by itself** as soon as it is free.
  - Clicking the shortcut meanwhile shows **which program has the port**, or that another Windows user is signed in, and what to do.
- **A PC that was running but saw nobody online** because another program had only the UDP half of the port. The messenger now waits for both halves.

### Changed
- `tools\Diagnose-This-PC.bat` names the program that has the port, shows whether the port is reserved, and recognises a copy that is stuck behind its own error message.
- `tools\Repair-This-PC.bat` also reserves the port. It briefly closes a running messenger to do that, and starts it again.

## v1.5.2

Compatible with v1.0 - v1.5: PCs can be updated one at a time and keep messaging each other. The messenger itself works the same as v1.5.0.

### Added
- **`tools\Repair-This-PC.bat` - one-click repair when the messenger doesn't open any more.** It puts back missing, empty or wrong shortcuts (Startup, Desktop, Start menu) and the firewall rules, then starts the messenger. Windows asks for permission only if something has to be repaired; name, photo and office key are kept.
- After repairing, it checks that the shortcuts are still there. If an antivirus blocks or deletes them, it says so and names the antivirus that is turned on, and starts the messenger directly so the PC can be used until it is restarted.

### Changed
- `tools\Diagnose-This-PC.bat` points to the repair tool when shortcuts are broken.

## v1.5.1

Compatible with v1.0 - v1.5: PCs can be updated one at a time and keep messaging each other. The messenger itself works the same as v1.5.0.

### Added
- **`tools\Diagnose-This-PC.bat` - find out why the messenger doesn't work on a PC.** Double-click it on that PC (no admin rights needed). It checks the installed files, office key, shortcuts, network, firewall and antivirus, then starts the messenger and shows the real reason if it can't, including error messages that are normally hidden. If only the shortcuts are blocked, it starts the messenger directly so the PC can be used until it is restarted.
- It recognises **shortcuts that an antivirus deleted or emptied**. Setup and update then stop with *"Unable to save shortcut"*, and the Desktop icon says *"This file does not have an app associated with it"*.
- The result is saved in the kit's `reports` folder, so it can be read on another PC. It contains only a fingerprint of the office key, never the key.

## v1.5.0

Compatible with v1.0 - v1.4: PCs can be updated one at a time and keep messaging each other.

### Added
- **Join office - no key files to copy.** A PC set up from the public download has its own, different office key, so it can't read anyone's messages and shows "No one online yet". Now:
  - That PC notices other Office Messenger PCs on the network and says so ("Found 3 PCs running Office Messenger, but this PC isn't part of that office yet") with a **Join office** button.
  - On a PC that is already in the office: tray icon > **Add a PC to this office** shows a 6-digit code (works once, expires after 2 minutes, cancelled after 3 wrong tries).
  - On the new PC: **Join office**, type the code. The office key is sent encrypted over the network, installed (Windows asks for permission once), and the messenger restarts. The old key is kept as `messenger-key.txt.bak-<date>`.
  - Tray menu: **Join another office...** is also there for switching offices.
- The PC that is not in the office yet is answered right away when it looks for people, so the Join button appears within seconds.

## v1.4.3

Compatible with v1.0 - v1.4: PCs can be updated one at a time and keep messaging each other.

### Fixed
- **A PC that saw nobody online** (for example a laptop on Wi-Fi while the other PCs are on cable). Some routers drop broadcast messages between Wi-Fi and cable, so PCs never found each other. The messenger now also asks every address on its own network directly: when it starts, when you press **Refresh**, whenever nobody is online, and every 5 minutes.

## v1.4.2

Compatible with v1.0 - v1.4: PCs can be updated one at a time and keep messaging each other.

### Fixed
- **The Update button appears sooner.** The **Refresh** button now also checks GitHub for a newer version (it only looked for people before), and the automatic check runs every 6 hours instead of every 24.

### Added
- `dev\Publish-Release.ps1` builds, signs, pushes and publishes a release in one command.

## v1.4.1

Compatible with v1.0 - v1.4: PCs can be updated one at a time and keep messaging each other.

### Added
- **"Can't receive" in the people list.** A PC that announces itself but does not accept messages (usually its firewall) is greyed out with a red *Can't receive* label instead of *Online*, and a failed send tells you to run `Setup-This-PC.bat` on that PC.

### Fixed
- **Busy PCs no longer show "Not delivered" for messages that arrived.** When there is no answer, the sender waits longer and tries once more with the same message. The receiver ignores duplicates, so there is no second pop-up.
- Setup and update create missing shortcut folders and use Windows' configured Startup, Start menu and public Desktop locations. Restart after an in-app update and uninstall use the same locations.
- Setup reports an incomplete installation when files were copied but a later step failed, with instructions to rerun setup.

## v1.4.0

Compatible with v1.0 - v1.3: PCs can be updated one at a time and keep messaging each other. Calls work between PCs that both have this version.

### Added
- **Voice calls.** A phone button next to each person whose PC can take calls. They see who is calling and click **Answer** or **Decline**; during the call there is **Mute** and **End call**. A missed or declined call shows **Call back**. Calls stay on the office network and use the messenger's existing port, so no new firewall rule or setup is needed. The audio is encrypted (AES-256) and signed with keys made from the office key for that one call. Calls are written to the history.
- **Reply to a reply.** A reply pop-up now has a reply box, so people can answer back and forth without a chat window. PCs on older versions still show replies with OK only.
- **History keeps the last 24 hours.** Older entries are deleted automatically, also after the PC was switched off.
- **Dark mode.** The Send window, pop-ups and My profile follow the Windows light/dark setting. One click on the moon / sun button in the Send window (or *Dark mode* in the tray menu) switches it and remembers the choice (`Theme` in `config.json`). The title bar and scroll bars turn dark too.

### Changed
- Slimmer scroll bars that match the light and dark colours.
- Running `Setup-This-PC.bat` again keeps the other settings in `config.json` (it used to keep only the name).
- Test copies (`-ConfigDir`) keep their own message history instead of writing to the real one.

## v1.3.0

Compatible with v1.0 - v1.2: PCs can be updated one at a time and keep messaging each other.

### Added
- **My profile.** Click your own avatar (or tray menu → *My profile*) to set your name and a photo. Photos are cropped to a circle, shrunk to about 10 KB, and appear in everyone's Send list and on your pop-ups. Other PCs fetch a changed photo once and keep it.
- **Away status.** A person shows as **Away** (amber) when their PC is locked or has had no mouse/keyboard input for 5 minutes (`AwayMinutes` in `config.json`). The sender is told when a message went to someone who is away.
- **Update now.** When a newer version exists, the Send window shows **Update** and the tray menu *Update now*. One click and the Windows prompt: the new version is fetched from an office PC that already has it (no internet needed) or from the latest GitHub release, and installed **only if it carries the publisher's RSA-3072 signature** and is newer. The installed program re-checks the signature as administrator right before replacing itself, then restarts.
- **`Update-Messenger.bat`.** One-click update from the kit, with no questions; closes by itself. Use it once to bring v1.0 - v1.2 PCs to v1.3.
- `dev\Build-Release.ps1` (build and sign a release) and `dev\New-SigningKey.ps1` (key for your own builds).

### Changed
- Saving the profile keeps other `config.json` settings (the old name box rewrote the whole file).
- Setup and update also install the release signature, so every PC can pass updates on to the others.

## v1.2.0

Fully compatible with v1.0 and v1.1: PCs can be updated one at a time, and old and new versions keep messaging each other.

### Added
- **Encryption.** Messages between two v1.2+ PCs are encrypted with AES-256 and signed (encrypt-then-MAC). The keys are derived from the existing office key, so nothing new has to be distributed. Messages to and from older PCs still use the older, unencrypted format, and the Send window and pop-ups show which is which.
- **Messages are addressed to one PC.** A PC refuses a message meant for another PC, so after a router restart (when PCs can swap IP addresses) a message can never pop up on the wrong screen. The sender sees "address changed, refreshing" and can send again a moment later.
- **Versions everywhere.** The tray menu and Send window show this PC's version; the Send window shows each person's version.
- **Update notice.** The tray menu and Send window show "Update available" when a newer version runs on another office PC (works without internet) or is published on GitHub (checked once a day; turn off with `"UpdateCheck": false` in `config.json`).
- **`tools\Check-Office.bat`.** Read-only status table of every PC on the network: messenger version, file sharing, PCs with a different office key, set-up PCs that are switched off.
- `-ToPc` command-line option to send encrypted, addressed messages.

## v1.1

### Fixed
- The messenger no longer opens a console window, and keeps running when windows are closed. On PCs where Windows Terminal is the default terminal app, the old shortcuts ran it inside a visible terminal window, and closing that window stopped it. It now starts through `conhost.exe --headless`.
- Setup no longer fails with *"'powershell' is not recognized"* on PCs whose `PATH` is missing the PowerShell folder: PowerShell and other Windows tools are called by their full path.

## v1.0

First release: network sharing setup and Office Messenger.

OFFICE NETWORK KIT
==================
Sets up Windows PCs in an office so they can see each other on the network
(file and printer sharing) and send pop-up messages to each other
(Office Messenger). No server, no internet, no accounts needed.

REQUIREMENTS
  - Windows 10 or 11, PCs connected to the same office network (cable or Wi-Fi)
  - An administrator account on each PC (the setup asks for permission)

ON EACH OFFICE PC
  1. Copy this folder to a pendrive and plug it in.
  2. Double-click  Setup-This-PC.bat  and click Yes.
  3. Confirm it is connected to your OFFICE network, then answer the questions.
     It asks before each part:
       1. Network sharing  - marks the office network as Private and turns on
                             Network Discovery + File and Printer Sharing
                             (Private networks only - never on public Wi-Fi)
                             Optional: give the PC a clear name (e.g. ACCOUNTS-01)
       2. Office Messenger - installs the pop-up messenger
  4. If you gave the PC a new name, restart it when convenient.

  Safe to run again on the same PC (for example to update the messenger).
  Every PC you set up is recorded in office-pcs.csv.

CHECK THE WHOLE OFFICE
  Double-click  tools\Check-Office.bat  (no admin needed, changes nothing).
  It lists every PC: messenger running + version, file sharing on/off.

IF THE MESSENGER DOES NOT WORK ON ONE PC
  Double-click  tools\Diagnose-This-PC.bat  on that PC (no admin needed).
  It shows the real reason and saves a report in the kit's reports folder.
  To put back missing shortcuts and firewall rules, and to reserve the
  messenger's network port, double-click
  tools\Repair-This-PC.bat  and click Yes if Windows asks.

UPDATING TO A NEW VERSION
  From v1.3.0 on: click Update in Office Messenger (or right-click the tray
  icon -> Update now) and click Yes. That's all.

  PCs on v1.0 - v1.2 (once): copy your messenger\messenger-key.txt into the
  new kit, then double-click  Update-Messenger.bat  on each PC and click Yes.
  No questions - it closes by itself. Name and office key are kept.

  No need to update all PCs at once - old and new versions work together.

THE OFFICE KEY (messenger-key.txt)
  - The FIRST time you install the messenger, the setup creates a new office key
    in the messenger folder. Use the SAME kit (same key) for every PC in the office.
  - PCs with different keys cannot message each other.
  - Keep the key private: anyone with it can send pop-ups to your office PCs.

USING OFFICE MESSENGER
  - Starts automatically with Windows. Blue chat icon near the clock.
  - Click the icon or the Desktop shortcut -> tick people -> type -> Send.
  - Quick messages: Come to my desk, Call me, Meeting now, Check your email.
  - Urgent = red pop-up with alert sound.
  - The person can reply with one click (Coming now / Give me 5 min / OK, seen)
    or type a reply. A reply pop-up has a reply box too, to answer back.
  - Voice call: click the green phone next to a person. They click Answer.
    During the call: Mute and End call. Both PCs need v1.4 or newer.
    A headset works best (with speakers the other person may hear an echo).
    If the microphone stays silent: Settings > Privacy > Microphone >
    turn on "Let desktop apps access your microphone".
  - Dark mode: click the moon at the top of the Send window (sun = back to light).
  - Click your own picture at the top to set your name and photo.
  - Amber "Away" = that PC is locked or nobody touched it for 5 minutes.
  - Right-click the icon: Message history (last 24 hours), My profile,
    Dark mode, Update now, Exit.
  - A PC only receives messages while it is switched on and someone is signed in.

SHARING THIS KIT WITH SOMEONE ELSE
  Delete these two files from the copy first:
    messenger\messenger-key.txt   (your office key)
    office-pcs.csv                (your list of PCs)
  Their first setup will then create their own key.

REMOVING
  tools\Uninstall-Office-Messenger.bat  removes the messenger from a PC.
  Network sharing can be turned off in Settings > Network & internet >
  Advanced network settings > Advanced sharing settings.

IF SOMETHING IS BLOCKED
  - "Windows protected your PC": click More info -> Run anyway.
  - Antivirus warning, "Unable to save shortcut", or a Desktop icon that does not
    open: allow C:\ProgramData\OfficeMessenger in the antivirus, then run
    tools\Repair-This-PC.bat.
  - "Port 51515 is already in use" or "can't open yet": another program has the
    messenger's port. Restart that PC, then run  Update-Messenger.bat  from this
    kit on it once. That reserves the port, so it does not happen again.
  - Messenger shows "NOT delivered": that PC is off, asleep, or no one is signed in.

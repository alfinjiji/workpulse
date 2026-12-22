# WorkPulse on Android

The phone app is the same code as the desktop app, with phone layouts below
720 dp wide and everything that needs your computer left out (Docker, local
shells, agents, local deploys, runner hosts). Plan:
[android-companion.md](../plans/android-companion.md), issue #16.

What it does:

| Tab | What you get |
|---|---|
| Board | Column chips, swipe between columns, filters, new task, hold a card to move it |
| PRs | Status chips, search, PR detail with checks, merge and update branch |
| Servers | Your servers (synced from the desktop), add one, prod-confirmed SSH with extra keys |
| Vault | Fingerprint unlock, copy (marked sensitive, cleared after 30 s), add |
| More | Notes, todos, stickies, deployments, chats, notifications, settings |

## Install

1. On the [latest release](https://github.com/alfinjiji/workpulse/releases/latest),
   download `workpulse_<version>.apk` (it is also listed in `SHA256SUMS`).
2. Open it. The first time, Android asks to allow your browser (or file app)
   to install apps: allow it, then go back and install.
3. Later versions: the app shows **Update available** (More → Update), and
   **Download APK** gets the new one. Installing over the old one keeps your
   data. A build signed with another key (a debug build) cannot update it:
   uninstall first.

With `adb`:

```bash
gh release download -R alfinjiji/workpulse -p '*.apk' -p SHA256SUMS --clobber
```

```bash
sha256sum --check --ignore-missing SHA256SUMS
```

```bash
adb install -r workpulse_*.apk
```

## First run

1. **GitHub**: Sign in with GitHub shows a code; approve it in the browser.
   The token stays in the phone's secure storage.
2. **Google** (vault, notes, synced settings): Settings → Accounts → Connect
   Google opens Android's account picker. This needs the Android OAuth client
   below; without it Google says the app is not registered.
3. **Vault**: unlock once with your passphrase. From then on the fingerprint,
   face or screen lock opens it (Settings → Vault → Unlock with fingerprint).
   The vault locks as soon as the app leaves the screen, and screenshots are
   blocked while it is open.
4. **Servers and repos** arrive from your desktop through config sync once
   the vault is unlocked (Servers tab shows the sync state).
5. **Notifications**: allow them when Android asks. PRs and the board are
   checked about every 15 minutes with the app closed (Settings →
   Notifications → Background checks).

## Google sign-in setup (once, by the Google Cloud project owner)

Android identifies the app by its package name and signing certificate, so
there is no client ID in the build. Add an **Android** OAuth client to the
same Google Cloud project as the desktop client:

1. Get the certificate fingerprints:
   - release key: `keytool -list -v -keystore workpulse-release.jks -alias workpulse`
   - debug key (local debug builds): `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android`
2. Google Cloud console → APIs & Services → Credentials → Create credentials
   → OAuth client ID → Application type **Android**.
3. Package name `dev.workpulse.workpulse`, SHA-1 of the release key. Create a
   second Android client with the debug SHA-1 if you build debug APKs.
4. The OAuth consent screen and enabled APIs (Drive, Sheets) are the ones the
   desktop already uses. If the consent screen is in *Testing*, your Google
   account must be a test user.

Until this is done, Connect in Settings → Accounts says Google sign-in isn't set
up (Android reports `UNREGISTERED_ON_API_CONSOLE` or `DEVELOPER_ERROR`). Google
is optional: with GitHub sync on, the vault, notes and settings sync through the
private sync repo.

Nothing to rebuild: the next **Connect Google** on the phone works.

## Device checklist

Run these on a real phone after installing a new build; note the phone model
and Android version.

- [ ] Sign in with GitHub; board and PRs load; rotate the phone, nothing overlaps
- [ ] Board: swipe columns, hold a card → Move to, new task, filters
- [ ] PRs: open one, checks show, merge asks first
- [ ] Connect Google; notes, todos and stickies load and sync with the desktop
- [ ] Vault: passphrase once, then fingerprint; leave the app and come back: locked, fingerprint asked
- [ ] Vault: recent-apps preview is blank while unlocked; a copied secret shows as hidden in the clipboard preview
- [ ] Servers from the desktop appear; add one with a pasted key; it works on the desktop too
- [ ] Prod server: confirm, then fingerprint; red bar; Esc, Tab, Ctrl+C and arrows work; turn Wi-Fi off and back: Reconnect
- [ ] Close the app; a PR's checks fail (or someone moves a card): a notification arrives within ~15 min; tapping it opens the item
- [ ] Settings → Notifications → Background checks off: no more notifications
- [ ] Deployments (with pipelines on the desktop): runs list, re-run and cancel ask first
- [ ] Chats: the code on the phone matches the desktop's Phones list; after Approve, threads load; with phone control on, a reply reaches the desktop and a merge gate asks for the fingerprint; with the app closed, "An agent needs you" arrives
- [ ] Update: install the previous release, then More → Update → Download APK installs over it with data kept

## Agent chats on the phone

Agents run on the desktop; the phone reads and answers their chats through
your Google Drive, end-to-end encrypted.

1. Desktop: Settings → Agents → Phones → **Share agent chats with my phones**.
2. Phone (signed in to the same Google account): open More → Chats. It shows
   a code like `ABCD-EFGH`.
3. Desktop: the phone appears under Phones with the same code. Check the codes
   match, then **Approve**.
4. To reply and approve or reject gates from the phone, also turn on
   **Allow phone control** on the desktop (off by default; without it the
   phone only reads). Merges and budgets ask for the phone's fingerprint.

A decision taken on the desktop first wins: the phone then shows "Already
decided on desktop". Commands expire after 24 hours. **Remove** on the
desktop rotates the key, so a removed phone can't read anything newer. The
background check notifies "An agent needs you" from the file's plain header,
with no chat content.


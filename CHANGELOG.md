# Changelog

## Next

## 0.3.9

- **The one-time OCR preparation no longer looks like a hang.** After
  installing Yetda or updating macOS, macOS prepares its text recognition
  for Yetda once, which takes up to a minute on macOS 27. Yetda starts it
  at launch, and the first-run guide shows it getting ready while you
  grant permissions. A capture taken before it's done shows a small notice
  under the menu bar icon and pastes as soon as masking is ready, or
  choose *Don't Paste*. It is never pasted unmasked. The menu shows the
  same status under *Hide Secrets in Captures*.
- **Korean, Japanese and Chinese on macOS 27.** Its automatic language
  detection garbles CJK text next to Latin text (`비밀번호: sunshine`),
  so password labels were missed. If your Mac's languages include one of
  them, Yetda also reads the capture in that language and uses it for
  lines with CJK text; keys are still matched in both readings.
- Password labels in Japanese and Chinese: `パスワード`, `暗証番号`,
  `密码`, `密碼`, `口令`.
- A key with one misread character (`…h0ØaE5gU`, a `Bearer` token with
  `ø`) is now hidden to its end instead of up to that character.
- `curl-u user:pass` (OCR dropped the space) is caught.
- Fixed over-masking where a placeholder line followed by an assignment
  (`api_key=<your-key>`, `TOKEN=$GITHUB_TOKEN`, `sha256: …`) was taken for
  one key wrapped across lines.
- Homebrew: the cask uses `depends_on macos: :ventura` (the string form is
  deprecated).

## 0.3.8

- **Secret masking works again on macOS 26.** 0.3.6 switched OCR to the fast
  recognizer, which breaks keys apart (`sk-p ro j-…`, `=` read as `-`), so
  most keys slipped through unmasked. Yetda reads with the accurate
  recognizer again; the fast one is only a fallback when it fails.
- More passwords are recognized by their label, even when they are plain
  words: `DB_PASS=` / `ADMIN_PW=`, Korean labels (`비밀번호:`, `비번`,
  `암호`, `패스워드`), quoted values with spaces, `password hunter2`,
  `.netrc` lines, and command lines (`mysql -p…`, `--password=…`,
  `curl -u user:…`, `sshpass -p`, `redis-cli -a`, `docker login -p`).
  Placeholders such as `${VAR}`, `your-api-key-here`, `xxxxxxxx` and paths
  (`PWD=/Users/…`) are left alone.
- A mask that reaches the end of a word now goes a little past it, so the
  last characters of a key no longer show beside the mask.
- In `.env` files, a line after a secret is no longer taken for the tail of
  a wrapped key, so each line keeps its name visible.

## 0.3.7

- A new first-run permission guide shows Screen Recording and Accessibility
  with live status. **Allow** opens the right System Settings pane and keeps
  a Yetda card below it that you drag into the list, with the + button as a
  fallback. The guide closes itself once both are on, and the menu's
  *Grant …* items open it too.
- Auto-paste now returns every capture to the app that was in front when the
  capture started, instead of the most recently used app from a fixed target
  list. Per-app ⌃V/⌘V overrides still apply, and Orca now defaults to ⌘V.

## 0.3.6

- OCR no longer spends around 20 seconds compiling the accurate model when
  Yetda starts on macOS 26 or later. It starts with the fast on-device
  recognizer; earlier macOS versions keep the more accurate recognizer.
- Once an OCR fallback works, Yetda reuses it for the rest of the launch
  instead of retrying slower broken setups for every capture.

## 0.3.5

- **macOS 27 OCR, for real this time:** macOS 27 has a Vision bug where the
  accurate text recognizer fails (E5RT error 13) and stays broken until the
  app restarts. Yetda now falls back to the fast recognizer instead of
  holding the capture back with *⚠︎ not pasted (OCR)*.
- Text recognition runs one capture at a time. On macOS 27 its first run
  takes about 20 s; captures taken meanwhile now wait instead of failing,
  and the menu bar shows *⏳ OCR* until it is ready.
- Captures that queue up are all saved, but only the newest one is pasted.

## 0.3.4

- **Fix for macOS 27:** text recognition failed on the Neural Engine, and
  since secret masking fails closed, every capture stopped at
  *⚠︎ not pasted*. Yetda now retries on the CPU, then with the previous
  recognition model, and keeps the setup that works.
- When a capture is held back, the status names why: *(OCR)*, *(locate)*,
  *(save)* or *(read)*.

## 0.3.3

- **Feedback** menu: *Report a Bug…* opens the GitHub issue form with your
  Yetda and macOS versions and paste target filled in; *Suggest an Idea…*
  opens the idea form. Nothing is sent until you submit it in the browser.
- Website moved to [yetda.app](https://yetda.app).

## 0.3.2

- **Paste Into** menu replaces *Also Paste into*, *Added Apps* and *Paste Key*:
  it names the app the next capture goes to and lists every target — the
  terminals and agent apps on this Mac, then the apps you added — with each
  one's paste key, which you can change per app. Add the app you were just in,
  or any app with **Add App…**. A paste key forced for all apps carries over
  to each terminal and added app.

## 0.3.1

- **Agent desktop apps:** auto-paste also goes to the Claude, Codex and ChatGPT
  desktop apps (with `⌘V`), whichever of them or your terminal you used last.
- **Added Apps** menu: any app you add as a paste target gets `⌘V` by default;
  pick `⌘V` or `Ctrl+V` per app, or remove it.
- **Support Yetda…** menu item and a Sponsor link (GitHub Sponsors); the app
  only opens the page in your browser.

## 0.3.0

- **Hide secrets, closer gaps:** the body of a private key under its
  `BEGIN … PRIVATE KEY` header is hidden, not just the header; a key the
  terminal wrapped onto the next line is hidden on both lines (including when
  neither part is recognizable alone); plain-word passwords
  (`PGPASSWORD=postgres`) are hidden, with only known stand-ins (`required`,
  `<your-key>`, `$TOKEN`, …) left alone.
- The on-device model judges a capture's unknown-format strings in one request,
  so a busy screen no longer times out line by line.
- A new capture cancels a paste still in progress, so an older paste can't put
  its image back on the clipboard.
- The cross-line decisions live in `YetdaCore` (`ScreenshotRedaction`) with tests;
  CI also builds and tests on macOS 26.
- **Signed releases:** Developer ID + hardened runtime, notarized dmg, and a
  Homebrew cask (`brew install --cask woonmayer/tap/yetda`); `scripts/release.sh`
  and a tag-triggered release workflow. Universal binary (Apple silicon + Intel).
- **/shots skill ships with the app:** on first launch Yetda asks once whether to
  install it for Claude Code (`~/.claude/skills`) and Codex (`~/.agents/skills`);
  toggle it per agent from the menu. Its own copies update with the app; edited
  copies are left alone.
- **Renamed ClipShot → Yetda** (옜다, Korean for “here, take it”). New bundle ID
  `io.github.woonmayer.yetda` and capture folder `~/Yetda/`; settings and
  `~/ClipShot/` are carried over on first launch. macOS asks for Screen
  Recording and Accessibility again, since permissions follow the bundle ID.
- Kaku added to the known terminals; **Also Paste into “<app>”** menu item
  adds any other app as an auto-paste target.
- **Hide secrets:** on-device OCR finds API keys, tokens, passwords and card
  numbers in each capture and blacks them out (on by default). Apple's
  on-device model double-checks unknown formats on macOS 26 with Apple
  Intelligence. Masks are solid password-field pills; *Paste Last Capture
  Without Hiding* undoes a mask (original kept in memory for 5 minutes).
- **Also paste text:** optionally paste the capture's OCR text after the image.
- Works with any terminal coding agent (Claude Code, Codex, Gemini CLI,
  opencode, …); README and landing page say so.
- **Paste Key** menu: Automatic, or force `Ctrl+V` / `⌘V` (e.g. Cursor CLI).
- App icon (`scripts/make-icon.sh` regenerates it).
- Landing page in `docs/` for GitHub Pages.
- Promo videos (`assets/promo*.mp4`), built with Remotion in `promo/` (`npm run render`).

## 0.2.0

- **Auto-paste:** after a capture, Yetda brings the last active terminal to
  the front and presses `Ctrl+V`, so the image lands in Claude Code's prompt.
- **⌘⌘ capture:** tap ⌘ twice to capture (toggle in the menu).
- **Paste Recent (⌘⇧1):** thumbnail menu of the 10 newest captures.
- Menu warnings when Screen Recording or Accessibility permission is missing.
- Capture filenames include milliseconds; only Yetda-named files in
  `~/Yetda/` are listed, cleared, or pruned.
- Extra terminals via `defaults write … extraTerminalBundleIDs`.

## 0.1.0

- Menu bar app: ⌘⇧2 region capture to clipboard and `~/Yetda/`, pending
  count badge, 7-day auto-prune, and the `/shots` Claude Code skill.

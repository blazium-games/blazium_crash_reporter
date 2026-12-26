<p align="center">
  <img src="docs/media/banner.png" alt="Blazium Crash Reporter: lets players send a crash report, in their own words, only when they choose to" width="100%">
</p>

<p align="center">
  <a href="https://docs.blazium.app">Docs</a> ·
  <a href="https://blazium.app/chat">Discord</a> ·
  <a href="https://blazium.app">Blazium Engine</a>
</p>

# Blazium Crash Reporter

When a Blazium game, the Blazium editor or the Blazium Hub crashes, the engine saves a crash dump on the player's computer and starts this small window. The player sees which reports are waiting, can say what they were doing, and chooses whether to send each one. **Nothing leaves the computer until they press Send Report.**

It runs on Windows and Linux, 64-bit and 32-bit, and is built from the same engine branch as the editor (`blazium_4.8`).

<p align="center">
  <img src="docs/media/crash-reporter.gif" alt="Picking a report, typing what happened and sending it" width="720">
  <br><sub>A recording of the real app with three sample reports and a local test server. You can also watch the <a href="docs/media/crash-reporter.mp4">MP4</a>.</sub>
</p>

## What the player can do

- **See every waiting report.** The list shows each crash that has not been sent yet. Pick one to send, or Discard it.
- **Say what happened.** The "What happened?" box goes along with the report, so you get the player's own words next to the stack.
- **Send without an account.** There is no sign-in and no code. The app ID and build ID say which game and build crashed.
- **Choose what to share.** "Include dump and logs" sends the crash dump and the game's log. "Send anonymously" leaves out the installation and the play session, which are only there if the player agreed to them in the game.
- **Know it worked.** After sending, the report leaves the list and the player can copy a support code. If something could not be sent, the window says why, keeps the report on the computer and offers **Try again** and **Save a copy**. A copy has only what the player chose to share.
- **Reach you.** Set `application/crash_reporter/contact_url` to a web address or `mailto:` address, and a "Contact the developer" link shows.
- **Read it in their language.** English, German, Spanish, French, Brazilian Portuguese, Russian, Japanese, Korean and Simplified Chinese, chosen from the computer's language. The report details stay in English.
- **Use only the keyboard or a gamepad.** Tab, or the shoulder buttons, reach every control. Enter, or the lower button, presses it.
- **Read your privacy policy.** Pass `--privacy-url` and a "Privacy policy" link shows at the top.

<table>
  <tr>
    <td><img src="docs/media/report-message.png" alt="A report selected and a message typed"></td>
    <td><img src="docs/media/report-sent.png" alt="A report whose files did not arrive, with the support code and Try again"></td>
  </tr>
  <tr>
    <td><sub>Typing what happened</sub></td>
    <td><sub>The files did not arrive: one press tries again</sub></td>
  </tr>
</table>

## Add it to your game

1. Get `crash_reporter` (or `crash_reporter.exe`) for your platform from the [catalog](https://cdn.blazium.app/crash_reporter/crash_reporter.json), and place it next to your game's executable.
2. In Project Settings, turn on `application/crash_reporter/enabled`, set `upload_mode` to `Sidecar` or `Both`, and set `endpoint` to where reports should go.
3. Export your game as usual. When it crashes, the engine starts the reporter for you.

The details, including how the editor finds the reporter, are in the reference below.

## Where reports go

If the service returns a support code, select **Copy support code** and share it with the developer so they can find your report. You can copy the code even when the report arrived but its files need a retry.

The reporter sends to the endpoint you set. If you set none, it uses the Blazium Games address, `https://api.blazium.online/api/v1/public/crashes`. For Blazium Games, use the app ID and build ID shown on your project's Builds page, or the version you registered for that build. A report for an unknown app ID or build is refused. When the endpoint is a Blazium Games crash address (one with `/api/v1/public/crashes`), it uses the two-step upload: it sends the report first, then the dump and log to the upload links it gets back. A retry carries the same report ID, so it does not create a second report. For any other address it sends everything in one multipart request, the format the Blazium crash reporter server accepts.

---

## Part of Blazium

### Blazium Engine

[Blazium Engine](https://blazium.app) is the free MIT game engine. The editor and the tools in the table below belong to it. `blazium-cli` installs editors, manages projects, remote-controls a running editor, and deploys to Steam and itch.io. Two lines ship: `blazium-dev` is the Godot 4.3+ line, and `blazium_4.8` is the Godot 4.8+ line. Hub, the crash reporter, skills, and subagents track `blazium_4.8`.

### Blazium Games

[Blazium Games](https://blazium.games) is a separate store, operated by Divine Games, Inc. It is the platform for playing and publishing games, applications, mods, and assets. A game on that store does not have to be made with the Blazium engine, and the engine does not require that store. `chauffeur` is the only upload tool for Blazium Games. Docs are at [docs.blazium.games](https://docs.blazium.games).

### Community

- Official website: [https://blazium.app/](https://blazium.app/)
- IndieDB blog: [https://www.indiedb.com/engines/blazium-engine](https://www.indiedb.com/engines/blazium-engine)
- Official community: [Discord](https://blazium.app/chat)
- Docs: [docs.blazium.app](https://docs.blazium.app)

### Ecosystem

| Product | Role | Release |
|---------|------|---------|
| [Engine](https://github.com/blazium-games/blazium) | The editor. Two lines: `blazium-dev` (Godot 4.3+) and `blazium_4.8` (Godot 4.8+). Hub, crash reporter, skills, and subagents track `blazium_4.8`. | [blazium.app/download](https://blazium.app/download) |
| [CLI](https://github.com/blazium-games/blazium-cli) | Install editors, projects, remote control, Steam and itch.io deploy. Not the Games uploader. | Linux and Windows, x86_64 and x86_32. Catalog: [cli.json](https://cdn.blazium.app/cli/cli.json) |
| [Hub](https://github.com/blazium-games/blazium-hub) | Desktop companion; installers bundle the CLI. Engine builds track `blazium_4.8`. | Linux and Windows, x86_64 and x86_32. |
| [Crash reporter](https://github.com/blazium-games/blazium_crash_reporter) | Sidecar UI for engine and Hub crash reports. Engine builds track `blazium_4.8`. | Linux and Windows, x86_64 and x86_32. Catalog: [crash_reporter.json](https://cdn.blazium.app/crash_reporter/crash_reporter.json) |
| [Toolchain](https://github.com/blazium-games/blazium-toolchain) | PS1, PS2, N64, and Interactive DVD. `ps3` and `ps4` are reserved and do not ship. | Linux and Windows, x86_64 and x86_32. Catalog: [toolchain.json](https://cdn.blazium.app/toolchain/toolchain.json) |
| [Skills](https://github.com/blazium-games/blazium-skills) | Agent skill packs for Claude, Cursor, Codex, and Grok. Own semver, separate from the 0.8.x API baseline. | Catalog: [skills.json](https://cdn.blazium.app/skills/skills.json) |
| [Subagents](https://github.com/blazium-games/blazium-subagents) | Studio roster that loads those skills. Own semver. | Catalog: [subagents.json](https://cdn.blazium.app/subagents/subagents.json) |
| [Blazium Games](https://blazium.games) | Separate store. Upload with chauffeur, not with these tools. | Site [blazium.games](https://blazium.games), docs [docs.blazium.games](https://docs.blazium.games). |

How this engine differs from Godot, Redot, Unity, and Unreal is in the [engine README](https://github.com/blazium-games/blazium).

## Reference

The rest of this page is the full reference.

### Private release symbols

Create and protect the `production` environment before activating the release workflow. Restrict it to trusted release branches and require review. Set `SYMBOL_RECIPIENT_CERT` as a repository variable containing the public PEM certificate for a dedicated RSA encryption pair.

Store `SYMBOL_UNWRAP_KEY`, `REPORTER_SYMBOL_ACCESS_TOKEN` and `REPORTER_SYMBOL_SECRET_KEY` as secrets of that environment. Use the matching private key and credentials scoped to build registration and symbol uploads for the reporter's existing project. The release job must verify the signed native images and symbol receipts before publishing. Keep the encryption pair separate from the signing key.

### Builds

Published binaries are Linux and Windows, x86_64 and x86_32. CI compiles the export editor and templates from `blazium-games/blazium` branch `blazium_4.8`. CDN upload runs only after every required build exists. Catalog: [crash_reporter.json](https://cdn.blazium.app/crash_reporter/crash_reporter.json).

This project does **not** contain Breakpad. The engine writes `{crash-dir}/{id}.dmp` plus `{id}.json` metadata. This app only presents and uploads those files.

Companion ingest server: [blazium_crash_reporter_server](https://github.com/blazium-games/blazium_crash_reporter_server).

### CLI contract

The engine launches this binary with already-resolved identity:

```text
crash_reporter --crash-dir <dir> --report-id <id> --endpoint <url> --app-id <id> --build-id <id> --contact-url <url> --privacy-url <url> --restart <game>
```

`--restart` is optional. With the path of an existing program, the window shows **Restart the game**.

The window writes `shown` into `{id}.state` for each new report in its list. An engine that reads it can skip these reports when it opens the window at start. If sending fails because of the connection or too many reports, the window writes `failed`, so the engine can offer that report once more.

The **engine** no longer accepts `--app-id` / `--build-id` (unknown flags). This sidecar still does. Sidecar JSON fills gaps when a flag is omitted.

### How the engine finds this binary

- **Editor:** pass `--crash-reporter <path>` when launching the editor. Relative paths are resolved next to the editor executable. Editor identity is SCons-baked (`editor_app_id`, `editor_build_id`); there is no engine CLI override.
- **Exported games:** place this binary next to the game executable. Games use `application/crash_reporter/*` in Project Settings:
  - `reporter_filename` (default `crash_reporter` / `crash_reporter.exe` on Windows)
  - `reporter_path` as a fallback (relative to the executable, or absolute)
  - optional `reporter_sha256` (lowercase hex; empty skips the check)

### Export beside a utility

1. Export this project for Windows or Linux (point the export preset at a `crash_reporter=yes` custom template if you want the same engine tree as the utility).
2. Place the binary next to the utility executable.
3. In the utility project set:
   - `application/crash_reporter/enabled = true`
   - `application/crash_reporter/upload_mode = Sidecar` or `Both`
   - `application/crash_reporter/reporter_filename` (or `reporter_path`)
   - `application/crash_reporter/endpoint` to the ingest URL

### Privacy

Nothing is uploaded until the user confirms. Do not put secrets in Project Settings.

## License

Proprietary — see [LICENSE](LICENSE). All rights reserved.

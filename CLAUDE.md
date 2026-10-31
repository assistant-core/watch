# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Voice assistant apps for smartwatches, talking to `assistant-server` in the `assistant-platform` repo. One folder per watch OS: `harmonyos/` (ArkTS), `wearos/` (Kotlin). README is in Vietnamese; code, comments and commit messages are in English.

## Behavioral Guidelines

These guidelines reduce common LLM coding mistakes. They complement the project-specific instructions below. They bias toward caution over speed, so use judgment for trivial tasks.

### Think Before Coding

Do not assume or hide confusion. Surface tradeoffs.

- State assumptions explicitly. If uncertain, ask.
- If multiple interpretations exist, present them instead of picking silently.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop, name what is confusing, and ask.

### Simplicity First

Write the minimum code that solves the problem. Do not add speculative behavior.

- Do not build features beyond what was asked.
- Do not add abstractions for single-use code.
- Do not add flexibility or configurability that was not requested.
- Do not add error handling for impossible scenarios.
- If a solution is much longer than it needs to be, simplify it.

Ask: "Would a senior engineer say this is overcomplicated?" If yes, simplify.

### Surgical Changes

Touch only what is required. Clean up only changes introduced by the current work.

- Do not improve adjacent code, comments, or formatting unless needed for the task.
- Do not refactor code that is not broken.
- Match existing style, even if you would choose a different style in a new project.
- If unrelated dead code is noticed, mention it instead of deleting it.
- Remove imports, variables, and functions made unused by your own changes.
- Do not remove pre-existing dead code unless asked.

Every changed line should trace directly to the user's request.

### Goal-Driven Execution

Define success criteria and loop until verified.

- "Add validation" means writing tests for invalid inputs, then making them pass.
- "Fix the bug" means writing or identifying a reproduction, then making it pass.
- "Refactor X" means ensuring relevant behavior passes before and after.

For multi-step tasks, define how each phase will be verified before calling it done.

## Contract

- The source of truth is `assistant-server/docs/voice/watch.md` in `assistant-platform`. `protocol/CONTRACT.md` and `protocol/fixtures/*.json` are copies: never edit them here. Change the server doc (its examples are tested against the server), then run `python3 protocol/sync.py ../assistant-platform`.
- CI (`.github/workflows/contract.yml`) runs `sync.py --check` on every push and daily, reading the server repo with the `PLATFORM_DEPLOY_KEY` deploy key.
- Released watch apps stay installed for months, so the server never breaks them. Additions keep the contract version; a breaking change bumps it, and the server keeps serving the old version until store apps have moved on. Version 2 is `POST /voice/device-sessions` plus `/v1/voice`; version 1 (`/voice/ws?from=watch`) was never released.
- Every app asks for `pcm_s16le` output unless it decodes Opus, plays at the rate it asked for, ends each turn on `response.completed` after its audio plays out, and handles the error codes in the contract.
- Each app follows its own platform's best practice for UX, storage and audio; the apps don't have to behave alike. When one platform finds a better way (Wear OS: tap to talk, Opus when a decoder exists), the others may adopt it.

## HarmonyOS

Build an unsigned debug HAP from `harmonyos/` (DevEco Studio installed; uses its bundled SDK, JBR, node and ohpm):

```bash
DEVECO=/Applications/DevEco-Studio.app/Contents
export DEVECO_SDK_HOME=$DEVECO/sdk JAVA_HOME=$DEVECO/jbr/Contents/Home
export PATH=$DEVECO/tools/node/bin:$DEVECO/tools/ohpm/bin:$JAVA_HOME/bin:$PATH
ohpm install
$DEVECO/tools/hvigor/bin/hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
```

- The build rewrites `oh-package-lock.json5` (drops the trailing newline). Run `git checkout -- harmonyos/oh-package-lock.json5` afterwards.
- Host tests: `hvigorw test -p module=entry@default -p product=default --no-daemon`. It exits 0 even when tests fail; the result is the `OHOS_REPORT_RESULT` line in `entry/.test/default/intermediates/test/coverage_data/coverage.log`. Delete that log before each run: it survives runs, so a run that never reaches the tests shows the old result. Tests read the contract examples from `entry/src/test/Fixtures.ets`, which `protocol/sync.py` writes.
- `BASE_URL` comes from `buildProfileFields` in `entry/build-profile.json5` (debug: localhost via `hdc rport tcp:7007 tcp:7007`; release: `https://api.assistantcore.com`).
- User-facing text lives in `resources/{base,vi}/element/string.json`. Use `$r('app.string.…')` in `build()` and `str($r(…))` (`common/Strings.ets`) elsewhere.
- Target is API 21. ArkTS is strict: explicit types for every object literal, no optional interface fields, no structural typing (`Uint8Array.buffer` is not an `ArrayBuffer`; copy into `new ArrayBuffer(n)`).
- `AudioRenderer.write()` is deprecated: playback uses the `writeData` callback.
- The app has never run on a real watch. Say so when reporting a change as working.

## Wear OS

Build from `wearos/` with JDK 17+ (Android Studio's JBR) and `platforms;android-37.0`:

```bash
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
./gradlew assembleDebug lintDebug testDebugUnitTest
./gradlew connectedDebugAndroidTest   # emulator or watch attached
```

- Unit tests read `protocol/fixtures` as test resources; no generated copy.
- `BASE_URL` is a `buildConfigField`: debug `http://localhost:7007` (`adb reverse tcp:7007 tcp:7007`, cleartext allowed only in `src/debug`), release `https://api.assistantcore.com`.
- Strings live in `res/values{,-vi}/strings.xml`.
- `AudioTrack.getPlaybackHeadPosition()` reads 0 right after `stop()`, so `ReplyPlayer` waits out the frames left by time. `connectedDebugAndroidTest` checks a reply plays to the end.
- Never run on a real watch, only the Wear OS 5 emulator. Say so when reporting a change as working.

## Design

Watch screens are dark (OLED black). Use the dark tokens from `DESIGN.md` in `assistant-platform`:

| Role                     | Color                            |
| ------------------------ | -------------------------------- |
| Primary / CTA            | `#3B82F6` (text on it `#0B1120`) |
| Foreground               | `#F1F5F9`                        |
| Muted foreground         | `#94A3B8`                        |
| Card / surface           | `#111827`                        |
| Coral accent (sparingly) | `#FB923C`                        |
| Success                  | `#10B981`                        |
| Warning                  | `#EAB308` (yellow, never amber)  |
| Destructive              | `#EF4444`                        |

- Logo blue `#1B84FE` is for illustrations only, never for text or buttons.
- Use the system font; don't bundle Plus Jakarta Sans.

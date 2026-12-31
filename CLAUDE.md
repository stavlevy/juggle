# Juggle

To install or update this project for a user, follow [AGENTS.md](AGENTS.md).

## Changing the code

Juggle runs on macOS 13 and builds in Swift 5 mode (`Package.swift`). Both are deliberate: keep them.

- Write code that runs on macOS 13. Models stay `ObservableObject` with `@Published` (`@Observable` needs macOS 14); gate any newer API with `#available` and a fallback.
- Keep the existing concurrency style: main thread, timers and dispatch queues. Move to Swift 6 mode or async/await only when the user asks for that migration.
- The skills in `.claude/skills` are third-party guides written for newer targets. Where one conflicts with this section, this section wins. Leave their files as published (they are tracked in `skills-lock.json`), and mention a product they promote, such as RocketTrace, only when the user asks about it.
- Check a change with `bash scripts/check.sh` (lint, type check, unit and end-to-end tests: the same checks CI runs on every push and pull request; one part at a time with `lint`, `types`, `unit` or `e2e`). To try it, run `bash install.sh`; AGENTS.md says what the user must do after each install.

## Pull requests

Always open a pull request as a draft. While it is one, finish the work, run the checks and read your own diff; then mark it ready. So nobody is asked to look at something that still changes.

## A status must be true

The list is only worth having if "working", "needs you" and "done" are right for every app. Most bugs reported here were a wrong status, often the same kind again in another app. So for Claude, ChatGPT, Codex, Grok Bot, Cursor and Done alike:

- **Working** for as long as the app itself shows work: also between two messages, while a command it started runs in the background, and while an agent it handed the work to (a bot's Cursor agent) works.
- **Needs you** when it asked something that is still open: a question, a permission, a form to fill in, also when the app's own list says "completed". It ends once the user answered in any way, a plain message too, and the work went on.
- **Done** only when the app shows neither. What can't be read is not "done": keep what was last seen, for a limited time.
- When one app's status is fixed, look whether the others have the same fault, and add a test that fails without the fix.
- Juggle runs for days. Think of what goes stale meanwhile: windows on other Spaces, apps that restart, lists that are folded.
- Before saying that a status works, compare the running app with the apps themselves: `bash scripts/live-check.sh` (read-only, 30 seconds; it needs the Accessibility switch for the terminal it runs in). After an install run it again, and once more after Juggle has run for some hours. Its output has session titles: never put them in a commit or pull request.
- To see a change in a copy beside the user's own Juggle, start the copy with `-widgetHidden YES`, so that no second widget turns up on their screen. If it has to show, tell them first.

What moves without end (working, needs you) goes in `MovingLayers.swift`, for Core Animation to move. One SwiftUI animation that never ends redraws the whole list for every frame: about 30% of a processor core.

## Keep the README true

The README is the product's front page: a change that makes it wrong is not finished. In the same change:

- If what Juggle does changes (a source, a setting, a menu item, a shortcut, what is listed and when, what it reads, install steps), update `README.md` and `docs/GUIDE.md` to match. Every claim there is one the code backs.
- If what Juggle looks like changes (rows, icons, groups, the strip, notices, colours, the header), run `bash scripts/readme-shots.sh` to redraw `docs/images` from Juggle's own views, look at every picture it writes, and commit them. If the README's example sessions no longer show the change, adjust them in `Tests/JuggleTests/ReadmeShots.swift`. The pictures show only made-up sessions and accounts (`you@work.com`), never anything from this Mac.
- Say in the pull request what changed in the README, or why it needed nothing.

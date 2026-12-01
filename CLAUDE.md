# CLAUDE.md

Rules for the project "Red Light, Green Light" (macOS widgets: power outages and air raid alerts).
Project description and build: [README.md](README.md). Tasks: [TODO.md](TODO.md). Changes: [CHANGELOG.md](CHANGELOG.md).

## Language

- The project is in English: code, comments, log messages, documentation, README, CHANGELOG, TODO, commit messages, branch names.
- Write all text in [ASD-STE100](https://www.asd-ste100.org/) Simplified Technical English:
  - Use approved words with one meaning. Use the same term for the same thing.
  - Short sentences: 20 words or less for procedures, 25 words or less for descriptions.
  - Active voice. Procedures use the imperative ("Run the tests."). One instruction in each sentence.
  - Use articles ("the", "a"). Do not use "-ing" forms where a different form is possible.
- Ukrainian is only for:
  - the chat with the user;
  - the Ukrainian localization of the app: `tr("uk", "en")` in OutageKit;
  - data in Ukrainian (API responses, location names, test fixtures).

## Git

### Branches
- `main` is the working version: it always builds and the tests pass.
- **Commit directly to `main`** for a small completed action: a fix in 1–2 files, texts, documentation, a small UI change.
- **Make a new branch** `feature/…` or `fix/…` (one branch = one TODO item) if one or more of these apply:
  - there was a plan with more than one step before the work;
  - the change does not fit in one session;
  - the change has a risk: the JSON format in the App Group or a settings migration; widget types and parameters (`SelectQueueIntent`, `SelectPlaceIntent`); the background loop and notifications;
  - the user wants to see the result first.

### Commits
- One completed action is one commit. On a branch: one commit for each completed plan step.
- Before a commit: run `swift test` in `Packages/OutageKit`. If `App/` or `Widget/` changed, also run `scripts/build.sh`. Code that does not build does not go into `main`.
- If the user can see the change, update CHANGELOG ("Unreleased") and TODO (`[x]`) in the same commit as the code.
- Message: `type: what changed`, then an empty line and why. Types: `feat`, `fix`, `design`, `docs`, `refactor`, `chore`.
- Do not add Claude as an author or co-author: no `Co-Authored-By` lines, no "Generated with Claude Code" lines in commits and pull requests.

### Merge and versions
- Merge a branch into `main` with `--no-ff` when all steps are complete, the tests and the build pass, and the user checked the result. Delete the branch after the merge.
- Release: give the "Unreleased" section a number and a date, increase `MARKETING_VERSION` in `project.yml`, add the tag `vX.Y.Z`.
- To undo a change, use only `git revert`. Do not rewrite the history of `main`. Do not force push to `main` (exception: the user asks for it).

### What Claude does without asking and what needs permission
- **Without asking:** make a branch for a large change; commit each completed action (after the tests / build pass); update CHANGELOG and TODO.
- **Only after the user says "yes":** merge a branch into `main`, push, add a version tag, delete branches.

### Never commit
`build/`, `.env`, the files that XcodeGen generates (`.xcodeproj`, `App/Info.plist`, `Widget/Info.plist`, `*.entitlements`), tokens, API keys.
- Private values (Apple Team ID, bundle ID prefix, Figma file key) are only in `.env`. `.env.example` shows the keys without values. If you add a new private value, add it to `.env` and `.env.example`.
- The alerts.in.ua token is only in the macOS Keychain of the user (`TokenStore`). It is never in files, UserDefaults, logs, URLs or the widget.

## Code notes
- Do not rename `SelectQueueIntent`, `SelectPlaceIntent` and their `place` parameter. A rename breaks the widgets that are already on the desktop.
- After you install a new build, the widget can show a skeleton (chronod caches the bundle version). `scripts/build.sh --install` restarts `chronod`.
- User-visible texts: `tr("uk", "en")`. Time: `Kyiv.timeString` (it uses the 12 / 24-hour setting).
- The designs are in Figma (file key: `FIGMA_FILE_KEY` in `.env`, page "Outage widget v2"). Do not change the user designs unless the user asks.

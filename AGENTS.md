# Repository Guidelines

## Project Structure

Snowy Evening is a Godot game with a Cloudflare co-op backend and a download site. `project.godot` starts at `scenes/startup.tscn`. Gameplay scenes live in `scenes/`, GDScript and shaders in `scripts/`, and models, audio, and game data in `assets/`. The co-op Worker and Durable Object code lives in `server/src/`, with tests in `server/test/`. The static download site lives in `site/` and is published to GitHub Pages.

## Session Start

Before starting work in a new session, check `git status`. If there are uncommitted changes, including untracked files, save them in a local commit on the `tmp` branch before making any edits. Create `tmp` if it does not exist and preserve its existing history if it does.

## Build and Run

Use Godot 4.7.2 with the Mobile renderer. Run these commands from the project root.

- When the user includes `$` in a command as a launch marker, run `godot --path .` from the project root.
- `godot --headless --path . --import` imports assets and generates Godot metadata.
- Run `sh tools/build.sh` only when the user requests a release build. It rebuilds the macOS and Windows releases, verifies the macOS bundle signature, and refreshes both ZIP archives in `build/upload/`.
- Run `npm ci` in `server/` to install dependencies. There, `npm run dev` starts the local Worker and `npm run typecheck` checks TypeScript.
- `python3 -m http.server -d site` previews the download site. A push to `main` runs `.github/workflows/release.yml`: it builds both platforms, publishes the archives as a new GitHub release, and deploys `site/` to Pages with a generated `builds.json`.

## Coding Style

Use tabs and `snake_case` for GDScript files, functions, and variables. Use PascalCase for named classes. Follow existing TypeScript indentation and naming in the file you edit. Commit Godot-generated `.uid` files alongside new scripts. Include new runtime JSON read through `FileAccess` in both export presets.

## Testing

After importing, run `godot --headless --path . --quit-after 120 scenes/main.tscn` and check for script and parse errors. Play through the changed interaction in the game.

In `server/`, `npm test` runs the Node Durak tests in `test/durak.test.mjs`. For protocol changes, update `server/README.md` and `test/smoke.mjs`. Start the Worker with `npm run dev -- --port 8799` and run `npm run smoke -- http://127.0.0.1:8799` in another terminal.

## Commits and Pull Requests

Use short, imperative subjects with the prefixes seen in history, such as `feat:`, `perf:`, and `chore:`. Summarize the change and verification in the PR, link related issues when available, and attach screenshots or a clip for visible gameplay changes.

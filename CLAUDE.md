# Cadence

Loaded into every session. Keep it to rules and environment facts that change what you do
next; a change that makes a line here wrong fixes it in the same commit. Design reasons live
in code comments at the code they explain, not in separate docs.

## Docs
- `docs/` holds only `prompts.md` and `industry-keywords.md`, both maintained on request.
  Don't add status, progress, verification or architecture files: report those in the reply.
- `docs/ai-coding-interview-playbook.md` and `MiniApp练手.md` are the user's reference
  files. Don't edit them.

## Build and test
- `swift build` / `swift test` on the host fail ("invalid manifest format"). Run tests with
  `xcodebuild test -scheme CadenceKit-Package -destination 'platform=iOS Simulator,id=<udid>'`
  from `Packages/CadenceKit`.
- The Bash sandbox blocks the CoreAudio HAL: audio tests and simulator launches need the
  sandbox off.
- `xcodebuild build` does not install: `xcrun simctl install` before launching
  (`seanxie.Cadence`). Simulator tap coordinates are points (pixels / 3).
- The bundled audio (~1 GB of WAV) is not in git: it lives in `Cadence/Resources/Audio/`.

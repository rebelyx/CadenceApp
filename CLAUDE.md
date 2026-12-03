# Cadence

Loaded into every session. Keep it to rules and environment facts that change what you do
next; a change that makes a line here wrong fixes it in the same commit. Design reasons live
in code comments at the code they explain, not in separate docs.

## Docs
- `docs/` holds only `prompts.md` and `industry-keywords.md`, both maintained on request.
  Don't add status, progress, verification or architecture files: report those in the reply.
- `README.md` is for outside reviewers (why the project exists, what is mocked, where to
  give input). A change that makes a claim in it wrong (a feature, a file name, a known gap)
  updates it in the same commit.

## Build and test
- `swift build` / `swift test` on the host fail ("invalid manifest format"). Run tests with
  `xcodebuild test -scheme CadenceKit-Package -destination 'platform=iOS Simulator,id=<udid>'`
  from `Packages/CadenceKit`.
- The Bash sandbox blocks the CoreAudio HAL: audio tests and simulator launches need the
  sandbox off.
- `xcodebuild build` does not install: `xcrun simctl install` before launching
  (`seanxie.Cadence`). Simulator tap coordinates are points (pixels / 3).
- Bundled audio is committed as mono 22.05 kHz 16-bit PCM WAV (~250 MB total, largest ~29 MB,
  under GitHub's 100 MB file limit). It must stay linear PCM WAV: the streaming engine slices
  PCM frames by byte range, so a compressed format would break it.

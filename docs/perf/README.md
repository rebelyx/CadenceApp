# Track 5 — Instruments: one leak, one jank

Environment: iPhone 17 Pro simulator (iOS 26.2), Debug build, `xcrun xctrace` (Xcode 26) driving
the Allocations and Time Profiler templates. Same scripted scroll in every run (6 swipes in the
Library list, 3 up / 3 down). The raw `.trace` recordings were deleted (about 220 MB); the commands under Reproduce regenerate them.

## What Instruments could and couldn't do here
- Allocations: works on the simulator.
- Time Profiler: works on the simulator.
- Leaks template: fails on the simulator ("failed to create a VMUTaskMemoryScanner"); `leaks` CLI
  can't attach to the process either. The leak was therefore located with Allocations
  (persistent-instance count per class), not the Leaks cycle graph.
- Animation Hitches: "not supported on this platform" on the simulator. Needs a real device.

## 1. Leak — a `Task` that keeps `self` alive
Injected on purpose (per the track): `RowLoadWatcher`, a small object owned by each list row via
`@State`, started a loop `Task` in `init` that captured `self` strongly and never ended.

```swift
init() {
    Task {                       // strong self, no cancellation, loop never ends
        while true { try? await Task.sleep(for: .seconds(1)); ticks += 1 }
    }
}
```

- Found: Allocations → filter by class → `RowLoadWatcher` instances stayed live while the list
  only has 17 rows. Row views are recreated as the list scrolls, and each old watcher was kept
  alive by its own Task.
- Fix: store the Task, capture `[weak self]`, exit when `self` is gone, cancel in `isolated deinit`.
- Before / after (same scroll script): live `RowLoadWatcher` instances **124 → 26**, and the count
  no longer grows with scrolling. Total live heap barely moved (~52.5 MB → ~52.2 MB; images and
  audio dominate), so the damage is unbounded instances plus never-ending Tasks, not peak memory.
  Don't quote a "peak memory dropped X%" figure for this one.
- Later removed (2026-11-28): the watcher existed only for this exercise. Even fixed, it ran a
  once-a-second Task per row whose count nobody read, so it was deleted. The fixed version is in
  git history (`git log -S RowLoadWatcher`). The 26 that stayed live after the fix are the other
  lesson: a `@State` default value is evaluated on every view init, and only the first result is kept.
- Not a hit: first attempt put a strong-`self` `sink` in `ReelsCollectionViewController`.
  Allocations showed that the VC is created once and never torn down on tab switches, so that
  spot can't leak in practice. Reverted.

## 2. Jank — blocking work in `body`
Injected on purpose: a blurred "glow" behind each cover, computed synchronously inside `body` on
the main thread with a new `CIContext()` on every call.

- Found: Time Profiler, main thread, same scroll: stacks containing `glowImage` = **176 ms**
  (`CIContext` creation 121 ms, `createCGImage` 80 ms).
- Fix: one shared `CIContext` (`GlowRenderer`), and the blur runs in a detached task from the
  row's existing `.task(id:)`, result stored in `@State`.
- After: the same stacks on the main thread = **0 ms** (all three symbols).
- Whole-trace main-thread CPU was 2776 → 2655 ms, but that includes app launch and is dominated by
  it; the symbol-level number above is the meaningful one.
- No frame-rate / hitch numbers: Animation Hitches doesn't run on the simulator. A device run is
  still open (see PROGRESS.md).

## Reproduce
```bash
xcrun xctrace record --template "Time Profiler" --device <udid> --time-limit 40s \
  --output cpu.trace --launch -- seanxie.Cadence
xcrun xctrace export --input cpu.trace \
  --xpath '/trace-toc/run[1]/data/table[@schema="time-profile"]' > tp.xml
python3 analyze_time_profile.py tp.xml glowImage CIContext
```
Allocations: same, `--template Allocations`, then export the "Allocations List" detail with
`--xpath '/trace-toc/run[1]/tracks/track[@name="Allocations"]/details/detail[@name="Allocations List"]'`
and count rows whose category is `FeatureLibrary.RowLoadWatcher`.

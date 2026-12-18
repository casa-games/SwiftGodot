# Cached resource defaults during SwiftGodot shutdown

Local review draft for [#828](https://github.com/migueldeicaza/SwiftGodot/pull/828).
No upstream submission or change to the running product. Results refer to
the exact revisions below. Recheck if the maintainer changes either branch.

## What failed

ReddishBearGames' [#811 fixture](https://github.com/migueldeicaza/SwiftGodot/commit/82d7edc1a321295167fbb1e1ef43b895d68a78b7)
registers a resource and then a node whose exported default holds one of
those resources. Its manual shutdown hook deliberately leaves both registered.
The upstream runner checks for a native warning proving that the editor
cached the default. It tolerates one remaining instance on editor exit.
The independent live extension unload test allows zero.

Two rounds in opposite order on arm64 macOS 27.3, Apple Swift 6.4.4, Debug,
official Godot 4.8 stable `6b1d9928d`. The comparison reused four previously
built runtime binaries. All runs copied the same three fixture dylibs, used
fresh project and profile directories, and launched new Godot processes.

| Runtime | Defaults passing | Errors per editor run | Exit instances | Unload passing |
| --- | ---: | ---: | ---: | ---: |
| 4.8 at `3a4b608` | 2/2 | 0 | 1 | 2/2 |
| 4.8 with [#831](https://github.com/migueldeicaza/SwiftGodot/pull/831) at `7f105a7` | 2/2 | 0 | 1 | 2/2 |
| #828 at `4ff1ff5` merged into 4.8 (test merge `be48e1a`) | 0/2 | 3 | 0 | 2/2 |
| Same merge with #831 | 0/2 | 3 | 0 | 2/2 |

All 16 Godot processes exited zero. The upstream runner correctly rejected
the four editor runs with errors. Each logged two missing
`LifecycleDefaultResource` class lookups and one null `mb` method bind.
This isolates a Debug diagnostic from #831's method callback cleanup.

## Reproduce with public sources

Use macOS, Git supporting `merge-tree --write-tree --merge-base`, Python
3.15, and the Swift and Godot versions above. Run in this Casa checkout
with `GODOT_BIN` set to the official executable's absolute path. If the
three commits are missing locally, fetch the upstream 4.8 history and
`refs/pull/828/head` and `refs/pull/831/head` from
[SwiftGodot](https://github.com/migueldeicaza/SwiftGodot) first. Use the
pinned hashes even if the pull request tips move. This reconstructs the
integration trees without checking out a branch or relying on GitHub's
transient merge ref.

```bash
set -euo pipefail
base=3a4b608044504c86edf1e9d54441cbcd0f883d49
followup=7f105a77c094f8fadcf932cf606498e6aca14ec7
automatic=$(git merge-tree --write-tree "$base" 4ff1ff5e16ee932fb48efd8de0c003909db1fb37)
test "$automatic" = f99f7fd2a45692de66e8766e9ec51306bcdb839f
combined=$(git merge-tree --write-tree --merge-base="$base" "$automatic" "$followup")
test "$combined" = f48d79a9545dfca6b73888f2b497268d8d103fac
work=$(mktemp -d)
echo "$work"
for arm in base followup automatic combined; do
    src="$work/$arm/SwiftGodot"
    mkdir -p "$src"
    git archive "${!arm}" | tar -xf - -C "$src"
    cp scripts/review/lifecycle.resolved "$src/Tests/RuntimeLifecycle/Package.resolved"
    swift build --package-path "$src/Tests/RuntimeLifecycle" --scratch-path "$src/.build" \
        --force-resolved-versions -j 4
    swift build --package-path "$src/Tests/RuntimeLifecycle" --scratch-path "$src/.build" \
        --show-bin-path > "$work/$arm/bin"
done
python3.15 -IB -m unittest discover -s scripts/review -p test_cached_defaults.py
python3.15 -IB scripts/review/cached_defaults.py --godot "$GODOT_BIN" \
    --base "$(cat "$work/base/bin")" --followup "$(cat "$work/followup/bin")" \
    --automatic "$(cat "$work/automatic/bin")" --combined "$(cat "$work/combined/bin")" \
    --output-dir "$work/evidence"
```

The [comparator](../../scripts/review/cached_defaults.py) runs the pinned
upstream checker and rechecks its status, markers, errors and leak counts.
It writes per-arm logs plus `comparison.json` containing SHA-256 digests.
It returns 1 if any scenario fails, including this reproduction, and 2
for setup errors. A regression is never turned into a passing release gate.
The lock pins SwiftSyntax 603.0.2 and ArgumentParser 1.8.2 for these
historical builds only.

## Why the order matters

For a separate diagnostic, apply the [logging patch](../../scripts/review/trace-828.patch)
to the temporary automatic source tree only, rebuild that arm and rerun
with a new output directory. Use `git -C "$work/automatic/SwiftGodot" apply
"$PWD/scripts/review/trace-828.patch"` from this checkout. Keep raw handle
addresses local. The same cached handle appears at these stages.

1. The scene hook completes and the pre-removal queue drains.
2. Removing `LifecycleDefaultNode` enqueues a release of `LifecycleDefaultResource`.
   [Godot erases the node's cached values on removal](https://github.com/godotengine/godot/blob/6b1d9928daae3867beddb1110a99468b4b09cf34/core/object/class_db.cpp#L2024-L2036).
3. The reverse registration loop removes `LifecycleDefaultResource`.
4. Before the servers drain completes, the Debug
   [reference-count check](https://github.com/migueldeicaza/SwiftGodot/commit/540a5f5fee8e30c434a0423d1e3e4d566763a864)
   by Miguel de Icaza queries the handle. The class lookups fail, the name
   falls back to `Object`, and binding `get_reference_count` fails.

Three additional launches per diagnostic used the same extension binaries
and a separately rebuilt Debug runtime. Trace-only failed 3/3. In a scratch
copy, calling `releasePendingObjects()` immediately after each
`unregisterClass(named: registered.name)` during shutdown only passed 3/3.
Independently skipping only the Debug `currentRefCount` conditional in the
drain passed 3/3. All nine unload checks passed. Neither experiment proves
general teardown safety. Disabling the diagnostic hides an ordering problem.
The first experiment still needs tests for cascading releases, opposite
dependency order, reentrant callbacks and live unload with multiple libraries.
Keep a separate late-shutdown fixture to preserve #811's original coverage.
See Miguel's [unload discussion](https://github.com/migueldeicaza/SwiftGodot/pull/811#discussion_r4342663664)
and [cascade review](https://github.com/migueldeicaza/SwiftGodot/pull/824#discussion_r4813565034).

## Suggested reply for review

> Thanks for the lifecycle fixtures in #811. I reran them with the same
> three extension binaries on official Godot 4.8 stable, macOS arm64, Debug.
> In two fresh editor profiles per build, defaults passed on 3a4b608 with
> and without #831. Both builds with #828 at 4ff1ff5 merged into that base
> exited zero but failed the runner with two missing LifecycleDefaultResource
> lookups and a null method bind. All eight unload runs passed.
>
> In a separate trace, removing LifecycleDefaultNode enqueues the cached
> resource after the scene drain. Its class disappears before the Debug
> reference-count check runs. Draining between removals during shutdown
> avoided this particular error in three runs. I'd like to preserve the
> original late-default check too. Would a separate automatic-removal case
> help here? I used Codex to assist with the reproduction and analysis.

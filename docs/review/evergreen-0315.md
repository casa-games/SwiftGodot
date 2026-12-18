# SwiftGodot upgrade for 0.31.5

The [engine pin](../../Dependencies/godot.json) selects the single-precision
4.9 development editor at `a34b59005`. The baseline was SwiftGodot `e0a9c58`
with Godot 4.8 stable `6b1d9928d`. Both editors exported their own GDExtension
API, native interface and C header on Apple silicon.

| Check | 4.8 stable | 4.9 development |
| --- | ---: | ---: |
| Generated class files | 1,069 | 1,069 |
| Supported class method binds | 17,157 | 17,210 |
| Supported virtual callbacks | 1,402 | 1,414 |
| Reviewed pointer exclusions | 48 | 48 |
| Required native imports | 88 | 88 |
| Optional native imports | 7 | 7 |

The export added 53 methods, seven properties, one signal, one enum and five
enum values. No named declarations changed or disappeared. Twelve of the
added methods are virtual. The JSON also changed singleton order and version
metadata. The native interface and C header were byte-identical. These counts
describe the Godot surface. Use the Swift API digester separately to check the
compiled modules for potential source breaks.

SwiftPM derives the full class list from the export. The independent generator
check counted each class once across the split modules and verified each
supported method's binding hash and call. For virtuals it also verified the
dispatch hash and proxy. The engine test
[`testCharacterEffectSizingAndShadow`](../../Tests/SwiftGodotTestExtension/EngineTests.swift)
round-trips four new `CharFXTransform` properties through the native engine.

## Source compatibility

Apple Swift 6.4.4's API digester found no diagnostics in SwiftGodotRuntime.
It flagged one addition in SwiftGodot. Code that switches exhaustively on
`DisplayServer.WindowEvent` must also handle `.hingeStatusChanged` (raw value
10). A Swift 6 type-check against the rebuilt Debug module rejected the
ten-case switch from 4.8 and accepted the same code with the new case.
Review that case in each consumer. The engine also exposes a new
`DisplayServer.ScreenHingeStatus` enum.

The default digester check fails on any diagnostic. For this specific
transition only, pass the [exact reviewed list](evergreen-0315.json) to the
comparison. Two controls confirmed failure for a missing reviewed diagnostic
and for an extra simulated removal in SwiftGodotRuntime.

```sh
scripts/check-swift-api --compare .build/public-api-before \
    --reviewed docs/review/evergreen-0315.json
```

## Invalid container diagnostics

The same intentional type mismatches produced 14 conversion messages in the
4.9 engine. The older engine emitted 27 messages for those cases, including
secondary null-parameter and array-index errors. After checking the array
assignment, array insertion, dictionary set and merge calls, we replaced
the old [diagnostic limits](../../Tests/engine-diagnostics.json). All other
limits stayed unchanged. The runner rejects unknown messages or any count
above its reviewed limit.

## Repeat the comparison

Follow the [generator guide](../../Generator/README.md) before updating the
engine revision. Save the compiled Swift baseline first. After refreshing,
review the engine report, run the Swift comparison and exercise both consumers.
Build all libraries together. A clean source API comparison cannot validate
runtime behavior or establish binary compatibility.

On the baseline, the API check took 0.6 seconds, the generated coverage check
3.9 seconds and the full `make verify JOBS=2` run 201 seconds. These were
single wall-clock measurements with warm Swift build products while the
development editor compiled. Treat them as local planning estimates.

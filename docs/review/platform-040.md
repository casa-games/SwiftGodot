# Apple stack v0.3.0 to v0.4.0

The [v0.3.0 generator](https://github.com/casa-games/SwiftGodot/tree/v0.3.0)
used Godot `ffaa47f29`. The [new editor](../../Dependencies/godot.json)
uses `d8d03b3da` on Godot upstream `bcce1d90c`. There are 21 additions in
the exported engine API, no changes to existing declarations and no removals.
The C header and GDExtension interface checksums stayed the same.

## Swift source compatibility

The Swift 6.4.4 API digester reports two new cases in
`OpenXRSpatialComponentPlaneSemanticLabelList.PlaneSemanticLabel`.
Consumers that switch exhaustively on this enum need to handle `.door`
and `.window`. No such switches were found in the host, samples or game.
There are no diagnostics for SwiftGodotRuntime.

Use [these exact two diagnostics](platform-040.json) only for this transition.
Save the prior Swift API with `scripts/check-swift-api --save` in the built
v0.3.0 checkout. Pass its absolute directory as `SWIFTGODOT_API_BASELINE`
and the absolute JSON path as `SWIFTGODOT_API_REVIEW` for this comparison.
The comparison rejects extra or missing diagnostics. Future comparisons
against v0.4.0 start with an empty review.

## Typed dictionaries

The new OpenXR snapshot method is the first ordinary method in this
editor export to return `typeddictionary::int;Array`. The generator
previously requested an object handle on a Swift value. Godot’s
[ptrcall encoder](https://github.com/godotengine/godot/blob/bcce1d90c2dba81ac578dc3732cf06150767f03b/core/variant/method_ptrcall.h#L413-L420)
assigns native Dictionary storage. The Swift wrapper takes ownership of
that result exactly once. A Swift virtual callback returning a dictionary
instead hands Godot a copy so Swift can keep using its own dictionary.

The generator coverage test checks the real declaration when present
and synthesizes both directions for builds without OpenXR. These are
binding and ownership checks. They exercise no headset hardware.

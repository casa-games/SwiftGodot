"""Validate probe-only signal timing records. Never use latency to judge correctness."""
from math import ceil


def _stamp(fields):
    frame, phase, thread, ticks = fields
    if phase not in {"startup", "beforeMarker", "afterMarker"}:
        raise ValueError("unknown process_frame phase")
    if min(int(frame), int(thread), int(ticks)) < 0:
        raise ValueError("negative sample")
    return dict(frame=int(frame), phase=phase, thread=int(thread), uptimeNs=int(ticks))


def parse_delivery(line, mode, expected):
    parts = line.split()
    if len(parts) != 16 or parts[0] != "DELIVERY":
        raise ValueError("invalid delivery record")
    attempt, calls, workers = map(int, parts[1:4])
    if (attempt, calls) != (expected, expected):
        raise ValueError("missing, repeated or unordered delivery")
    if workers != (24 if mode != "idle" and attempt % 5 == 0 else 0):
        raise ValueError("unexpected worker count")
    start, callback, resume = (_stamp(parts[i:i + 4]) for i in (4, 8, 12))
    if not start["thread"] == callback["thread"] == resume["thread"]:
        raise ValueError("delivery changed threads")
    if start["phase"] != callback["phase"] or not start["frame"] == callback["frame"] <= resume["frame"]:
        raise ValueError("immediate delivery crossed a phase or frame order changed")
    if not start["uptimeNs"] <= callback["uptimeNs"] <= resume["uptimeNs"]:
        raise ValueError("event times out of order")
    return dict(attempt=attempt, workers=workers, emission=start, immediate=callback, resumption=resume,
                immediateDelayNs=callback["uptimeNs"] - start["uptimeNs"],
                asyncDelayNs=resume["uptimeNs"] - start["uptimeNs"],
                asyncDelayFrames=resume["frame"] - start["frame"])


def summarize(samples):
    if not samples:
        return {"pairs": 0}
    summary = dict(pairs=len(samples), laterFrame=sum(s["asyncDelayFrames"] > 0 for s in samples),
                   asyncOver5ms=sum(s["asyncDelayNs"] > 5_000_000 for s in samples))
    for key in ("immediateDelayNs", "asyncDelayNs"):
        values = sorted(s[key] for s in samples)
        summary[key] = {f"p{p}": values[ceil(len(values) * p / 100) - 1] for p in (50, 95, 100)}
    return summary

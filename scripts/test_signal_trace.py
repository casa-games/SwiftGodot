import unittest

from signal_trace import parse_delivery, summarize


class TraceTests(unittest.TestCase):
    line = "DELIVERY 5 5 24 7 beforeMarker 2 1000 7 beforeMarker 2 1100 8 afterMarker 2 5001001"

    def test_late_events_are_measurements(self):
        sample = parse_delivery(self.line, "block", 5)
        self.assertEqual(sample["immediateDelayNs"], 100)
        self.assertEqual(sample["asyncDelayNs"], 5_000_001)
        self.assertEqual(sample["asyncDelayFrames"], 1)
        self.assertEqual(summarize([sample])["asyncOver5ms"], 1)
        self.assertEqual(summarize([]), {"pairs": 0})

    def test_five_ms_is_a_reference_and_distinct_from_frames(self):
        sample = parse_delivery(self.line.replace("5001001", "5001000"), "suspend", 5)
        self.assertEqual(summarize([sample])["asyncOver5ms"], 0)
        self.assertEqual(summarize([sample])["laterFrame"], 1)

    def test_invalid_samples_fail_closed(self):
        for before, after in (("5 5", "4 5"), ("5 5", "5 6"), ("24", "0"), ("1100", "900"),
                              ("afterMarker", "invalid"), ("8 afterMarker", "6 afterMarker"),
                              ("2 1100", "3 1100"), ("7 beforeMarker 2 1100", "7 afterMarker 2 1100"),
                              ("5001001", "")):
            with self.subTest(after=after), self.assertRaises(ValueError):
                parse_delivery(self.line.replace(before, after), "block", 5)

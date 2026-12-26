import sys
import unittest

from smoke_test import closes_without_report, problems, run

WINDOW = """
import os, sys, time
folder = sys.argv[sys.argv.index("--crash-dir") + 1]
open(os.path.join(folder, "waiting.state"), "w").close()
while {condition}:
    time.sleep(0.1)
"""


class SmokeTest(unittest.TestCase):
    def test_a_window_that_stays_open_passes(self):
        output, stayed_open = run([sys.executable, "-c", "import time; print('ready', flush=True); time.sleep(60)"], 2)
        self.assertEqual(problems(output, stayed_open), [])
        self.assertIn("ready", output)

    def test_a_window_that_closes_fails(self):
        output, stayed_open = run([sys.executable, "-c", "pass"], 30)
        self.assertEqual(problems(output, stayed_open), ["it closed by itself"])

    def test_an_engine_error_fails(self):
        self.assertEqual(
            problems("Blazium Engine\nERROR: Cannot get class 'FastNoiseLite'.\n   at: x\nWARNING: ok\n", True),
            ["ERROR: Cannot get class 'FastNoiseLite'."],
        )

    def test_the_window_ends_with_its_report(self):
        waiting = "os.path.exists(os.path.join(folder, 'waiting.dmp'))"
        for condition, closes in ((waiting, True), ("True", False), ("False", False)):
            window = [sys.executable, "-c", WINDOW.format(condition=condition)]
            self.assertEqual(closes_without_report(window, 3), closes, condition)


if __name__ == "__main__":
    unittest.main()

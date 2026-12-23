import sys
import unittest

from smoke_test import problems, run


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


if __name__ == "__main__":
    unittest.main()

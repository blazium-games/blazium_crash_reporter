"""Start an exported crash reporter and fail if its window does not stay open.

The tests run in the full editor, so they cannot see a class that is missing from
the small engine build players get. That build closed at once for that reason.
"""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import time

SECONDS = 8


def problems(output: str, stayed_open: bool) -> list[str]:
    found = [] if stayed_open else ["it closed by itself"]
    for line in output.splitlines():
        text = line.strip()
        if text.startswith(("ERROR:", "SCRIPT ERROR:", "USER ERROR:")):
            found.append(text)
    return found


def run(command: list[str], seconds: float = SECONDS) -> tuple[str, bool]:
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        log_path = os.path.join(tmp, "output.txt")
        with open(log_path, "wb") as log:
            process = subprocess.Popen(command + ["--headless", "--crash-dir", tmp], stdout=log, stderr=subprocess.STDOUT)
            try:
                process.wait(seconds)
                stayed_open = False
            except subprocess.TimeoutExpired:
                stayed_open = True
                process.kill()
                process.wait()
        with open(log_path, encoding="utf-8", errors="replace") as log:
            return log.read(), stayed_open


def closes_without_report(command: list[str], seconds: float = 30) -> bool:
    """The app deletes a waiting report that may not be sent. The window must then end."""
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        files = [os.path.join(tmp, "waiting" + ext) for ext in (".dmp", ".json", ".state")]
        for path in files[:2]:
            with open(path, "w", encoding="utf-8") as file:
                file.write("{}")
        process = subprocess.Popen(command + ["--headless", "--crash-dir", tmp, "--app-id", "smoke-test"])
        try:
            # The window writes the state once it has listed the report.
            end = time.monotonic() + seconds
            while not os.path.exists(files[2]) and process.poll() is None and time.monotonic() < end:
                time.sleep(0.2)
            if not os.path.exists(files[2]) or process.poll() is not None:
                return False
            time.sleep(3)
            if process.poll() is not None:
                return False
            for path in files:
                os.remove(path)
            return process.wait(seconds) == 0
        except subprocess.TimeoutExpired:
            return False
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: smoke_test.py <crash_reporter> [args]", file=sys.stderr)
        return 2
    command = [os.path.abspath(sys.argv[1])] + sys.argv[2:]
    output, stayed_open = run(command)
    print(output)
    found = problems(output, stayed_open)
    if not closes_without_report(command):
        found.append("it did not close when its waiting report was deleted")
    for item in found:
        print(f"smoke test: {item}", file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())

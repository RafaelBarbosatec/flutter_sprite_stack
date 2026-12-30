#!/usr/bin/env python3
"""Serve the compiled smoke app and wait for its browser GPU checks."""
import os
import queue
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def main():
    directory = Path(sys.argv[1] if len(sys.argv) > 1 else "build/web")
    if not (directory / "index.html").is_file():
        raise SystemExit(f"Build the web smoke app first: {directory}")
    chrome = (
        os.environ.get("CHROME_EXECUTABLE")
        or shutil.which("google-chrome")
        or shutil.which("chromium")
    )
    if not chrome:
        raise SystemExit("Set CHROME_EXECUTABLE to a Chromium-based browser.")

    handler = partial(SimpleHTTPRequestHandler, directory=directory)
    with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        with tempfile.TemporaryDirectory() as profile:
            browser = subprocess.Popen(
                [
                    chrome,
                    "--headless",
                    "--no-sandbox",
                    "--disable-dev-shm-usage",
                    "--use-angle=swiftshader",
                    "--enable-unsafe-swiftshader",
                    "--enable-logging=stderr",
                    f"--user-data-dir={profile}",
                    f"http://127.0.0.1:{server.server_port}/",
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.PIPE,
                text=True,
            )
            messages = queue.Queue()

            def read_logs():
                for line in browser.stderr:
                    messages.put(line)
                messages.put(None)

            threading.Thread(target=read_logs, daemon=True).start()
            try:
                deadline = time.monotonic() + 60
                while time.monotonic() < deadline:
                    try:
                        message = messages.get(timeout=1)
                    except queue.Empty:
                        continue
                    if message is None:
                        raise SystemExit("Chrome exited before the GPU checks completed.")
                    print(message, end="", flush=True)
                    if "GPU_SMOKE_FAILED" in message:
                        raise SystemExit("Browser GPU checks failed.")
                    if "GPU_SMOKE_OK" in message:
                        return
                raise SystemExit("Timed out waiting for browser GPU checks.")
            finally:
                browser.terminate()
                try:
                    browser.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    browser.kill()
                    browser.wait()
                server.shutdown()


if __name__ == "__main__":
    main()

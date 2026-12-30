#!/usr/bin/env python3
"""Serve the compiled smoke app and wait for its browser GPU checks."""
import argparse
import os
import queue
import shutil
import subprocess
import tempfile
import threading
import time
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class ProbeHandler(SimpleHTTPRequestHandler):
    """Identify the renderer in the same Chrome profile before starting Flutter."""

    def do_GET(self):
        if self.path != "/probe":
            return super().do_GET()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(b"""<script>
          const gl = document.createElement('canvas').getContext('webgl2');
          const info = gl && gl.getExtension('WEBGL_debug_renderer_info');
          console.log('GPU_RENDERER=' + (info ?
            gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : 'unknown'));
          location.replace('/');
        </script>""")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", nargs="?", type=Path, default=Path("build/web"))
    parser.add_argument("--hardware", metavar="GPU_NAME",
                        help="Run desktop Chrome and require this WebGL2 renderer substring")
    args = parser.parse_args()
    directory = args.directory
    if not (directory / "index.html").is_file():
        raise SystemExit(f"Build the web smoke app first: {directory}")
    chrome = (
        os.environ.get("CHROME_EXECUTABLE")
        or shutil.which("google-chrome")
        or shutil.which("chromium")
    )
    if not chrome:
        raise SystemExit("Set CHROME_EXECUTABLE to a Chromium-based browser.")

    handler = partial(ProbeHandler, directory=directory)
    path = "probe" if args.hardware else ""
    flags = [] if args.hardware else [
        "--headless", "--no-sandbox", "--disable-dev-shm-usage",
        "--use-angle=swiftshader", "--enable-unsafe-swiftshader",
    ]
    verified = not args.hardware
    with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        with tempfile.TemporaryDirectory() as profile:
            browser = subprocess.Popen(
                [
                    chrome,
                    *flags,
                    "--no-first-run",
                    "--no-default-browser-check",
                    "--enable-logging=stderr",
                    f"--user-data-dir={profile}",
                    f"http://127.0.0.1:{server.server_port}/{path}",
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
                    if args.hardware and "GPU_RENDERER=" in message:
                        name = message.split("GPU_RENDERER=", 1)[1].split('"')[0].lower()
                        software = ("swiftshader", "llvmpipe", "softpipe", "software", "unknown")
                        if args.hardware.lower() not in name or any(x in name for x in software):
                            raise SystemExit(f"Unexpected WebGL2 renderer: {name}")
                        verified = True
                    if "GPU_SMOKE_FAILED" in message:
                        raise SystemExit("Browser GPU checks failed.")
                    if "GPU_SMOKE_OK" in message:
                        if not verified:
                            raise SystemExit("Missing WebGL2 renderer evidence.")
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

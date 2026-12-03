"""Start the packaged node with temporary data and check a mined block."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.request import urlopen


def main():
    executable = Path(sys.argv[1]).absolute()
    with tempfile.TemporaryDirectory() as data:
        with subprocess.Popen(
            [str(executable), "--data", data, "--port", "0", "--mine", "1"],
            stdout=subprocess.PIPE, text=True,
        ) as process:
            try:
                line = process.stdout.readline()
                match = re.search(r"'127\.0\.0\.1', (\d+)\)", line)
                if not match:
                    raise RuntimeError(f"Node failed to announce its address: {line!r}")
                with urlopen(f"http://127.0.0.1:{match[1]}/info", timeout=10) as response:
                    info = json.load(response)
                if info["network"] != "aegis-lab-1" or info["height"] != 1:
                    raise RuntimeError("Unexpected ledger from packaged node")
                print("Verified archive node and mined block")
            finally:
                # PyInstaller one-file builds supervise a separate application process.
                if os.name == "nt" and process.poll() is None:
                    subprocess.run(
                        ["taskkill", "/PID", str(process.pid), "/T", "/F"],
                        check=True, stdout=subprocess.DEVNULL,
                    )
                elif process.poll() is None:
                    process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()


if __name__ == "__main__":
    main()

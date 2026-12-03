"""Run from any directory with an already booted iOS Simulator."""
import argparse
import base64
from contextlib import ExitStack
from cookie_tls_fixture import certificates, relay, simulator
import gzip
import json
import os
import re
from pathlib import Path
import secrets
import shutil
import subprocess
import sys
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument("device", help="booted iOS Simulator ID")
login_mode = parser.add_mutually_exclusive_group()
login_mode.add_argument("--system-browser", action="store_true", help="complete Apple's browser consent and sign in interactively")
login_mode.add_argument("--cookie-webview", action="store_true", help="sign in via the isolated native WebView")
parser.add_argument("--automate", action="store_true", help="drive the native cookie login with local Maestro")
args = parser.parse_args()
if args.automate and not args.cookie_webview:
    parser.error("--automate requires --cookie-webview")
if args.automate and shutil.which("maestro") is None:
    parser.error("--automate requires Maestro on PATH")
lab = Path(__file__).resolve().parents[1]
example = "record_shelf_cookie" if args.cookie_webview else "record_shelf"
package = (lab/"examples"/example/(example+".musaic")).read_bytes()
password = secrets.token_hex(10)
env = {**os.environ, "RECORD_SHELF_PASSWORD": password}
with ExitStack() as stack:
    tmp = stack.enter_context(tempfile.TemporaryDirectory())
    folder = Path(tmp)
    options = []
    ca, proxy_port, device = "", 0, args.device
    if args.cookie_webview:
        certificates(folder)
        device = stack.enter_context(simulator(device, folder/"ca.pem"))
        ca = (folder/"ca.pem").read_text()
        options = ["--trace-cookie-flow", "--cookie-domain", "records.example.org", "--cert", str(folder/"server.pem"),
                   "--key", str(folder/"server.key")]
        if args.automate:
            options += ["--cookie-mode", "shared", "--cookie-mode", "login-only", "--cookie-mode", "api"]
    server = stack.enter_context(subprocess.Popen(
        [sys.executable, str(lab/"examples/record_shelf/server.py"), "--port", "0", *options],
        stdout=subprocess.PIPE, text=True, env=env))
    stack.callback(server.terminate)
    port = int(server.stdout.readline().strip())
    if args.cookie_webview:
        proxy_port = stack.enter_context(relay(port))
    configuration = {
        "package": base64.b64encode(gzip.compress(package)).decode(),
        "ca": ca, "proxy": proxy_port, "port": port, "password": password,
        "cookie": args.cookie_webview, "browser": args.system_browser, "matrix": args.automate,
    }
    if (args.system_browser or args.cookie_webview) and not args.automate:
        print("One-time password for this local catalog:", password, flush=True)
    command = ["flutter", "test", "--no-pub", "-d", device, "--reporter", "expanded",
               "integration_test/extension_catalog_test.dart"]
    with subprocess.Popen(command, cwd=lab.parents[1], stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True) as test:
        forms_started = False
        for line in test.stdout:
            print(line, end="", flush=True)
            marker = re.search(r"Record Shelf fixture: (shelf-[0-9]+\.json)", line)
            if marker:
                container = subprocess.check_output(["xcrun", "simctl", "get_app_container",
                    device, "com.deskbtm.musaic", "data"], text=True).strip()
                target = Path(container) / "tmp" / marker[1]
                partial = target.with_suffix(".writing")
                stack.callback(partial.unlink, missing_ok=True)
                stack.callback(target.unlink, missing_ok=True)
                partial.write_text(json.dumps(configuration))
                partial.replace(target)
            if args.automate and not forms_started and "Record Shelf test: opening isolated WebView" in line:
                forms_started = True
                flow = subprocess.run(["maestro", "--device", device, "test", "--debug-output", tmp,
                    "--test-output-dir", tmp, "-e", "QA_PASSWORD=" + password,
                    str(lab/"tool/cookie_login.yaml")], stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT, text=True,
                    env={**os.environ, "MAESTRO_CLI_NO_ANALYTICS": "1"})
                if flow.returncode:
                    test.terminate()
                    for message in flow.stdout.splitlines():
                        if "fail" in message.lower() or "error" in message.lower():
                            print(message.replace(password, "[redacted]"), file=sys.stderr)
                    raise SystemExit("Native form automation failed")
        if test.wait():
            raise SystemExit("Simulator scenario failed")

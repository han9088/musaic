"""Local HTTPS routing for the two signed Record Shelf example hosts on iOS."""
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import secrets
import select
import socket
import subprocess
from threading import Thread

HOSTS = ("accounts.records.example.org", "api.records.example.org")


def certificates(directory: Path):
    def openssl(*args):
        subprocess.run(["openssl", *args], cwd=directory, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

    (directory / "ca.cnf").write_text(
        "[req]\ndistinguished_name=dn\nprompt=no\nx509_extensions=ca\n"
        "[dn]\nCN=Musaic disposable simulator QA\n[ca]\nbasicConstraints=critical,CA:TRUE\n"
        "keyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n")
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-sha256",
            "-config", "ca.cnf", "-keyout", "ca.key", "-out", "ca.pem")
    openssl("req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=" + HOSTS[0],
            "-keyout", "server.key", "-out", "server.csr")
    (directory / "server.ext").write_text(
        "basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\n"
        "extendedKeyUsage=serverAuth\nsubjectAltName=" + ",".join("DNS:" + h for h in HOSTS) + "\n")
    openssl("x509", "-req", "-days", "1", "-sha256", "-in", "server.csr", "-CA", "ca.pem",
            "-CAkey", "ca.key", "-CAcreateserial", "-extfile", "server.ext", "-out", "server.pem")


@contextmanager
def simulator(template, ca):
    def simctl(*args, **kwargs):
        return subprocess.run(["xcrun", "simctl", *args], text=True, check=True, **kwargs)

    inventory = json.loads(simctl("list", "devices", "-j", capture_output=True).stdout)
    runtime, kind = next((runtime, d["deviceTypeIdentifier"])
                         for runtime, devices in inventory["devices"].items()
                         for d in devices if d["udid"] == template)
    device = simctl("create", "Musaic Cookie QA " + secrets.token_hex(3), kind, runtime,
                    capture_output=True).stdout.strip()
    print("Disposable iOS simulator:", device, flush=True)
    try:
        simctl("boot", device)
        simctl("bootstatus", device, "-b", stdout=subprocess.DEVNULL)
        simctl("keychain", device, "add-root-cert", str(ca))
        yield device
    finally:
        subprocess.run(["xcrun", "simctl", "shutdown", device], capture_output=True)
        simctl("delete", device)


class _Tunnel(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_CONNECT(self):
        if self.path.lower() not in {h + ":443" for h in HOSTS}:
            return self.send_error(403)
        try:
            with socket.create_connection(("127.0.0.1", self.server.tls_port)) as target:
                self.send_response_only(200, "Connection Established")
                self.end_headers()
                peers = {self.connection: target, target: self.connection}
                while True:
                    ready, _, _ = select.select(list(peers), [], [], 120)
                    if not ready:
                        return
                    for source in ready:
                        chunk = source.recv(65536)
                        if not chunk:
                            return
                        peers[source].sendall(chunk)
        except (ConnectionError, TimeoutError):
            return


@contextmanager
def relay(tls_port):
    with ThreadingHTTPServer(("127.0.0.1", 0), _Tunnel) as server:
        server.tls_port = tls_port
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield server.server_port
        finally:
            server.shutdown()
            thread.join()

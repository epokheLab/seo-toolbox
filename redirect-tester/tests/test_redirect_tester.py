"""Integration tests against a local HTTP server; never query external sites."""
import csv
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SCRIPT = Path(__file__).resolve().parents[1] / "Recette_HTTP_redirections_V2_1.sh"

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_HEAD(self):
        counts = self.server.counts
        count = counts[self.path] = counts.get(self.path, 0) + 1
        status, headers = {
            "/start": (301, {"Location": "/middle"}),
            "/middle": (302, {"Location": "ok"}),
            "/ok": (200, {}),
            "/missing": (404, {}),
            "/forbidden": (403, {}),
            "/loop": (301, {"Location": "/loop"}),
            "/noloc": (302, {}),
            "/recover": (429, {"Retry-After": "1"}) if count == 1 else (200, {}),
            "/limited": (429, {"Retry-After": "30"}),
        }.get(self.path, (404, {}))
        self.send_response(status)
        for key, value in headers.items():
            self.send_header(key, value)
        self.end_headers()

    do_GET = do_HEAD

class RedirectTests(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.server.counts = {}
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.input = self.dir / "urls.txt"
        self.output = self.dir / "result.csv"
        self.journal = self.dir / "result_journal.csv"
        self.env = {**os.environ, "NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1"}

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
        self.tmp.cleanup()

    def run_script(self, paths, *options):
        self.input.write_text("\n".join(self.base + path for path in paths) + "\n", encoding="utf-8")
        proc = subprocess.run(
            ["bash", str(SCRIPT), str(self.input), "--output", str(self.output), *options],
            capture_output=True, text=True, timeout=40, env=self.env,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        with self.output.open(encoding="utf-8", newline="") as stream:
            return list(csv.DictReader(stream))

    def test_chain_and_resume(self):
        rows = self.run_script(["/start", "/missing", "/missing", "/forbidden"])
        self.assertEqual(len(rows), 3)
        self.assertEqual(rows[0]["HTTP initial"], "301")
        self.assertEqual(rows[0]["HTTP final"], "200")
        self.assertEqual(rows[0]["Redirections suivies"], "2")
        self.assertEqual(rows[0]["URL finale testee"], self.base + "/ok")
        self.assertEqual([r["HTTP final"] for r in rows[1:]], ["404", "403"])
        before = dict(self.server.counts)
        self.assertEqual(len(self.run_script(["/start", "/missing", "/forbidden"])), 3)
        self.assertEqual(self.server.counts, before)

    def test_loop_and_missing_location(self):
        rows = self.run_script(["/loop", "/noloc"])
        self.assertEqual([r["Resultat"] for r in rows], ["redir error", "redir error"])
        self.assertEqual(self.server.counts["/loop"], 1)

    def test_retry_429_and_journal(self):
        rows = self.run_script(["/recover"], "--wait-429", "1", "--max-wait-429", "3")
        self.assertEqual(rows[0]["HTTP final"], "200")
        self.assertEqual(rows[0]["Nb HTTP 429"], "1")
        with self.journal.open(encoding="utf-8", newline="") as stream:
            journal = list(csv.DictReader(stream))
        self.assertEqual([r["Code HTTP"] for r in journal], ["429", "200"])
        self.assertEqual(journal[0]["Action"], "retry 429")

    def test_cooldown_prevents_premature_resume(self):
        options = ("--wait-429", "1", "--max-wait-429", "3")
        rows = self.run_script(["/limited", "/ok"], *options)
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["HTTP final"], "429")
        self.assertTrue((self.dir / "result_cooldown.txt").exists())
        self.run_script(["/limited", "/ok"], *options)
        self.assertEqual(self.server.counts, {"/limited": 1})

if __name__ == "__main__":
    unittest.main()

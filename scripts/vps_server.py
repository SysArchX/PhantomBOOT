#!/usr/bin/env python3
"""Servidor HTTP da VPS para logs e diagnostico remoto do PhantomBOOT.

Execucao:
    PHOSH_UPLOAD_TOKEN=... python3 vps_server.py

Endpoints:
    POST /                        upload de log (header X-Filename)
    POST /remote/request          enfileira comando (JSON)
    GET  /remote/pending?device=  retorna o proximo comando (id + comando)
    POST /remote/result/<id>      recebe a saida do comando
    GET  /remote/results          lista resultados
    GET  /remote/results/<id>     mostra resultado
    GET  /logs                    lista logs enviados
    GET  /logs/<nome>             baixa um log
"""
import json
import os
import time
import threading
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

TOKEN = os.environ.get("PHOSH_UPLOAD_TOKEN", "49ae688e43baec746d5e939d7667bdef")
UPLOAD_DIR = os.environ.get("PHOSH_UPLOAD_DIR", "/tmp/phosh-uploads")
PORT = int(os.environ.get("PHOSH_PORT", "8080"))
lock = threading.Lock()
queue = []  # lista de comandos pendentes/entregues
results = {}  # id -> texto


def check_token(handler):
    return handler.headers.get("X-Upload-Token", "") == TOKEN


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"
        qs = parse_qs(parsed.query)

        if path == "/logs":
            self._send_json(sorted(os.listdir(UPLOAD_DIR)) if os.path.isdir(UPLOAD_DIR) else [])
            return

        if path.startswith("/logs/"):
            name = path[len("/logs/"):]
            safe = os.path.basename(name)
            full = os.path.join(UPLOAD_DIR, safe)
            if os.path.isfile(full):
                with open(full, "rb") as f:
                    data = f.read()
                self.send_response(200)
                self.send_header("Content-Type", "text/plain; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            else:
                self.send_response(404)
                self.end_headers()
            return

        if path == "/remote/pending":
            if not check_token(self):
                self.send_response(401)
                self.end_headers()
                return
            with lock:
                item = None
                now = time.time()
                for c in queue:
                    if c["status"] == "delivered" and (now - c.get("delivered_at", now)) > 90:
                        c["status"] = "expired"
                        continue
                    if c["status"] in ("pending", "delivered"):
                        item = c
                        break
                if item is not None:
                    if item["status"] == "pending":
                        item["status"] = "delivered"
                        item["delivered_at"] = now
            if item is None:
                self.send_response(204)
                self.end_headers()
                return
            body = (item["id"] + "\n" + item["command"]).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return

        if path == "/remote/results":
            if not check_token(self):
                self.send_response(401)
                self.end_headers()
                return
            self._send_json(list(results.keys()))
            return

        if path.startswith("/remote/results/"):
            rid = path[len("/remote/results/"):]
            if rid in results:
                data = results[rid].encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/plain; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            else:
                self.send_response(404)
                self.end_headers()
            return

        self.send_response(404)
        self.end_headers()

    def do_POST(self):
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"

        if not check_token(self):
            self.send_response(401)
            self.end_headers()
            return

        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length > 0 else b""

        if path == "/remote/request":
            try:
                obj = json.loads(body.decode("utf-8")) if body else {}
            except Exception:
                obj = {}
            desc = obj.get("description") or obj.get("desc") or "Comando remoto"
            cmd = obj.get("command") or obj.get("cmd") or ""
            if not cmd:
                self.send_response(400)
                self.end_headers()
                self.wfile.write(b"missing command")
                return
            rid = obj.get("id") or uuid.uuid4().hex[:12]
            with lock:
                queue.append({"id": rid, "description": desc, "command": cmd, "status": "pending"})
            resp = json.dumps({"id": rid}).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(resp)))
            self.end_headers()
            self.wfile.write(resp)
            return

        if path.startswith("/remote/result/"):
            rid = path[len("/remote/result/"):]
            text = body.decode("utf-8", errors="replace")
            with lock:
                results[rid] = text
                for c in queue:
                    if c["id"] == rid:
                        c["status"] = "done"
                        c["result"] = text
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
            return

        # upload de log
        os.makedirs(UPLOAD_DIR, exist_ok=True)
        name = self.headers.get("X-Filename") or ("upload-" + uuid.uuid4().hex)
        safe = os.path.basename(name)
        full = os.path.join(UPLOAD_DIR, safe)
        with open(full, "wb") as f:
            f.write(body)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok")

    def _send_json(self, obj):
        data = json.dumps(obj).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def main():
    os.makedirs(UPLOAD_DIR, exist_ok=True)
    httpd = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    print(f"vps_server listening on {PORT}, uploads in {UPLOAD_DIR}")
    httpd.serve_forever()


if __name__ == "__main__":
    main()

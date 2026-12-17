#!/usr/bin/env python3
"""Loopback-only HTTPS OAuth fixture. Never receives real credentials."""
import argparse
import html
import ssl
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlsplit


class Handler(BaseHTTPRequestHandler):
    # System browsers preconnect sockets before sending a request. One idle
    # connection must not prevent another connection from loading the page.
    timeout = 10

    def setup(self):
        # Handshake in the per-connection worker, after ThreadingHTTPServer
        # accepts the raw socket. Wrapping the listening socket would let an
        # idle TLS preconnection block accept() and every later page request.
        self.request.settimeout(self.timeout)
        self.request = self.server.tls_context.wrap_socket(self.request, server_side=True)
        super().setup()

    def do_GET(self):
        request = urlsplit(self.path)
        provider = {"/oauth/google": "Google", "/oauth/apple": "Apple"}.get(request.path)
        nonce = parse_qs(request.query).get("nonce", [""])[0]
        if provider is None or not nonce.startswith("pkce."):
            self.send_error(404)
            return
        callback = "hark-desktop://sign-in?" + urlencode({"nonce": nonce, "code": "ui-fixture-code"})
        body = f"""<!doctype html><html lang="en"><head>
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>{provider} UI fixture</title>
        <style>body{{font:20px -apple-system;padding:32px}}a{{display:block;padding:20px}}</style>
        </head><body><h1>{provider} UI fixture</h1>
        <p>Local simulator authorization. No real account.</p>
        <a id="ui.oauth.continue" aria-label="Continue {provider}" href="{html.escape(callback, quote=True)}">Continue {provider}</a>
        </body></html>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        print(f"Served {request.path}", flush=True)

    def log_message(self, format, *args):
        pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--certificate", required=True)
    parser.add_argument("--private-key", required=True)
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(args.certificate, args.private_key)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    server.tls_context = context
    print(f"HTTPS fixture listening on 127.0.0.1:{server.server_port}", flush=True)
    server.serve_forever()

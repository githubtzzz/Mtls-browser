#!/usr/bin/env python3
"""Local HTTPS test server for the mTLS Browser.

Requires (or, with --optional, requests) a client certificate signed by the
test CA from tools/make-test-certs.sh and shows which certificate was sent.

    tools/make-test-certs.sh tools/out "localhost,$(hostname),192.168.1.20"
    python3 tools/mtls-test-server.py --dir tools/out --port 8443

Then on the iPhone (same network):
  1. Import tools/out/ca.pem as trusted CA, tools/out/client.p12 (password: test) as client certificate
     (AirDrop / Files), or start with --optional and download both from https://<mac>:8443/files/
  2. Open https://<mac>:8443/
"""
import argparse
import html
import http.server
import os
import ssl

DOWNLOADABLE = {"client.p12", "client-legacy.p12", "chain-client.p12", "ca.pem", "ca.der"}


def name_to_str(name):
    return ", ".join(f"{k}={v}" for rdn in name for (k, v) in rdn)


class Handler(http.server.BaseHTTPRequestHandler):
    directory = "."

    def do_GET(self):
        if self.path.startswith("/files/"):
            return self.serve_file(self.path[len("/files/"):])
        cert = self.connection.getpeercert()
        if cert:
            body = (
                "<h1>&#x2705; Client certificate accepted</h1>"
                f"<p><b>Subject:</b> {html.escape(name_to_str(cert.get('subject', ())))}</p>"
                f"<p><b>Issuer:</b> {html.escape(name_to_str(cert.get('issuer', ())))}</p>"
                f"<p><b>Valid until:</b> {html.escape(cert.get('notAfter', ''))}</p>"
            )
        else:
            body = "<h1>No client certificate sent</h1>"
        files = "".join(f'<li><a href="/files/{n}">{n}</a></li>' for n in sorted(DOWNLOADABLE)
                        if os.path.exists(os.path.join(self.directory, n)))
        page = (
            "<!doctype html><meta name=viewport content='width=device-width'>"
            "<title>mTLS test</title><body style='font-family:-apple-system,sans-serif;padding:1em'>"
            f"{body}<h2>Test files</h2><ul>{files}</ul>"
            "<p><a href='/'>Reload</a> &middot; <a href='/' target='_blank'>Open in new tab</a> &middot; "
            "<a href='javascript:alert(\"alert works\")'>JS alert</a></p></body>"
        )
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(page.encode())

    def serve_file(self, name):
        if name not in DOWNLOADABLE:
            self.send_error(404)
            return
        path = os.path.join(self.directory, name)
        if not os.path.exists(path):
            self.send_error(404)
            return
        with open(path, "rb") as fh:
            data = fh.read()
        mime = "application/x-pkcs12" if name.endswith(".p12") else "application/x-x509-ca-cert"
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Disposition", f'attachment; filename="{name}"')
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dir", default="tools/out", help="output directory of make-test-certs.sh")
    parser.add_argument("--port", type=int, default=8443)
    parser.add_argument("--bind", default="0.0.0.0")
    parser.add_argument("--optional", action="store_true", help="do not require a client certificate")
    args = parser.parse_args()

    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(os.path.join(args.dir, "server.pem"), os.path.join(args.dir, "server-key.pem"))
    context.load_verify_locations(os.path.join(args.dir, "ca.pem"))
    context.verify_mode = ssl.CERT_OPTIONAL if args.optional else ssl.CERT_REQUIRED

    Handler.directory = args.dir
    server = http.server.ThreadingHTTPServer((args.bind, args.port), Handler)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    mode = "optional" if args.optional else "required"
    print(f"Serving https://{args.bind}:{args.port}/ (client certificate {mode}) – Ctrl+C to stop")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()

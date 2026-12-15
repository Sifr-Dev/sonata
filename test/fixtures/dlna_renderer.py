#!/usr/bin/env python3
"""Minimal but protocol-real UPnP MediaRenderer for live DLNA tests.

Speaks SSDP (M-SEARCH on 239.255.255.250:1900), serves a device
description document, and answers AVTransport SOAP actions
(SetAVTransportURI / Play / Pause / Stop / Seek), recording every call.

Usage: python3 dlna_renderer.py [port-file]
Prints "PORT <n>" on stdout once the HTTP server is listening.
GET /state returns {"actions": [...], "currentURI": str|null, "playing": bool}.
"""

import json
import os
import re
import socket
import struct
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SSDP_ADDR = "239.255.255.250"
SSDP_PORT = 1900
DEVICE_TYPE = "urn:schemas-upnp-org:device:MediaRenderer:1"
SERVICE_TYPE = "urn:schemas-upnp-org:service:AVTransport:1"
UDN = "uuid:11111111-2222-3333-4444-555555555555"
FRIENDLY_NAME = "Sonata Test Renderer"

state = {"actions": [], "currentURI": None, "playing": False, "seekTarget": None}
lock = threading.Lock()

DESC_TEMPLATE = """<?xml version="1.0" encoding="utf-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <device>
    <deviceType>{device_type}</deviceType>
    <friendlyName>{name}</friendlyName>
    <manufacturer>Sonata Test</manufacturer>
    <modelName>FixtureRenderer</modelName>
    <UDN>{udn}</UDN>
    <serviceList>
      <service>
        <serviceType>{service_type}</serviceType>
        <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
        <controlURL>/ctl</controlURL>
        <eventSubURL>/evt</eventSubURL>
        <SCPDURL>/avtransport.xml</SCPDURL>
      </service>
    </serviceList>
  </device>
</root>
"""


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):  # keep test output clean
        pass

    def _send(self, code, body, content_type="text/xml; charset=utf-8"):
        data = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/desc.xml":
            self._send(200, DESC_TEMPLATE.format(
                device_type=DEVICE_TYPE,
                name=FRIENDLY_NAME,
                udn=UDN,
                service_type=SERVICE_TYPE,
            ))
        elif self.path == "/state":
            with lock:
                snapshot = dict(state)
            self._send(200, json.dumps(snapshot), "application/json")
        else:
            self._send(404, "<error/>")

    def _read_body(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            chunks = []
            while True:
                size_line = self.rfile.readline(65536).strip()
                try:
                    size = int(size_line.split(b";")[0], 16)
                except ValueError:
                    break
                if size == 0:
                    while True:
                        trailer = self.rfile.readline(65536)
                        if trailer in (b"\r\n", b"\n", b""):
                            break
                    break
                chunks.append(self.rfile.read(size))
                self.rfile.read(2)  # trailing CRLF
            return b"".join(chunks).decode("utf-8", "replace")
        length = int(self.headers.get("Content-Length", "0") or "0")
        return self.rfile.read(length).decode("utf-8", "replace") if length else ""

    def do_POST(self):
        body = self._read_body()
        soap_action = self.headers.get("SOAPAction", "")
        if os.environ.get("SSDP_DEBUG"):
            print(f"SOAP body: {body[:600]}", file=sys.stderr, flush=True)
        match = re.search(r"#(\w+)\"", soap_action)
        action = match.group(1) if match else "unknown"
        with lock:
            state["actions"].append(action)
            if action == "SetAVTransportURI":
                uri_match = re.search(r"<CurrentURI>(.*?)</CurrentURI>", body, re.S)
                if uri_match:
                    state["currentURI"] = uri_match.group(1)
            elif action == "Seek":
                target_match = re.search(r"<Target>(.*?)</Target>", body, re.S)
                if target_match:
                    state["seekTarget"] = target_match.group(1)
            elif action == "Play":
                state["playing"] = True
            elif action in ("Stop", "Pause"):
                state["playing"] = False
        response = (
            '<?xml version="1.0" encoding="utf-8"?>'
            '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
            's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
            f'<s:Body><u:{action}Response xmlns:u="{SERVICE_TYPE}"/></s:Body>'
            "</s:Envelope>"
        )
        self._send(200, response)


def ssdp_loop(http_port):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
    except (AttributeError, OSError):
        pass
    sock.bind(("", SSDP_PORT))
    mreq = struct.pack("4sl", socket.inet_aton(SSDP_ADDR), socket.INADDR_ANY)
    sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq)
    # Also join on loopback: some senders (notably Dart's RawDatagramSocket
    # on this host) egress via lo, which the default-route membership misses.
    try:
        mreq_lo = struct.pack(
            "4s4s", socket.inet_aton(SSDP_ADDR), socket.inet_aton("127.0.0.1")
        )
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq_lo)
    except OSError:
        pass
    while True:
        try:
            data, addr = sock.recvfrom(65536)
        except OSError:
            return
        if os.environ.get("SSDP_DEBUG"):
            print(f"SSDP recv {len(data)}b from {addr}", file=sys.stderr, flush=True)
        text = data.decode("utf-8", "ignore")
        if not text.startswith("M-SEARCH"):
            continue
        st_match = re.search(r"(?m)^ST:\s*([^\r\n]+)", text, re.I)
        st = st_match.group(1).strip() if st_match else ""
        if st not in (DEVICE_TYPE, "ssdp:all", "") and "MediaRenderer" not in st:
            continue
        response = (
            "HTTP/1.1 200 OK\r\n"
            "CACHE-CONTROL: max-age=1800\r\n"
            f"LOCATION: http://127.0.0.1:{http_port}/desc.xml\r\n"
            f"ST: {DEVICE_TYPE}\r\n"
            f"USN: {UDN}::{DEVICE_TYPE}\r\n"
            "EXT:\r\n"
            "SERVER: SonataFixture/1.0 UPnP/1.0\r\n"
            "\r\n"
        )
        try:
            sent = sock.sendto(response.encode("utf-8"), addr)
            if os.environ.get("SSDP_DEBUG"):
                print(f"SSDP sent {sent}b to {addr}", file=sys.stderr, flush=True)
        except OSError as exc:
            if os.environ.get("SSDP_DEBUG"):
                print(f"SSDP send FAILED to {addr}: {exc}", file=sys.stderr, flush=True)


def main():
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port = server.server_address[1]
    thread = threading.Thread(target=lambda: ssdp_loop(port), daemon=True)
    thread.start()
    print(f"PORT {port}", flush=True)
    if len(sys.argv) > 1:
        with open(sys.argv[1], "w") as fh:
            fh.write(str(port))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()

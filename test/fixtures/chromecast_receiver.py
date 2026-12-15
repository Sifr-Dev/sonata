#!/usr/bin/env python3
"""CASTV2 receiver fixture: TLS server on port 8009 speaking just
enough of the Chromecast protocol for Sonata's sender tests.

Implements: connection CONNECT, receiver GET_STATUS/LAUNCH/STOP
with a fake Default Media Receiver app, media LOAD/PLAY/PAUSE/
SEEK/STOP/GET_STATUS with MEDIA_STATUS replies, and heartbeat
PING -> PONG. Every received payload is appended as a JSON line
to the --log file so tests can assert on sender behaviour.

Usage: chromecast_receiver.py [--port 8009] [--log PATH]
Prints "PORT <n>" once listening. Cert/key are generated with
openssl into the log's directory (chromecast_fixture_cert.pem /
chromecast_fixture_key.pem) unless --cert/--key are given.
"""

import argparse
import json
import os
import socket
import ssl
import subprocess
import sys
import threading

NS_CONNECTION = "urn:x-cast:com.google.cast.tp.connection"
NS_HEARTBEAT = "urn:x-cast:com.google.cast.tp.heartbeat"
NS_RECEIVER = "urn:x-cast:com.google.cast.receiver"
NS_MEDIA = "urn:x-cast:com.google.cast.media"
RECEIVER_ID = "receiver-0"
APP_ID = "CC1AD845"
SESSION_ID = "fixture-session-1"
TRANSPORT_ID = "fixture-transport-1"


# --- minimal protobuf (CastMessage shape only) ---------------------

def encode_varint(value):
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if value:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def field_bytes(number, data):
    return encode_varint((number << 3) | 2) + encode_varint(len(data)) + data


def field_varint(number, value):
    return encode_varint(number << 3) + encode_varint(value)


def encode_message(source, dest, namespace, payload_str):
    body = b""
    body += field_varint(1, 0)  # CASTV2
    body += field_bytes(2, source.encode())
    body += field_bytes(3, dest.encode())
    body += field_bytes(4, namespace.encode())
    body += field_varint(5, 0)  # STRING
    body += field_bytes(6, payload_str.encode())
    return body


def read_varint(buf, pos):
    result = 0
    shift = 0
    while True:
        byte = buf[pos]
        pos += 1
        result |= (byte & 0x7F) << shift
        if not (byte & 0x80):
            return result, pos
        shift += 7


def decode_message(body):
    fields = {}
    pos = 0
    while pos < len(body):
        tag, pos = read_varint(body, pos)
        number, wire = tag >> 3, tag & 0x7
        if wire == 0:
            value, pos = read_varint(body, pos)
            fields[number] = value
        elif wire == 2:
            length, pos = read_varint(body, pos)
            fields[number] = body[pos:pos + length]
            pos += length
        elif wire == 1:
            pos += 8
        elif wire == 5:
            pos += 4
        else:
            raise ValueError(f"bad wire type {wire}")
    return {
        "source": fields.get(2, b"").decode("utf-8", "replace"),
        "dest": fields.get(3, b"").decode("utf-8", "replace"),
        "namespace": fields.get(4, b"").decode("utf-8", "replace"),
        "payload": fields.get(6, b"").decode("utf-8", "replace"),
    }


def frame(body):
    return len(body).to_bytes(4, "big") + body


# --- receiver state ------------------------------------------------

class Receiver:
    def __init__(self, log_path):
        self.launched = False
        self.media = {}
        self.log_path = log_path
        self.lock = threading.Lock()

    def log(self, entry):
        entry.setdefault("ts", None)
        with self.lock:
            with open(self.log_path, "a", encoding="utf-8") as fh:
                fh.write(json.dumps(entry) + "\n")

    def applications(self):
        if not self.launched:
            return []
        return [{
            "appId": APP_ID,
            "sessionId": SESSION_ID,
            "transportId": TRANSPORT_ID,
            "displayName": "Default Media Receiver",
            "statusText": "",
            "isIdleScreen": False,
        }]

    def receiver_status(self, request_id=None):
        payload = {
            "type": "RECEIVER_STATUS",
            "status": {"applications": self.applications()},
        }
        if request_id is not None:
            payload["requestId"] = request_id
        return payload

    def media_status(self, request_id=None):
        entry = {
            "media": self.media.get("media", {}),
            "playerState": self.media.get("playerState", "IDLE"),
            "currentTime": self.media.get("currentTime", 0),
            "playbackRate": 1,
            "supportedMediaCommands": 259,
            "volume": {"level": 0.5, "muted": False},
        }
        payload = {"type": "MEDIA_STATUS", "status": [entry]}
        if request_id is not None:
            payload["requestId"] = request_id
        return payload

    def handle(self, conn, msg):
        ns = msg["namespace"]
        try:
            payload = json.loads(msg["payload"]) if msg["payload"] else {}
        except json.JSONDecodeError:
            payload = {}
        mtype = payload.get("type", "")
        self.log({
            "ns": ns,
            "type": mtype,
            "dest": msg["dest"],
            "source": msg["source"],
            "requestId": payload.get("requestId"),
            "currentTime": payload.get("currentTime"),
            "contentId": (payload.get("media") or {}).get("contentId"),
            "appId": payload.get("appId"),
        })
        src = msg["source"]
        if ns == NS_HEARTBEAT:
            if mtype == "PING":
                self.send(conn, RECEIVER_ID, src, ns, {"type": "PONG"})
            return
        if ns == NS_CONNECTION:
            return
        if ns == NS_RECEIVER:
            if mtype == "GET_STATUS":
                self.send(conn, RECEIVER_ID, src, ns,
                          self.receiver_status(payload.get("requestId")))
            elif mtype == "LAUNCH":
                self.launched = True
                self.send(conn, RECEIVER_ID, src, ns,
                          self.receiver_status(payload.get("requestId")))
            elif mtype == "STOP":
                self.launched = False
                self.media = {}
                self.send(conn, RECEIVER_ID, src, ns,
                          self.receiver_status(payload.get("requestId")))
            return
        if ns == NS_MEDIA:
            req = payload.get("requestId")
            if mtype == "LOAD":
                media = payload.get("media") or {}
                self.media = {
                    "media": media,
                    "playerState": "PLAYING" if payload.get("autoplay", True) else "PAUSED",
                    "currentTime": payload.get("currentTime", 0),
                }
            elif mtype == "PLAY":
                self.media["playerState"] = "PLAYING"
            elif mtype == "PAUSE":
                self.media["playerState"] = "PAUSED"
            elif mtype == "SEEK":
                self.media["currentTime"] = payload.get("currentTime", 0)
                if self.media.get("playerState") == "IDLE":
                    self.media["playerState"] = "PAUSED"
            elif mtype == "STOP":
                self.media["playerState"] = "IDLE"
            # GET_STATUS and every command get a MEDIA_STATUS reply.
            self.send(conn, TRANSPORT_ID, src, ns,
                      self.media_status(req))
            return

    @staticmethod
    def send(conn, source, dest, namespace, payload):
        body = encode_message(source, dest, namespace, json.dumps(payload))
        conn.sendall(frame(body))


def serve_client(receiver, conn):
    buf = b""
    try:
        while True:
            chunk = conn.recv(65536)
            if not chunk:
                return
            buf += chunk
            while len(buf) >= 4:
                length = int.from_bytes(buf[:4], "big")
                if len(buf) < 4 + length:
                    break
                body = buf[4:4 + length]
                buf = buf[4 + length:]
                receiver.handle(conn, decode_message(body))
    except (ConnectionError, ssl.SSLError, OSError):
        return
    finally:
        try:
            conn.close()
        except OSError:
            pass


def ensure_cert(cert_path, key_path):
    if os.path.exists(cert_path) and os.path.exists(key_path):
        return
    subprocess.run([
        "openssl", "req", "-x509", "-newkey", "rsa:2048",
        "-keyout", key_path, "-out", cert_path,
        "-days", "2", "-nodes", "-subj", "/CN=127.0.0.1",
        "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
    ], check=True, capture_output=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8009)
    parser.add_argument("--log", default=None)
    parser.add_argument("--cert", default=None)
    parser.add_argument("--key", default=None)
    args = parser.parse_args()

    log_path = args.log or os.path.join(os.getcwd(), "chromecast_fixture.log")
    workdir = os.path.dirname(os.path.abspath(log_path))
    cert = args.cert or os.path.join(workdir, "chromecast_fixture_cert.pem")
    key = args.key or os.path.join(workdir, "chromecast_fixture_key.pem")
    ensure_cert(cert, key)
    if os.path.exists(log_path):
        os.remove(log_path)
    receiver = Receiver(log_path)

    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("0.0.0.0", args.port))
    listener.listen(5)
    print(f"PORT {args.port}", flush=True)
    while True:
        conn, _addr = listener.accept()
        try:
            tls_conn = ctx.wrap_socket(conn, server_side=True)
        except ssl.SSLError:
            conn.close()
            continue
        threading.Thread(target=serve_client, args=(receiver, tls_conn),
                         daemon=True).start()


if __name__ == "__main__":
    main()

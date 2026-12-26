#!/usr/bin/env python3
"""
Aguet Web UI Preview Server + Same-Origin LAN Frigate Reverse Proxy.

Serves Flutter's `build/web` static bundle, proxies `/__proxy?target=<url>`
to local RFC1918 / localhost Frigate instances, and provides `/__hd_frame`
to grab full-resolution JPEG frames from local go2rtc RTSP streams (e.g.
H.265/HEVC main streams that browsers cannot WebRTC-decode directly).

Dev-preview only. Android native builds connect directly with strict TLS TOFU
and hardware-accelerated libmpv / WebRTC.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import http.server
import ipaddress
import json
import os
import re
import shutil
import socket
import socketserver
import ssl
import struct
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from pathlib import Path

HOP_BY_HOP_HEADERS = {
    "connection",
    "keep-alive",
    "proxy-authenticate",
    "proxy-authorization",
    "te",
    "trailers",
    "transfer-encoding",
    "upgrade",
    "host",
    "content-length",
}

SAFE_STREAM_RE = re.compile(r"^[a-zA-Z0-9_.\-]+$")
FFMPEG_BIN = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"

_FRAME_CACHE_LOCK = threading.Lock()
_FRAME_CACHE: dict[tuple[str, str], tuple[float, bytes]] = {}
_MEDIA_CACHE_LOCK = threading.Lock()
_MEDIA_CACHE_DIR = Path("/tmp/aguet_media_cache")
_MEDIA_CACHE_INDEX: dict[str, Path] = {}


def is_allowed_private_host(host: str) -> bool:
    host = host.strip().lower()
    if not host:
        return False
    if host in ("localhost",) or host.endswith(".local") or host.endswith(".lan"):
        return True
    try:
        ip = ipaddress.ip_address(host)
        return ip.is_private or ip.is_loopback or ip.is_link_local
    except ValueError:
        return "." not in host


def is_allowed_private_target(target_url: str) -> bool:
    parsed = urllib.parse.urlparse(target_url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        return False
    return is_allowed_private_host(parsed.hostname)


class AguetPreviewHandler(http.server.SimpleHTTPRequestHandler):
    web_root: Path = Path(".")

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(self.web_root), **kwargs)

    def end_headers(self) -> None:
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def do_OPTIONS(self) -> None:
        if (
            self.path.startswith("/__proxy")
            or self.path.startswith("/__hd_frame")
            or self.path.startswith("/__live_mp4")
            or self.path.startswith("/__media")
            or self.path.startswith("/__onvif_scan")
            or self.path.startswith("/__ws_publish")
        ):
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET,POST,PUT,DELETE,OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "*")
            self.end_headers()
            return
        super().do_OPTIONS()

    def do_GET(self) -> None:
        if self.path.startswith("/__proxy"):
            self._handle_proxy("GET")
            return
        if self.path.startswith("/__hd_frame"):
            self._handle_hd_frame()
            return
        if self.path.startswith("/__live_mp4"):
            self._handle_live_mp4()
            return
        if self.path.startswith("/__media"):
            self._handle_media()
            return
        if self.path.startswith("/__onvif_scan"):
            self._handle_onvif_scan()
            return
        parsed_path = urllib.parse.urlparse(self.path).path
        candidate = (self.web_root / parsed_path.lstrip("/")).resolve()
        if (
            parsed_path != "/"
            and not parsed_path.startswith("/assets/")
            and not candidate.exists()
        ):
            self.path = "/index.html"
        super().do_GET()

    def do_POST(self) -> None:
        if self.path.startswith("/__proxy"):
            self._handle_proxy("POST")
            return
        if self.path.startswith("/__ws_publish"):
            self._handle_ws_publish()
            return
        self.send_error(405)

    def do_PUT(self) -> None:
        if self.path.startswith("/__proxy"):
            self._handle_proxy("PUT")
            return
        self.send_error(405)

    def do_DELETE(self) -> None:
        if self.path.startswith("/__proxy"):
            self._handle_proxy("DELETE")
            return
        self.send_error(405)

    def _handle_hd_frame(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(parsed.query)
        host = (query.get("host") or [""])[0].strip()
        src = (query.get("src") or [""])[0].strip()

        if not is_allowed_private_host(host) or not SAFE_STREAM_RE.match(src):
            self.send_error(403, "Invalid host or stream name")
            return

        cache_key = (host, src)
        now = time.monotonic()
        with _FRAME_CACHE_LOCK:
            cached = _FRAME_CACHE.get(cache_key)
            if cached and (now - cached[0]) < 1.0:
                data = cached[1]
                self.send_response(200)
                self.send_header("Content-Type", "image/jpeg")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return

        if not os.path.exists(FFMPEG_BIN):
            self.send_error(501, "ffmpeg not available for HD frame extraction")
            return

        rtsp_url = f"rtsp://{host}:8554/{src}"
        try:
            proc = subprocess.run(
                [
                    FFMPEG_BIN,
                    "-nostdin",
                    "-loglevel",
                    "error",
                    "-rtsp_transport",
                    "tcp",
                    "-i",
                    rtsp_url,
                    "-frames:v",
                    "1",
                    "-q:v",
                    "3",
                    "-f",
                    "image2pipe",
                    "-vcodec",
                    "mjpeg",
                    "-",
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                timeout=6,
                check=False,
            )
            data = proc.stdout
            if proc.returncode != 0 or len(data) < 2048:
                self.send_error(502, "Failed to extract HD frame from RTSP")
                return

            with _FRAME_CACHE_LOCK:
                _FRAME_CACHE[cache_key] = (time.monotonic(), data)

            self.send_response(200)
            self.send_header("Content-Type", "image/jpeg")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except Exception as exc:
            self.send_error(502, f"HD frame error: {exc}")

    def _handle_live_mp4(self) -> None:
        """Streams full-FPS fragmented MP4 (H.265/H.264) for browser <video>.

        Primary: proxies Frigate go2rtc's `/api/go2rtc/api/stream.mp4?src=...`
        chunk-by-chunk with the user's `frigate_token` cookie.
        Fallback: zero-copy `ffmpeg` RTSP->fMP4 remux from local port 8554.
        """
        parsed = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(parsed.query)
        target_url = (query.get("target") or [""])[0].strip()
        token = (query.get("token") or [""])[0].strip()
        host = (query.get("host") or [""])[0].strip()
        src = (query.get("src") or [""])[0].strip()
        is_hevc = (query.get("hevc") or ["0"])[0].strip() in ("1", "true", "yes")

        if target_url and not is_allowed_private_target(target_url):
            self.send_error(403, "Invalid live MP4 proxy target")
            return
        if host and not is_allowed_private_host(host):
            self.send_error(403, "Invalid live MP4 host")
            return
        if src and not SAFE_STREAM_RE.match(src):
            self.send_error(403, "Invalid stream name")
            return

        # Primary: stream directly from Frigate go2rtc HTTP fMP4 endpoint
        if target_url:
            headers: dict[str, str] = {}
            if token:
                headers["Cookie"] = f"frigate_token={token}"
                headers["Authorization"] = f"Bearer {token}"
            req = urllib.request.Request(target_url, headers=headers, method="GET")
            ssl_ctx = ssl.create_default_context()
            ssl_ctx.check_hostname = False
            ssl_ctx.verify_mode = ssl.CERT_NONE
            try:
                with urllib.request.urlopen(req, timeout=12, context=ssl_ctx) as resp:
                    first_chunk = resp.read(16384)
                    if resp.status == 200 and first_chunk:
                        content_type = resp.headers.get("Content-Type", "video/mp4")
                        self.send_response(200)
                        self.send_header("Content-Type", content_type)
                        self.send_header("Accept-Ranges", "none")
                        self.send_header("Access-Control-Allow-Origin", "*")
                        self.end_headers()
                        try:
                            self.wfile.write(first_chunk)
                            self.wfile.flush()
                            while True:
                                chunk = resp.read(16384)
                                if not chunk:
                                    break
                                self.wfile.write(chunk)
                                self.wfile.flush()
                        except (BrokenPipeError, ConnectionResetError, OSError):
                            pass
                        return
            except Exception as exc:
                print(
                    f"[LIVE MP4] go2rtc stream.mp4 fallback ({src}): {exc}",
                    flush=True,
                )

        # Secondary fallback: zero-copy ffmpeg RTSP -> fragmented MP4 remux
        if not host or not src or not os.path.exists(FFMPEG_BIN):
            self.send_error(502, "Live MP4 stream unavailable")
            return

        rtsp_url = f"rtsp://{host}:8554/{src}"
        cmd = [
            FFMPEG_BIN,
            "-nostdin",
            "-loglevel",
            "error",
            "-rtsp_transport",
            "tcp",
            "-i",
            rtsp_url,
            "-c:v",
            "copy",
        ]
        if is_hevc:
            cmd.extend(["-tag:v", "hvc1"])
        cmd.extend(
            [
                "-c:a",
                "copy",
                "-f",
                "mp4",
                "-movflags",
                "frag_keyframe+empty_moov+default_base_moof",
                "-",
            ]
        )

        proc: subprocess.Popen[bytes] | None = None
        try:
            proc = subprocess.Popen(
                cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            assert proc.stdout is not None
            first_chunk = proc.stdout.read(16384)
            if not first_chunk:
                self.send_error(502, "Failed to start RTSP fMP4 remux")
                return

            self.send_response(200)
            self.send_header("Content-Type", "video/mp4")
            self.send_header("Accept-Ranges", "none")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            try:
                self.wfile.write(first_chunk)
                self.wfile.flush()
                while True:
                    chunk = proc.stdout.read(16384)
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError, OSError):
                pass
        except Exception as exc:
            self.send_error(502, f"Live MP4 error: {exc}")
        finally:
            if proc is not None:
                try:
                    proc.terminate()
                    proc.wait(timeout=2)
                except Exception:
                    try:
                        proc.kill()
                    except Exception:
                        pass

    def _handle_ws_publish(self) -> None:
        """Publishes a single JSON topic/payload frame to Frigate `/ws` (e.g. PTZ)."""
        content_length = int(self.headers.get("Content-Length", "0") or "0")
        raw_body = self.rfile.read(content_length) if content_length > 0 else b"{}"
        try:
            data = json.loads(raw_body.decode("utf-8"))
        except Exception:
            self.send_error(400, "Invalid JSON payload")
            return

        base_url = str(data.get("baseUrl", "")).strip()
        token = str(data.get("token", "")).strip()
        topic = str(data.get("topic", "")).strip()
        payload = str(data.get("payload", "")).strip()

        if not base_url or not topic or not is_allowed_private_target(base_url):
            self.send_error(403, "Invalid WebSocket publish target")
            return

        parsed = urllib.parse.urlparse(base_url)
        host = parsed.hostname or ""
        port = parsed.port or (443 if parsed.scheme == "https" else 80)
        ws_path = parsed.path.rstrip("/") + "/ws"

        sock = None
        try:
            raw_sock = socket.create_connection((host, port), timeout=5)
            if parsed.scheme == "https":
                ctx = ssl.create_default_context()
                ctx.check_hostname = False
                ctx.verify_mode = ssl.CERT_NONE
                sock = ctx.wrap_socket(raw_sock, server_hostname=host)
            else:
                sock = raw_sock
            sock.settimeout(5)

            ws_key = base64.b64encode(os.urandom(16)).decode("ascii")
            req_lines = [
                f"GET {ws_path} HTTP/1.1",
                f"Host: {host}:{port}",
                "Upgrade: websocket",
                "Connection: Upgrade",
                f"Sec-WebSocket-Key: {ws_key}",
                "Sec-WebSocket-Version: 13",
            ]
            if token:
                req_lines.append(f"Cookie: frigate_token={token}")
            req_lines.append("\r\n")
            sock.sendall("\r\n".join(req_lines).encode("ascii"))

            resp_hdr = b""
            while b"\r\n\r\n" not in resp_hdr and len(resp_hdr) < 8192:
                chunk = sock.recv(1024)
                if not chunk:
                    break
                resp_hdr += chunk
            if b" 101 " not in resp_hdr.split(b"\r\n", 1)[0]:
                self.send_error(502, "Frigate WebSocket upgrade rejected")
                return

            # Send masked RFC6455 text frame
            msg_bytes = json.dumps({"topic": topic, "payload": payload}).encode("utf-8")
            mask_key = os.urandom(4)
            masked = bytes(b ^ mask_key[i % 4] for i, b in enumerate(msg_bytes))
            length = len(msg_bytes)
            if length < 126:
                header = struct.pack("!BB", 0x81, 0x80 | length)
            elif length < 65536:
                header = struct.pack("!BBH", 0x81, 0x80 | 126, length)
            else:
                header = struct.pack("!BBQ", 0x81, 0x80 | 127, length)
            sock.sendall(header + mask_key + masked)
            time.sleep(0.08)

            out = b'{"ok":true}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(out)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            self.wfile.write(out)
        except Exception as exc:
            self.send_error(502, f"WS publish error: {exc}")
        finally:
            if sock is not None:
                try:
                    sock.close()
                except Exception:
                    pass

    def _handle_onvif_scan(self) -> None:
        """Runs a 2.5s UDP multicast ONVIF WS-Discovery scan on the local LAN."""
        probe_xml = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" '
            'xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" '
            'xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" '
            'xmlns:dn="http://www.onvif.org/ver10/network/wsdl">'
            "<e:Header>"
            f"<w:MessageID>uuid:{uuid.uuid4()}</w:MessageID>"
            '<w:To e:mustUnderstand="true">urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>'
            '<w:Action a:mustUnderstand="true" xmlns:a="http://www.w3.org/2003/05/soap-envelope">'
            "http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe"
            "</w:Action>"
            "</e:Header>"
            "<e:Body><d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe></e:Body>"
            "</e:Envelope>"
        ).encode("utf-8")

        found: dict[str, dict[str, object]] = {}
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 2)
            sock.settimeout(0.4)
            sock.sendto(probe_xml, ("239.255.255.250", 3702))
            deadline = time.monotonic() + 2.5
            sent_second = False
            while time.monotonic() < deadline:
                if not sent_second and (deadline - time.monotonic()) < 1.8:
                    try:
                        sock.sendto(probe_xml, ("239.255.255.250", 3702))
                    except OSError:
                        pass
                    sent_second = True
                try:
                    data, addr = sock.recvfrom(8192)
                except socket.timeout:
                    continue
                xml_str = data.decode("utf-8", errors="replace")
                xm = re.search(r"<[^:>]*:?XAddrs[^>]*>([^<]+)</[^:>]*:?XAddrs>", xml_str, re.I)
                if not xm:
                    continue
                xaddr = xm.group(1).strip().split()[0]
                parsed_x = urllib.parse.urlparse(xaddr)
                ip = parsed_x.hostname or addr[0]
                port = parsed_x.port or 80
                sm = re.search(r"<[^:>]*:?Scopes[^>]*>([^<]+)</[^:>]*:?Scopes>", xml_str, re.I)
                hw = None
                name = None
                mfg = None
                if sm:
                    for sc in sm.group(1).split():
                        dec = urllib.parse.unquote(sc)
                        low = dec.lower()
                        if low.startswith("onvif://www.onvif.org/hardware/") and not hw:
                            hw = dec.split("/hardware/", 1)[1]
                        elif low.startswith("onvif://www.onvif.org/name/") and not name:
                            name = dec.split("/name/", 1)[1]
                        elif low.startswith("onvif://www.onvif.org/manufacturer/") and not mfg:
                            mfg = dec.split("/manufacturer/", 1)[1]
                found[ip] = {
                    "ip": ip,
                    "xAddr": xaddr,
                    "name": name,
                    "hardware": hw,
                    "manufacturer": mfg,
                    "onvifPort": port,
                }
        except OSError:
            pass
        finally:
            sock.close()

        payload = json.dumps(
            sorted(found.values(), key=lambda d: str(d.get("ip", "")))
        ).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(payload)

    def _handle_media(self) -> None:
        """Range-capable authenticated media proxy for event/recording MP4 clips.

        Frigate exports HEVC clips with `hev1` MP4 codec tags (which Chrome and
        Safari reject with MEDIA_ERR_SRC_NOT_SUPPORTED) and ignores HTTP Range.
        We cache each clip briefly on disk, perform a ~50ms zero-copy
        `hev1 -> hvc1 + faststart` remux when needed, and serve full HTTP 206
        Range requests for smooth scrubbing in browsers.
        """
        parsed = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(parsed.query)
        target_url = (query.get("target") or [""])[0].strip()
        token = (query.get("token") or [""])[0].strip()

        if not target_url or not is_allowed_private_target(target_url):
            self.send_error(403, "Invalid media proxy target")
            return

        cache_key = hashlib.sha256(target_url.encode("utf-8")).hexdigest()[:20]
        cached_file: Path | None = None
        with _MEDIA_CACHE_LOCK:
            cand = _MEDIA_CACHE_INDEX.get(cache_key)
            if cand is not None and cand.exists():
                cached_file = cand

        if cached_file is None:
            headers: dict[str, str] = {}
            if token:
                headers["Cookie"] = f"frigate_token={token}"
                headers["Authorization"] = f"Bearer {token}"

            req = urllib.request.Request(target_url, headers=headers, method="GET")
            ssl_ctx = ssl.create_default_context()
            ssl_ctx.check_hostname = False
            ssl_ctx.verify_mode = ssl.CERT_NONE

            try:
                with urllib.request.urlopen(req, timeout=30, context=ssl_ctx) as resp:
                    if resp.status != 200:
                        self.send_error(resp.status, "Upstream media error")
                        return
                    raw_bytes = resp.read()
            except urllib.error.HTTPError as err:
                self.send_error(err.code, err.reason)
                return
            except Exception as exc:
                self.send_error(502, f"Media proxy error: {exc}")
                return

            if not raw_bytes:
                self.send_error(502, "Empty clip from Frigate")
                return

            _MEDIA_CACHE_DIR.mkdir(parents=True, exist_ok=True)
            raw_path = _MEDIA_CACHE_DIR / f"{cache_key}_raw.mp4"
            out_path = _MEDIA_CACHE_DIR / f"{cache_key}.mp4"
            raw_path.write_bytes(raw_bytes)

            # Re-tag hev1 -> hvc1 zero-copy so Chrome/Safari hardware decode HEVC clips
            if b"hev1" in raw_bytes and os.path.exists(FFMPEG_BIN):
                proc = subprocess.run(
                    [
                        FFMPEG_BIN,
                        "-y",
                        "-nostdin",
                        "-loglevel",
                        "error",
                        "-i",
                        str(raw_path),
                        "-c",
                        "copy",
                        "-tag:v",
                        "hvc1",
                        "-movflags",
                        "+faststart",
                        str(out_path),
                    ],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    timeout=15,
                    check=False,
                )
                if proc.returncode == 0 and out_path.exists() and out_path.stat().st_size > 1024:
                    raw_path.unlink(missing_ok=True)
                else:
                    raw_path.replace(out_path)
            else:
                raw_path.replace(out_path)

            with _MEDIA_CACHE_LOCK:
                _MEDIA_CACHE_INDEX[cache_key] = out_path
                # Keep at most 10 cached clips on disk
                while len(_MEDIA_CACHE_INDEX) > 10:
                    oldest_key = next(iter(_MEDIA_CACHE_INDEX))
                    oldest_path = _MEDIA_CACHE_INDEX.pop(oldest_key)
                    oldest_path.unlink(missing_ok=True)
                cached_file = out_path

        file_size = cached_file.stat().st_size
        range_header = self.headers.get("Range")
        start = 0
        end = file_size - 1
        status = 200

        if range_header and range_header.startswith("bytes="):
            spec = range_header[6:].split(",")[0].strip()
            parts = spec.split("-")
            try:
                if parts[0]:
                    start = int(parts[0])
                if len(parts) > 1 and parts[1]:
                    end = min(int(parts[1]), file_size - 1)
                if start >= file_size or start > end:
                    self.send_response(416)
                    self.send_header("Content-Range", f"bytes */{file_size}")
                    self.end_headers()
                    return
                status = 206
            except ValueError:
                start, end, status = 0, file_size - 1, 200

        length = end - start + 1
        self.send_response(status)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(length))
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{file_size}")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()

        try:
            with cached_file.open("rb") as f:
                f.seek(start)
                remaining = length
                while remaining > 0:
                    chunk = f.read(min(65536, remaining))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    remaining -= len(chunk)
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass

    def _handle_proxy(self, method: str) -> None:
        parsed = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(parsed.query)
        target_list = query.get("target")
        if not target_list or not target_list[0]:
            self.send_error(400, "Missing 'target' query parameter")
            return

        target_url = target_list[0]
        if not is_allowed_private_target(target_url):
            self.send_error(
                403,
                "Dev proxy only permits private LAN / localhost Frigate targets",
            )
            return

        content_length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(content_length) if content_length > 0 else None

        forward_headers: dict[str, str] = {}
        for key, value in self.headers.items():
            lower = key.lower()
            if lower in HOP_BY_HOP_HEADERS:
                continue
            if lower == "x-aguet-cookie":
                forward_headers["Cookie"] = value
                continue
            if lower in ("origin", "referer"):
                continue
            forward_headers[key] = value

        req = urllib.request.Request(
            target_url,
            data=body,
            headers=forward_headers,
            method=method,
        )

        ssl_ctx = ssl.create_default_context()
        ssl_ctx.check_hostname = False
        ssl_ctx.verify_mode = ssl.CERT_NONE

        try:
            with urllib.request.urlopen(req, timeout=10, context=ssl_ctx) as resp:
                self._relay_response(resp.status, resp.headers, resp.read(), target_url)
        except urllib.error.HTTPError as err:
            payload = err.read() if err.fp is not None else b""
            self._relay_response(err.code, err.headers, payload, target_url)
        except Exception as exc:
            msg = f"Proxy error: {exc}".encode("utf-8")
            self.send_response(502)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(msg)))
            self.end_headers()
            self.wfile.write(msg)

    def _relay_response(
        self,
        status: int,
        headers,
        payload: bytes,
        target_url: str,
    ) -> None:
        self.send_response(status)
        set_cookies: list[str] = []
        if headers is not None:
            for key, value in headers.items():
                lower = key.lower()
                if lower in HOP_BY_HOP_HEADERS:
                    continue
                if lower == "set-cookie":
                    set_cookies.append(value)
                    continue
                self.send_header(key, value)

        if set_cookies:
            self.send_header("X-Aguet-Set-Cookie", " || ".join(set_cookies))

        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if payload:
            self.wfile.write(payload)

        if "/api/go2rtc/webrtc" in target_url:
            try:
                text = payload.decode("utf-8", errors="replace")
                interesting = [
                    line.strip()
                    for line in text.splitlines()
                    if line.startswith(("m=", "a=rtpmap:", "a=candidate:"))
                ]
                print(
                    f"[WEBRTC DEBUG] {target_url} status={status} "
                    + " | ".join(interesting[:10]),
                    flush=True,
                )
            except Exception:
                pass


class ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main() -> None:
    parser = argparse.ArgumentParser(description="Aguet Web Preview + LAN Proxy")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8088)
    parser.add_argument("--directory", required=True)
    args = parser.parse_args()

    web_root = Path(os.path.expanduser(args.directory)).resolve()
    if not web_root.is_dir():
        sys.stderr.write(f"ERROR: Web directory does not exist: {web_root}\n")
        sys.exit(1)

    AguetPreviewHandler.web_root = web_root
    server = ThreadingHTTPServer((args.host, args.port), AguetPreviewHandler)
    print(f"Aguet Web Preview serving {web_root} on http://{args.host}:{args.port}/")
    sys.stdout.flush()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()

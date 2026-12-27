#!/usr/bin/env python3
"""Remote TCP Management Bridge for a live NakedHyper QEMU instance.

License: Apache-2.0
Listens on TCP (default 127.0.0.1:6388) and forwards bounded line-oriented
management commands (PING, STATUS, SCHED, CELL, SIGNED <hex>) straight to
NakedHyper's live QEMU serial console, returning the exact hypervisor response.
"""
from __future__ import annotations

import argparse
import os
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def find_ovmf() -> list[str]:
    for p in (
        "/opt/homebrew/share/qemu/edk2-x86_64-code.fd",
        "/usr/share/OVMF/OVMF_CODE.fd",
        "/usr/share/qemu/OVMF.fd",
    ):
        if Path(p).is_file():
            return ["-drive", f"if=pflash,format=raw,readonly=on,file={p}"]
    return []


class NakedHyperQEMUBridge:
    def __init__(self, arch: str = "aarch64"):
        self.arch = arch
        self.lock = threading.Lock()
        self.buf = bytearray()
        self.proc: subprocess.Popen | None = None

    def start(self) -> None:
        if self.arch == "aarch64":
            elf = ROOT / "boot" / "build" / "aarch64" / "nakedhyper.elf"
            if not elf.is_file():
                raise FileNotFoundError(f"Missing {elf}; build NakedHyper first.")
            cmd = [
                "qemu-system-aarch64",
                "-machine", "virt,virtualization=on",
                "-cpu", "cortex-a57",
                "-smp", "4",
                "-m", "512M",
                "-kernel", str(elf),
                "-nographic",
                "-monitor", "none",
                "-no-reboot",
            ]
        else:
            iso = ROOT / "boot" / "build" / "nakedhyper.iso"
            if not iso.is_file():
                raise FileNotFoundError(f"Missing {iso}; build NakedHyper first.")
            cmd = [
                "qemu-system-x86_64",
                "-machine", "pc",
                "-cpu", "qemu64,+svm",
                "-smp", "4",
                "-m", "512M",
                *find_ovmf(),
                "-cdrom", str(iso),
                "-boot", "d",
                "-display", "none",
                "-serial", "stdio",
                "-monitor", "none",
                "-no-reboot",
            ]
        self.proc = subprocess.Popen(
            cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        )
        threading.Thread(target=self._reader, daemon=True).start()
        self.wait_for("READY", timeout=20.0)

    def _reader(self) -> None:
        assert self.proc and self.proc.stdout
        fd = self.proc.stdout.fileno()
        while True:
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            with self.lock:
                self.buf.extend(chunk)

    def wait_for(self, marker: str, timeout: float = 10.0) -> str:
        t0 = time.time()
        needle = marker.encode("ascii")
        while time.time() - t0 < timeout:
            with self.lock:
                if needle in self.buf:
                    return self.buf.decode("ascii", errors="replace")
            time.sleep(0.02)
        raise TimeoutError(f"Timed out waiting for {marker!r}")

    def send_cmd(self, line: str, timeout: float = 5.0) -> str:
        assert self.proc and self.proc.stdin
        with self.lock:
            start = len(self.buf)
        self.proc.stdin.write((line.strip() + "\r\n").encode("ascii"))
        self.proc.stdin.flush()
        t0 = time.time()
        while time.time() - t0 < timeout:
            with self.lock:
                tail = self.buf[start:].decode("ascii", errors="replace")
                for ln in tail.splitlines():
                    s = ln.strip()
                    if s.startswith(("+", "-")):
                        return s
            time.sleep(0.01)
        return "-ERR TIMEOUT"

    def stop(self) -> None:
        if self.proc:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=3)
            except Exception:
                self.proc.kill()


def serve(host: str, port: int, arch: str, self_test: bool = False) -> int:
    br = NakedHyperQEMUBridge(arch=arch)
    try:
        br.start()
        if self_test:
            pong = br.send_cmd("PING")
            status = br.send_cmd("STATUS")
            print(f"[BRIDGE] PING   -> {pong}")
            print(f"[BRIDGE] STATUS -> {status}")
            assert pong.startswith("+PONG"), f"bad PING: {pong!r}"
            assert status.startswith("+STATUS"), f"bad STATUS: {status!r}"
            print("[PASS] NakedHyper remote management bridge verified against live QEMU.")
            return 0

        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as srv:
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            srv.bind((host, port))
            srv.listen(8)
            print(f"[BRIDGE] Listening on {host}:{port} -> live NakedHyper ({arch} QEMU)")
            while True:
                conn, _ = srv.accept()
                with conn:
                    raw = conn.recv(4096).decode("ascii", errors="replace").strip()
                    if not raw:
                        continue
                    reply = br.send_cmd(raw)
                    conn.sendall((reply + "\n").encode("ascii"))
    finally:
        br.stop()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=6388)
    ap.add_argument("--arch", default="aarch64", choices=["aarch64", "x86_64"])
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    return serve(args.host, args.port, args.arch, args.self_test)


if __name__ == "__main__":
    raise SystemExit(main())

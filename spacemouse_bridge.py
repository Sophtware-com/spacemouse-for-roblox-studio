"""SpaceMouse bridge for Roblox Studio.

Reads a 3Dconnexion SpaceMouse directly over HID and streams it to the
"SpaceMouse" Studio plugin through a WebSocket on 127.0.0.1. It works while the
official 3Dconnexion driver is running, needs no admin rights, and uses only the
Python standard library.

Motion and button presses are sent only while a Roblox Studio window is in front,
so using the puck in Fusion or Blender never moves the Studio camera.

    python spacemouse_bridge.py            normal use
    python spacemouse_bridge.py --verbose  also print every message
    python spacemouse_bridge.py --demo     fake puck motion, no device needed

Messages (text): "m x y z rx ry rz" (raw axis values, about -350 to 350),
"b code 1|0" (button down or up), "d 1|0" (SpaceMouse connected or not).
"""

import argparse
import base64
import ctypes
import hashlib
import logging
import math
import os
import socket
import struct
import sys
import tempfile
import threading
import time
from urllib.parse import urlsplit

HOST = "127.0.0.1"
PORT = 38460
WS_GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
MAX_FRAME = 4096
ZERO = (0, 0, 0, 0, 0, 0)

log = logging.getLogger("spacemouse")


# --- Device reports ---------------------------------------------------------

class ReportDecoder:
    """Turns raw HID reports into motion and button events."""

    def __init__(self, on_motion, on_button):
        self.on_motion = on_motion
        self.on_button = on_button
        self.axes = list(ZERO)
        self.held_by_report = {}
        self.held = set()

    def feed(self, report):
        if not report:
            return
        report_id, body = report[0], report[1:]
        if report_id == 1 and len(body) >= 12:
            self.axes = list(struct.unpack_from("<6h", body))
            self.on_motion(tuple(self.axes))
        elif report_id in (1, 2) and len(body) >= 6:
            # Older models send translation and rotation separately.
            start = 0 if report_id == 1 else 3
            self.axes[start:start + 3] = struct.unpack_from("<3h", body)
            self.on_motion(tuple(self.axes))
        elif report_id == 3:
            bits = int.from_bytes(body, "little")
            self._set_held(3, {i + 1 for i in range(len(body) * 8) if bits >> i & 1})
        elif report_id == 28:
            count = len(body) // 2
            codes = struct.unpack_from("<%dH" % count, body)
            self._set_held(28, {code for code in codes if code})

    def _set_held(self, report_id, codes):
        # The Enterprise reports most buttons through both ids, so compare the
        # union: a button is down until every report that listed it drops it.
        self.held_by_report[report_id] = codes
        now = set().union(*self.held_by_report.values())
        for code in sorted(self.held - now):
            self.on_button(code, False)
        for code in sorted(now - self.held):
            self.on_button(code, True)
        self.held = now

    def reset(self):
        self.axes = list(ZERO)
        self.on_motion(ZERO)
        for code in sorted(self.held):
            self.on_button(code, False)
        self.held_by_report.clear()
        self.held = set()


# --- WebSocket server -------------------------------------------------------

def encode_frame(opcode, payload):
    if len(payload) < 126:
        return bytes((0x80 | opcode, len(payload))) + payload
    return bytes((0x80 | opcode, 126)) + struct.pack(">H", len(payload)) + payload


def read_exact(sock, count):
    data = b""
    while len(data) < count:
        chunk = sock.recv(count - len(data))
        if not chunk:
            raise ConnectionError("closed")
        data += chunk
    return data


def read_frame(sock):
    first, second = read_exact(sock, 2)
    length = second & 0x7F
    if length == 126:
        length = struct.unpack(">H", read_exact(sock, 2))[0]
    elif length == 127:
        length = struct.unpack(">Q", read_exact(sock, 8))[0]
    if length > MAX_FRAME:
        raise ConnectionError("frame too large")
    if not second & 0x80:
        raise ConnectionError("client frames must be masked")
    mask = read_exact(sock, 4)
    data = read_exact(sock, length)
    return first & 0x0F, bytes(b ^ mask[i % 4] for i, b in enumerate(data))


def handshake(sock):
    """Answers the upgrade request. Returns False if it was refused."""
    data = b""
    while b"\r\n\r\n" not in data:
        chunk = sock.recv(1024)
        if not chunk or len(data) > 16384:
            return False
        data += chunk
    headers = {}
    for line in data.split(b"\r\n\r\n")[0].split(b"\r\n")[1:]:
        name, _, value = line.partition(b":")
        headers[name.strip().lower()] = value.strip()

    host = headers.get(b"host", b"").rsplit(b":", 1)[0].lower()
    origin = headers.get(b"origin", b"").lower()
    key = headers.get(b"sec-websocket-key")
    web_origin = urlsplit(origin.decode("latin-1"))
    from_web_page = web_origin.scheme in ("http", "https") and (
        web_origin.hostname not in ("127.0.0.1", "localhost"))
    if not key or host not in (b"127.0.0.1", b"localhost") or from_web_page:
        log.warning("Refused a connection (host=%r origin=%r)", host, origin)
        sock.sendall(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        return False
    accept = base64.b64encode(hashlib.sha1(key + WS_GUID).digest())
    sock.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                 b"Connection: Upgrade\r\nSec-WebSocket-Accept: " + accept + b"\r\n\r\n")
    return True


class Server:
    def __init__(self, port):
        self.clients = {}  # socket -> send lock
        self.lock = threading.Lock()
        self.device_present = False
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
            self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        self.sock.bind((HOST, port))
        self.sock.listen(8)
        self.port = self.sock.getsockname()[1]

    def serve_forever(self):
        while True:
            client, _ = self.sock.accept()
            threading.Thread(target=self._serve_client, args=(client,), daemon=True).start()

    def _serve_client(self, client):
        send_lock = threading.Lock()
        try:
            client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            client.settimeout(5)
            if not handshake(client):
                return
            client.settimeout(None)
            with self.lock:
                self.clients[client] = send_lock
                present = self.device_present
            log.info("Studio connected")
            self._send(client, send_lock, 1, b"d 1" if present else b"d 0")
            while True:
                opcode, payload = read_frame(client)
                if opcode == 8:
                    self._send(client, send_lock, 8, payload[:125])
                    return
                if opcode == 9:
                    self._send(client, send_lock, 10, payload[:125])
        except OSError:
            pass
        finally:
            with self.lock:
                was_connected = self.clients.pop(client, None)
            client.close()
            if was_connected:
                log.info("Studio disconnected")

    @staticmethod
    def _send(client, send_lock, opcode, payload):
        with send_lock:
            client.sendall(encode_frame(opcode, payload))

    def broadcast(self, text):
        log.debug(text)
        with self.lock:
            targets = list(self.clients.items())
        for client, send_lock in targets:
            try:
                self._send(client, send_lock, 1, text.encode("ascii"))
            except OSError:
                # Wakes the client's reader thread, which cleans up.
                try:
                    client.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass

    def set_device_present(self, present):
        with self.lock:
            changed = present != self.device_present
            self.device_present = present
        if changed:
            self.broadcast("d %d" % present)


class Bridge:
    """Forwards device events, but only while Studio is in front."""

    def __init__(self, server, studio_in_front):
        self.server = server
        self.studio_in_front = studio_in_front
        self.last_motion = ZERO
        self.sent_buttons = set()

    def motion(self, axes):
        if any(axes) and not self.studio_in_front():
            axes = ZERO
        if axes == ZERO and self.last_motion == ZERO:
            return
        self.last_motion = axes
        self.server.broadcast("m %d %d %d %d %d %d" % axes)

    def button(self, code, down):
        if down:
            if not self.studio_in_front():
                return
            self.sent_buttons.add(code)
        elif code not in self.sent_buttons:
            return
        else:
            self.sent_buttons.discard(code)
        self.server.broadcast("b %d %d" % (code, down))


# --- Windows HID ------------------------------------------------------------

def load_windows():
    """Returns (list_devices, open_device, read_report, close, studio_in_front)."""
    from ctypes import wintypes as w

    setupapi = ctypes.WinDLL("setupapi", use_last_error=True)
    hid = ctypes.WinDLL("hid", use_last_error=True)
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    user32 = ctypes.WinDLL("user32", use_last_error=True)

    class GUID(ctypes.Structure):
        _fields_ = [("a", w.DWORD), ("b", w.WORD), ("c", w.WORD), ("d", ctypes.c_ubyte * 8)]

    class InterfaceData(ctypes.Structure):
        _fields_ = [("cbSize", w.DWORD), ("guid", GUID), ("flags", w.DWORD),
                    ("reserved", ctypes.c_void_p)]

    class Attributes(ctypes.Structure):
        _fields_ = [("size", w.ULONG), ("vid", w.USHORT), ("pid", w.USHORT), ("version", w.USHORT)]

    class Caps(ctypes.Structure):
        _fields_ = [("usage", w.USHORT), ("usage_page", w.USHORT), ("input_len", w.USHORT),
                    ("rest", w.USHORT * 29)]

    invalid = ctypes.c_void_p(-1).value

    def declare(function, result, *args):
        function.restype, function.argtypes = result, args

    declare(hid.HidD_GetHidGuid, None, ctypes.POINTER(GUID))
    declare(hid.HidD_GetAttributes, w.BOOLEAN, w.HANDLE, ctypes.POINTER(Attributes))
    declare(hid.HidD_GetPreparsedData, w.BOOLEAN, w.HANDLE, ctypes.POINTER(ctypes.c_void_p))
    declare(hid.HidD_FreePreparsedData, w.BOOLEAN, ctypes.c_void_p)
    declare(hid.HidP_GetCaps, w.LONG, ctypes.c_void_p, ctypes.POINTER(Caps))
    declare(setupapi.SetupDiGetClassDevsW, w.HANDLE, ctypes.POINTER(GUID), w.LPCWSTR, w.HWND, w.DWORD)
    declare(setupapi.SetupDiEnumDeviceInterfaces, w.BOOL, w.HANDLE, ctypes.c_void_p,
            ctypes.POINTER(GUID), w.DWORD, ctypes.POINTER(InterfaceData))
    declare(setupapi.SetupDiGetDeviceInterfaceDetailW, w.BOOL, w.HANDLE,
            ctypes.POINTER(InterfaceData), ctypes.c_void_p, w.DWORD,
            ctypes.POINTER(w.DWORD), ctypes.c_void_p)
    declare(setupapi.SetupDiDestroyDeviceInfoList, w.BOOL, w.HANDLE)
    declare(kernel32.CreateFileW, w.HANDLE, w.LPCWSTR, w.DWORD, w.DWORD, ctypes.c_void_p,
            w.DWORD, w.DWORD, w.HANDLE)
    declare(kernel32.ReadFile, w.BOOL, w.HANDLE, ctypes.c_void_p, w.DWORD,
            ctypes.POINTER(w.DWORD), ctypes.c_void_p)
    declare(kernel32.CloseHandle, w.BOOL, w.HANDLE)
    declare(kernel32.OpenProcess, w.HANDLE, w.DWORD, w.BOOL, w.DWORD)
    declare(kernel32.QueryFullProcessImageNameW, w.BOOL, w.HANDLE, w.DWORD, w.LPWSTR,
            ctypes.POINTER(w.DWORD))
    declare(user32.GetForegroundWindow, w.HWND)
    declare(user32.GetWindowThreadProcessId, w.DWORD, w.HWND, ctypes.POINTER(w.DWORD))

    def create_file(path, access):
        share_read_write, open_existing = 3, 3
        handle = kernel32.CreateFileW(path, access, share_read_write, None, open_existing, 0, None)
        return None if handle in (None, invalid) else handle

    def all_hid_paths():
        guid = GUID()
        hid.HidD_GetHidGuid(ctypes.byref(guid))
        present_interfaces = 0x12
        info = setupapi.SetupDiGetClassDevsW(ctypes.byref(guid), None, None, present_interfaces)
        if info in (None, invalid):
            return
        try:
            index = 0
            while True:
                data = InterfaceData()
                data.cbSize = ctypes.sizeof(data)
                if not setupapi.SetupDiEnumDeviceInterfaces(
                        info, None, ctypes.byref(guid), index, ctypes.byref(data)):
                    return
                index += 1
                needed = w.DWORD()
                setupapi.SetupDiGetDeviceInterfaceDetailW(
                    info, ctypes.byref(data), None, 0, ctypes.byref(needed), None)
                if needed.value < 6:
                    continue
                detail = ctypes.create_string_buffer(needed.value)
                # cbSize of SP_DEVICE_INTERFACE_DETAIL_DATA_W; the path follows it.
                fixed_size = 8 if ctypes.sizeof(ctypes.c_void_p) == 8 else 6
                struct.pack_into("<I", detail, 0, fixed_size)
                if setupapi.SetupDiGetDeviceInterfaceDetailW(
                        info, ctypes.byref(data), detail, needed, None, None):
                    yield ctypes.wstring_at(ctypes.addressof(detail) + 4)
        finally:
            setupapi.SetupDiDestroyDeviceInfoList(info)

    def describe(path):
        """Input report length if the path is a SpaceMouse motion collection."""
        handle = create_file(path, 0)
        if not handle:
            return None
        try:
            attributes = Attributes(size=ctypes.sizeof(Attributes))
            if not hid.HidD_GetAttributes(handle, ctypes.byref(attributes)):
                return None
            if attributes.vid not in (0x256F, 0x046D):
                return None
            preparsed = ctypes.c_void_p()
            if not hid.HidD_GetPreparsedData(handle, ctypes.byref(preparsed)):
                return None
            caps = Caps()
            hid.HidP_GetCaps(preparsed, ctypes.byref(caps))
            hid.HidD_FreePreparsedData(preparsed)
            multi_axis_controller = (1, 8)
            if (caps.usage_page, caps.usage) != multi_axis_controller:
                return None
            return caps.input_len
        finally:
            kernel32.CloseHandle(handle)

    def list_devices():
        found = {}
        for path in all_hid_paths():
            length = describe(path)
            if length:
                found[path] = length
        return found

    def open_device(path):
        generic_read = 0x80000000
        return create_file(path, generic_read)

    def read_report(handle, length):
        buffer = ctypes.create_string_buffer(length)
        count = w.DWORD()
        if not kernel32.ReadFile(handle, buffer, length, ctypes.byref(count), None):
            return None
        return buffer.raw[:count.value]

    process_names = {}

    def studio_in_front():
        pid = w.DWORD()
        user32.GetWindowThreadProcessId(user32.GetForegroundWindow(), ctypes.byref(pid))
        cached = process_names.get(pid.value)
        # Windows reuses process ids, so look the name up again now and then.
        if cached and time.monotonic() - cached[1] < 5:
            return cached[0]
        is_studio = False
        query_limited_information = 0x1000
        process = kernel32.OpenProcess(query_limited_information, False, pid.value)
        if process:
            name = ctypes.create_unicode_buffer(1024)
            size = w.DWORD(len(name))
            if kernel32.QueryFullProcessImageNameW(process, 0, name, ctypes.byref(size)):
                is_studio = os.path.basename(name.value).lower().startswith("robloxstudio")
            kernel32.CloseHandle(process)
        process_names.clear()
        process_names[pid.value] = (is_studio, time.monotonic())
        return is_studio

    return list_devices, open_device, read_report, kernel32.CloseHandle, studio_in_front


def watch_devices(server, bridge, api):
    """Reads every connected SpaceMouse and picks up ones plugged in later."""
    list_devices, open_device, read_report, close, _ = api
    active = {}
    lock = threading.Lock()

    def read_loop(path, handle, length):
        decoder = ReportDecoder(bridge.motion, bridge.button)
        try:
            while True:
                report = read_report(handle, length)
                if report is None:
                    break
                decoder.feed(report)
        finally:
            close(handle)
            decoder.reset()
            with lock:
                active.pop(path, None)
                server.set_device_present(bool(active))
            log.info("SpaceMouse disconnected")

    while True:
        for path, length in list_devices().items():
            with lock:
                if path in active:
                    continue
                handle = open_device(path)
                if not handle:
                    continue
                active[path] = handle
                server.set_device_present(True)
            log.info("SpaceMouse found")
            threading.Thread(target=read_loop, args=(path, handle, length), daemon=True).start()
        time.sleep(3)


def run_demo(server, bridge):
    server.set_device_present(True)
    start = time.monotonic()
    while True:
        t = time.monotonic() - start
        bridge.motion((round(150 * math.sin(t)), 0, 0, 0, 0, round(120 * math.sin(t / 2))))
        time.sleep(0.016)


def main():
    parser = argparse.ArgumentParser(description="SpaceMouse bridge for Roblox Studio")
    parser.add_argument("--port", type=int, default=PORT)
    parser.add_argument("--demo", action="store_true")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()

    handlers = [logging.FileHandler(
        os.path.join(tempfile.gettempdir(), "spacemouse_bridge.log"), mode="w")]
    if sys.stderr:  # None under pythonw
        handlers.append(logging.StreamHandler())
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO,
                        format="%(asctime)s %(message)s", handlers=handlers)

    if not args.demo and sys.platform != "win32":
        log.error("Reading the SpaceMouse needs Windows. Use --demo elsewhere.")
        return 1
    try:
        server = Server(args.port)
    except OSError as error:
        log.error("Port %d is in use; the bridge is probably already running (%s)", args.port, error)
        return 1

    threading.Thread(target=server.serve_forever, daemon=True).start()
    log.info("Listening on ws://%s:%d", HOST, server.port)
    try:
        if args.demo:
            run_demo(server, Bridge(server, lambda: True))
        else:
            api = load_windows()
            watch_devices(server, Bridge(server, api[-1]), api)
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    sys.exit(main())

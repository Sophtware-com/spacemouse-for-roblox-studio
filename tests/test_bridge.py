import base64, os, socket, struct, threading, unittest
import spacemouse_bridge as sb


class Decoder(unittest.TestCase):
    def setUp(self):
        self.motion, self.buttons = [], []
        self.d = sb.ReportDecoder(self.motion.append, lambda c, s: self.buttons.append((c, s)))

    def test_motion(self):
        self.d.feed(b"\x01" + struct.pack("<6h", 1, -350, 350, 4, -5, 6))
        self.assertEqual(self.motion, [(1, -350, 350, 4, -5, 6)])

    def test_split_motion(self):
        self.d.feed(b"\x01" + struct.pack("<3h", 1, 2, 3))
        self.d.feed(b"\x02" + struct.pack("<3h", 4, 5, 6))
        self.assertEqual(self.motion[-1], (1, 2, 3, 4, 5, 6))

    def r28(self, *codes):
        return b"\x1c" + struct.pack("<6H", *(codes + (0,) * (6 - len(codes))))

    def r3(self, *codes):
        return b"\x03" + sum(1 << (c - 1) for c in codes).to_bytes(12, "little")

    def test_button_in_both_reports_fires_once(self):
        for order in ((self.r3, self.r28), (self.r28, self.r3)):
            self.buttons.clear()
            for f in order: self.d.feed(f(3))
            for f in order: self.d.feed(f())
            self.assertEqual(self.buttons, [(3, True), (3, False)])

    def test_high_code_only_in_28(self):
        self.d.feed(self.r28(176)); self.d.feed(self.r28())
        self.assertEqual(self.buttons, [(176, True), (176, False)])

    def test_reset_releases(self):
        self.d.feed(self.r28(5)); self.d.reset()
        self.assertEqual(self.buttons[-1], (5, False)); self.assertEqual(self.motion[-1], sb.ZERO)


class Focus(unittest.TestCase):
    def test_gating(self):
        sent, front = [], [True]
        class S: broadcast = staticmethod(sent.append)
        b = sb.Bridge(S, lambda: front[0])
        b.motion((9, 0, 0, 0, 0, 0)); b.button(2, True)
        front[0] = False
        b.motion((9, 0, 0, 0, 0, 0)); b.motion((8, 0, 0, 0, 0, 0)); b.button(2, False)
        b.button(3, True); b.button(3, False)
        self.assertEqual(sent, ["m 9 0 0 0 0 0", "b 2 1", "m 0 0 0 0 0 0", "b 2 0"])


class WebSocket(unittest.TestCase):
    def setUp(self):
        self.s = sb.Server(0); threading.Thread(target=self.s.serve_forever, daemon=True).start()

    def connect(self, extra=""):
        c = socket.create_connection(("127.0.0.1", self.s.port), timeout=3)
        c.sendall(("GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\n"
                   "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n%s\r\n" % (self.s.port, extra)).encode())
        head = b""
        while not head.endswith(b"\r\n\r\n"): head += c.recv(1)
        return c, head

    def frame(self, c):
        a, n = sb.read_exact(c, 2); return a & 15, sb.read_exact(c, n)

    def test_stream_and_ping(self):
        c, head = self.connect()
        self.assertIn(b"s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", head)  # RFC 6455 example
        self.assertEqual(self.frame(c), (1, b"d 0"))
        self.s.broadcast("m 1 2 3 4 5 6")
        self.assertEqual(self.frame(c), (1, b"m 1 2 3 4 5 6"))
        c.sendall(b"\x89\x82" + b"\0\0\0\0hi")
        self.assertEqual(self.frame(c), (10, b"hi"))
        c.close(); self.s.set_device_present(True); self.s.broadcast("x")

    def test_web_page_refused(self):
        for origin in ("https://evil.example", "http://localhost.evil.example"):
            self.assertIn(b"403", self.connect("Origin: %s\r\n" % origin)[1])
        self.assertIn(b"101", self.connect("Origin: http://localhost:38460\r\n")[1])


unittest.main()

"""Minimal client for the player's control socket, for scripts that need to keep inputs held."""
import base64, json, os, socket

PATH = os.path.expanduser(os.environ.get("FG_SOCKET", "~/Library/Application Support/PS5FrameGen/control.sock"))


class Player:
    def __init__(self, path=PATH):
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.connect(path)
        self.buf = b""

    def send(self, **req):
        self.s.sendall(json.dumps(req).encode() + b"\n")
        while b"\n" not in self.buf:
            chunk = self.s.recv(1 << 16)
            if not chunk:
                raise ConnectionError("the player closed the connection")
            self.buf += chunk
        line, self.buf = self.buf.split(b"\n", 1)
        return json.loads(line)

    def pixels(self, x, y, w, h, out_w, out_h):
        """Rows of (r, g, b) tuples for a region of the newest decoded frame."""
        r = self.send(cmd="pixels", x=x, y=y, w=w, h=h, out_w=out_w, out_h=out_h)
        if not r.get("ok"):
            raise RuntimeError(r.get("error", "pixels failed"))
        d = base64.b64decode(r["rgb"])
        return [[(d[(j * out_w + i) * 3], d[(j * out_w + i) * 3 + 1], d[(j * out_w + i) * 3 + 2]) for i in range(out_w)] for j in range(out_h)]

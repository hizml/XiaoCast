from check import Speaker
import socket, json
import http.server as h, threading, time, secrets, subprocess, sys, os, select, queue, signal


def note(msg):
    print(msg, flush=True)


stop = threading.Event()
signal.signal(signal.SIGTERM, lambda *_: stop.set())


def run():
    device = json.loads(os.environ.pop("CAST_DEVICE"))
    rate = int(sys.argv[1])
    s = Speaker(device["ip"], device["path"])
    if s.name != device["name"]:
        return note("音箱已变化，请重新搜索")

    def free():
        return s.call("GetTransportInfo")["CurrentTransportState"] in (
            "STOPPED",
            "NO_MEDIA_PRESENT",
        )

    if not free():
        return note("音箱正在使用，未接管")
    if s.call("GetMute")["CurrentMute"] == "1":
        return note("音箱已静音，请先解除静音")
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.connect((s.ip, 9999))
    ip = sock.getsockname()[0]
    sock.close()
    path = "/" + secrets.token_hex(24) + ".mp3"
    chunks = queue.Queue(64)
    last = [time.monotonic()]
    connected = threading.Event()
    lock = threading.Lock()

    class Handler(h.BaseHTTPRequestHandler):
        def do_HEAD(self):
            if self.client_address[0] != s.ip or self.path != path:
                self.send_error(403)
                return False
            self.send_response(200)
            self.send_header("Content-Type", "audio/mpeg")
            self.send_header("Connection", "close")
            self.end_headers()
            return True

        def do_GET(self):
            if not lock.acquire(False):
                return self.send_error(503)
            try:
                if not self.do_HEAD():
                    return
                self.connection.settimeout(4)
                while not stop.is_set():
                    try:
                        b = chunks.get(timeout=0.3)
                    except queue.Empty:
                        continue
                    self.wfile.write(b)
                    last[0] = time.monotonic()
                    connected.set()
            except OSError:
                pass
            finally:
                lock.release()

        def log_message(self, *a):
            pass

    server = h.ThreadingHTTPServer((ip, 0), Handler)
    url = f"http://{ip}:{server.server_port}" + path
    enc = subprocess.Popen(
        [
            "/opt/homebrew/bin/ffmpeg",
            "-loglevel",
            "quiet",
            "-f",
            "f32le",
            "-ar",
            str(rate),
            "-ac",
            "2",
            "-probesize",
            "32",
            "-analyzeduration",
            "0",
            "-i",
            "pipe:0",
            "-ar",
            "44100",
            "-codec:a",
            "libmp3lame",
            "-b:a",
            "192k",
            "-flush_packets",
            "1",
            "-f",
            "mp3",
            "pipe:1",
        ],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        bufsize=0,
    )

    def feed():
        try:
            while not stop.is_set():
                data = (
                    os.read(0, 16384)
                    if select.select([0], [], [], 0.05)[0]
                    else bytes(rate // 20 * 8)
                )
                if not data:
                    break
                enc.stdin.write(data)
        except OSError:
            pass
        finally:
            stop.set()

    def read():
        while not stop.is_set():
            b = enc.stdout.read(4096)
            if not b:
                stop.set()
                break
            if chunks.full():
                chunks.get_nowait()
            chunks.put(b)

    for fn in (server.serve_forever, feed, read):
        threading.Thread(target=fn, daemon=True).start()
    try:
        if stop.is_set() or not free():
            return
        s.call("SetAVTransportURI", CurrentURI=url, CurrentURIMetaData="")
        if stop.is_set():
            return
        s.call("Play", Speed=1)
        note("等待音箱连接")
        playing = False
        while not stop.wait(1):
            if time.monotonic() - last[0] > 10:
                return note("音箱没有读取音频，请检查网络")
            if not connected.is_set():
                continue
            pos = s.call("GetPositionInfo")
            if pos.get("TrackURI") != url or free():
                return note("音箱已切换或停止")
            if not playing and pos.get("RelTime") not in (
                None,
                "00:00:00",
                "NOT_IMPLEMENTED",
            ):
                playing = True
                note("正在投放")
    finally:
        stop.set()
        enc.kill()
        enc.wait()
        server.shutdown()
        server.server_close()
        if s.call("GetMediaInfo").get("CurrentURI") == url and not free():
            s.call("Stop")


if __name__ == "__main__":
    try:
        run()
    except FileNotFoundError:
        note("请检查 FFmpeg 安装")
    except Exception:
        note("连接失败，请检查本地网络权限并重新搜索")

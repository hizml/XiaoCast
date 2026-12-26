import urllib.request as u, xml.etree.ElementTree as E, socket
from xml.sax.saxutils import escape
import ipaddress, re, time, json, sys
from urllib.parse import urlsplit


class NoRedirect(u.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


op = u.build_opener(u.ProxyHandler({}), NoRedirect())


def valid(ip, path):
    return any(
        ipaddress.ip_address(ip) in ipaddress.ip_network(net)
        for net in ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]
    ) and re.fullmatch("[a-fA-F0-9-]{36}", path)


class Speaker:
    def __init__(self, ip, path):
        if not valid(ip, path):
            raise ValueError("地址无效")
        self.ip = ip
        base = "http://" + ip + ":9999/"
        with op.open(base + path + ".xml", timeout=3) as response:
            d = E.fromstring(response.read(131072))
        if (
            d.findtext(".//{*}modelName") != "S12"
            or d.findtext(".//{*}manufacturer") != "Mi, Inc."
        ):
            raise ValueError("未适配的音箱")
        self.name = d.findtext(".//{*}friendlyName")[:64]
        self.services = {
            s.findtext("{*}serviceType").split(":")[-2]: (
                s.findtext("{*}serviceType"),
                u.urljoin(base, s.findtext("{*}controlURL")),
            )
            for s in d.findall(".//{*}service")
        }
        if not all(url.startswith(base) for _, url in self.services.values()):
            raise ValueError("控制地址无效")

    def call(self, a, **kw):
        v = a in ["GetVolume", "GetMute"]
        c = a == "GetProtocolInfo"
        ns, url = self.services[
            "ConnectionManager" if c else "RenderingControl" if v else "AVTransport"
        ]
        args = {} if c else dict(InstanceID=0)
        if v:
            args["Channel"] = "Master"
        args.update(kw)
        body = "".join(f"<{k}>{escape(str(x))}</{k}>" for k, x in args.items())
        data = f'<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><u:{a} xmlns:u="{ns}">{body}</u:{a}></s:Body></s:Envelope>'
        r = op.open(
            u.Request(
                url,
                data.encode(),
                {
                    "Content-Type": 'text/xml; charset="utf-8"',
                    "SOAPAction": f'"{ns}#{a}"',
                },
            ),
            timeout=4,
        )
        return {x.tag.split("}")[-1]: x.text for x in E.parse(r).getroot()[0][0]}


def discover():
    found = set()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        end = time.monotonic() + 4
        for _ in range(2):
            sock.sendto(
                b'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 1\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n',
                ("239.255.255.250", 1900),
            )
        while time.monotonic() < end:
            sock.settimeout(max(0.01, end - time.monotonic()))
            try:
                data, (ip, _) = sock.recvfrom(8192)
            except socket.timeout:
                break
            match = re.search(r"(?im)^location:\s*(\S+)", data.decode(errors="ignore"))
            if not match:
                continue
            try:
                url = urlsplit(match[1])
                path = url.path[1:-4]
                if (
                    url.scheme == "http"
                    and url.hostname == ip
                    and url.port == 9999
                    and url.path.endswith(".xml")
                    and valid(ip, path)
                ):
                    found.add((ip, path))
            except ValueError:
                continue
    result = []
    for ip, path in sorted(found)[:12]:
        try:
            result.append(dict(ip=ip, path=path, name=Speaker(ip, path).name))
        except Exception:
            continue
    return result


if __name__ == "__main__":
    if "--menu" in sys.argv:
        print(json.dumps(discover()))
    else:
        print("兼容音箱数量", len(discover()))

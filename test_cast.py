import unittest
from unittest.mock import patch
from io import BytesIO
from check import Speaker, valid


class DiscoveryTests(unittest.TestCase):
    def test_private_addresses(self):
        for net in ("10.0.0.1", "172.16.0.1"):
            self.assertTrue(valid(net, "a"*36))
        for addr in ("127.0.0.1", "203.0.113.1", "169.254.1.1"):
            self.assertFalse(valid(addr, "a"*36))

    @patch("check.op.open")
    def test_description(self, fetch):
        def device(model, control):
            xml = f"""<device><modelName>{model}</modelName>
              <manufacturer>Mi, Inc.</manufacturer><friendlyName>Test</friendlyName>
              <service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
              <controlURL>{control}</controlURL></service></device>"""
            fetch.return_value = BytesIO(xml.encode())
            return Speaker("10.0.0.1", "a"*36)
        self.assertEqual(device("S12", "/control").name, "Test")
        with self.assertRaises(ValueError):
            device("Unknown", "/control")
        with self.assertRaises(ValueError):
            device("S12", "//203.0.113.1/control")

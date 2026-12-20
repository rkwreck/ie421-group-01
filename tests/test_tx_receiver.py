import contextlib
import io
import json
from pathlib import Path
import socket
import threading
import unittest
from nic_pipeline.tx_receiver import (Response, ResponseTracker, internet_checksum, iter_mem_frames,
                                      listen, listen_ok, main, parse_eth_frame, parse_response_payload,
                                      parse_udp_datagram)

GEN = Path(__file__).resolve().parents[1] / 'FPGA/fixtures/generated'
ETH = json.loads((GEN / 'eth_expected.json').read_text())
UDP = json.loads((GEN / 'udp_expected.json').read_text())
FRAMES = [bytes.fromhex(h) for h in ETH['frames_hex']]


def corrupt(frame, index, xor=0x01):
    data = bytearray(frame)
    data[index] ^= xor
    return bytes(data)


class FrameParsingTests(unittest.TestCase):
    def test_golden_response_frames(self):
        expected = [Response(0x10203040, -42, 7, 'BUY'), Response(0x10203040, -42, 7, 'SELL'),
                    Response(0x10203040, 123, 8, 'SELL')]
        for i, want in enumerate(expected):
            frame = parse_eth_frame(FRAMES[i])
            self.assertEqual(frame.response, want)
            self.assertEqual((frame.ip_id, frame.ttl, frame.dont_fragment, frame.frame_len), (i, 64, True, 60))
            self.assertEqual((frame.src_mac, frame.dst_mac), (ETH['src_mac'], ETH['dst_mac']))
            self.assertEqual((frame.src_ip, frame.dst_ip), (UDP['src_ip'], UDP['dst_ip']))
            self.assertEqual((frame.src_port, frame.dst_port), (40000, 40001))

    def test_every_golden_frame_validates(self):
        for i, raw in enumerate(FRAMES):
            with self.subTest(case=i):
                frame = parse_eth_frame(raw, require_response=False)
                self.assertEqual(frame.frame_len, max(60, 34 + 8 + len(frame.udp_payload)))

    def test_corruption_is_rejected(self):
        good = FRAMES[0]
        cases = {
            'ethertype': corrupt(good, 12),
            'ip version': corrupt(good, 14, 0x10),
            'ip checksum': corrupt(good, 24),
            'ip source address': corrupt(good, 29),
            'udp checksum': corrupt(good, 40),
            'padding': corrupt(good, 59),
            'short frame': good[:59],
            'extra bytes': good + b'\x00',
        }
        for name, frame in cases.items():
            with self.subTest(name=name), self.assertRaises(ValueError):
                parse_eth_frame(frame)

    def test_bad_label_with_valid_checksums(self):
        frame = bytearray(FRAMES[0])
        frame[54:57] = b'BYE'
        frame[40:42] = b'\x00\x00'
        pseudo = frame[26:34] + bytes([0, 17]) + frame[38:40]
        frame[40:42] = internet_checksum(pseudo + frame[34:57]).to_bytes(2, 'big')
        parse_eth_frame(frame, require_response=False)  # checksums are valid
        with self.assertRaisesRegex(ValueError, 'unknown label'):
            parse_eth_frame(frame)

    def test_formatter_datagrams(self):
        for name, label in (('buy_hex', 'BUY'), ('sell_first_hex', 'SELL'), ('sell_hex', 'SELL')):
            _, dst_port, _, response = parse_udp_datagram(bytes.fromhex(UDP[name]), UDP['src_ip'], UDP['dst_ip'])
            self.assertEqual((dst_port, response.label), (40001, label))
        with self.assertRaises(ValueError):
            parse_udp_datagram(bytes.fromhex(UDP['buy_hex']), UDP['src_ip'], '198.51.100.21')

    def test_system_golden_stream(self):
        frames = list(iter_mem_frames(GEN / 'eth_system_expected.mem'))
        self.assertEqual([(f.ip_id, f.response.label) for f in frames], [(0, 'SELL'), (1, 'SELL')])
        self.assertEqual(len(list(iter_mem_frames(GEN / 'eth_out.mem', require_response=False))), len(FRAMES))

    def test_payload_rules(self):
        self.assertEqual(parse_response_payload(bytes(12) + b'HOLD').label, 'HOLD')
        for bad in (bytes(12) + b'BU', bytes(12) + b'MAYBE', bytes(12) + b'\xffUY'):
            with self.subTest(payload=bad), self.assertRaises(ValueError):
                parse_response_payload(bad)
        self.assertEqual(internet_checksum(b'\x45\x00\x00\x1c'), (~0x451c) & 0xFFFF)
        odd = bytearray(b'\x01\x02\x03')
        internet_checksum(odd)
        self.assertEqual(odd, bytearray(b'\x01\x02\x03'))  # caller's buffer untouched


class TrackerTests(unittest.TestCase):
    def test_correlation_latency_and_labels(self):
        tracker = ResponseTracker()
        tracker.expect((1, 10, 100), sent_ns=1_000, label='SELL')
        tracker.expect((1, 11, 101), sent_ns=2_000, label='BUY')
        tracker.expect((2, 10, 102), sent_ns=3_000)
        self.assertEqual(tracker.receive(Response(1, 10, 100, 'SELL'), 6_000)['latency_us'], 5.0)
        self.assertFalse(tracker.receive(Response(1, 11, 101, 'SELL'), 9_000)['label_match'])
        self.assertIsNone(tracker.receive(Response(1, 10, 100, 'SELL'), 9_500))  # duplicate
        self.assertIsNone(tracker.receive(Response(9, 9, 9, 'HOLD'), 9_600))    # never requested
        summary = tracker.summary()
        self.assertEqual((summary['matched'], summary['missing'], summary['duplicates'], summary['unmatched']),
                         (2, 1, 1, 1))
        self.assertEqual((summary['labels_checked'], summary['label_mismatches']), (2, 1))
        self.assertEqual(summary['latency_us']['samples'], 2)
        with self.assertRaises(ValueError):
            tracker.expect((1, 10, 100))

    def test_listen_exit_status(self):
        clean = {'received': 2, 'malformed': 0, 'missing': 0, 'unmatched': 0, 'duplicates': 0, 'label_mismatches': 0}
        self.assertTrue(listen_ok(clean, 2, expected=True))
        # Two packets arrived, but one expected response is missing (the other was duplicated).
        self.assertFalse(listen_ok({**clean, 'missing': 1, 'duplicates': 1}, 2, expected=True))
        self.assertFalse(listen_ok({**clean, 'label_mismatches': 1}, 2, expected=True))
        self.assertFalse(listen_ok({**clean, 'received': 1}, 2, expected=False))
        self.assertTrue(listen_ok({'received': 2, 'malformed': 0}, 2, expected=False))


class SocketTests(unittest.TestCase):
    def test_localhost_listen(self):
        rx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        rx.bind(('127.0.0.1', 0))
        port = rx.getsockname()[1]
        payloads = [bytes.fromhex(UDP[k])[8:] for k in ('buy_hex', 'sell_first_hex', 'sell_hex')]
        tracker = ResponseTracker()
        tracker.expect((0x10203040, -42, 7), label='BUY')
        tracker.expect((0x10203040, 123, 8), label='SELL')

        def send():
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as tx:
                tx.sendto(b'garbage', ('127.0.0.1', port))
                for payload in payloads:
                    tx.sendto(payload, ('127.0.0.1', port))

        thread = threading.Thread(target=send)
        thread.start()
        try:
            received, malformed = listen(count=3, timeout=5, tracker=tracker, sock=rx)
        finally:
            thread.join()
            rx.close()
        self.assertEqual(malformed, 1)
        self.assertEqual([r.label for r, _, _ in received], ['BUY', 'SELL', 'SELL'])
        summary = tracker.summary()
        # SELL for (…,-42,7) shares BUY's key, so it is a duplicate of an already-matched request.
        self.assertEqual((summary['matched'], summary['duplicates'], summary['label_mismatches']), (2, 1, 0))

    def test_decode_cli(self):
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            self.assertEqual(main(['decode', str(GEN / 'eth_system_expected.mem')]), 0)
        rows = [json.loads(line) for line in buffer.getvalue().splitlines()]
        self.assertEqual([r['response']['label'] for r in rows], ['SELL', 'SELL'])


if __name__ == '__main__':
    unittest.main()

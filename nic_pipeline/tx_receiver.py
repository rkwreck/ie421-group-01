"""Host receiver for SmartNIC transmit-path responses. Standard library only.

The FPGA emits Ethernet II / IPv4 / UDP frames whose UDP payload is
12 bytes of big-endian correlation data (packet_seq, signed security_id,
rpt_seq) followed by ASCII BUY, SELL, or HOLD (see FPGA/docs/interface_contract.md).

Three ways in:
  * parse_eth_frame / iter_mem_frames: offline check of raw frames, e.g. the
    simulation goldens or a capture, including every header checksum;
  * parse_udp_datagram: a UDP datagram plus the IPv4 addresses it travelled with;
  * listen: a normal UDP socket on the host, where the OS has already
    stripped and checked the lower layers.
ResponseTracker correlates responses with requests and reports latency and
label agreement against a reference.
"""
import argparse
from dataclasses import dataclass, asdict
import json
from pathlib import Path
import socket
import struct
from time import perf_counter_ns

LABELS = ('BUY', 'SELL', 'HOLD')
CORRELATION = struct.Struct('!IiI')
ETH_HEADER = 14
IPV4_HEADER = 20
UDP_HEADER = 8
ETH_MIN_FRAME = 60
ETHERTYPE_IPV4 = 0x0800
IP_PROTO_UDP = 17


@dataclass(frozen=True)
class Response:
    packet_seq: int
    security_id: int
    rpt_seq: int
    label: str

    @property
    def key(self):
        return (self.packet_seq, self.security_id, self.rpt_seq)


@dataclass(frozen=True)
class Frame:
    dst_mac: str
    src_mac: str
    src_ip: str
    dst_ip: str
    ip_id: int
    ttl: int
    dont_fragment: bool
    src_port: int
    dst_port: int
    frame_len: int
    udp_payload: bytes
    response: Response | None


def internet_checksum(data):
    data = bytes(data)
    if len(data) % 2:
        data += b'\x00'
    total = sum(struct.unpack(f'!{len(data) // 2}H', data))
    while total >> 16:
        total = (total & 0xFFFF) + (total >> 16)
    return (~total) & 0xFFFF


def parse_response_payload(payload):
    """Parse the 12-byte correlation block and label carried in the UDP payload."""
    if len(payload) < CORRELATION.size + 3:
        raise ValueError(f'response payload too short: {len(payload)} bytes')
    packet_seq, security_id, rpt_seq = CORRELATION.unpack_from(payload)
    try:
        label = payload[CORRELATION.size:].decode('ascii')
    except UnicodeDecodeError as exc:
        raise ValueError('label is not ASCII') from exc
    if label not in LABELS:
        raise ValueError(f'unknown label {label!r}')
    return Response(packet_seq, security_id, rpt_seq, label)


def _ip_bytes(address):
    return socket.inet_aton(address) if isinstance(address, str) else struct.pack('!I', address)


def parse_udp_datagram(datagram, src_ip, dst_ip, require_response=True):
    """Validate a UDP datagram (length and pseudo-header checksum).

    Returns (src_port, dst_port, payload, Response or None).
    """
    if len(datagram) < UDP_HEADER:
        raise ValueError('UDP datagram shorter than its header')
    src_port, dst_port, length, checksum = struct.unpack_from('!HHHH', datagram)
    if length != len(datagram):
        raise ValueError(f'UDP length field {length} != datagram length {len(datagram)}')
    if checksum == 0:
        raise ValueError('UDP checksum absent; the SmartNIC always sends one')
    pseudo = _ip_bytes(src_ip) + _ip_bytes(dst_ip) + struct.pack('!BBH', 0, IP_PROTO_UDP, length)
    if internet_checksum(pseudo + datagram) != 0:
        raise ValueError('bad UDP checksum')
    payload = bytes(datagram[UDP_HEADER:])
    response = parse_response_payload(payload) if require_response else None
    return src_port, dst_port, payload, response


def parse_eth_frame(frame, require_response=True):
    """Validate one Ethernet II/IPv4/UDP frame (FCS excluded) and decode it."""
    frame = bytes(frame)
    if len(frame) < ETH_MIN_FRAME:
        raise ValueError(f'frame shorter than {ETH_MIN_FRAME} bytes: {len(frame)}')
    ethertype, = struct.unpack_from('!H', frame, 12)
    if ethertype != ETHERTYPE_IPV4:
        raise ValueError(f'EtherType {ethertype:#06x} is not IPv4')
    ip = frame[ETH_HEADER:ETH_HEADER + IPV4_HEADER]
    if ip[0] != 0x45:
        raise ValueError('expected IPv4 without options (version 4, IHL 5)')
    total_len, ip_id, flags_frag, ttl, proto = struct.unpack_from('!HHHBB', ip, 2)
    if proto != IP_PROTO_UDP:
        raise ValueError(f'IP protocol {proto} is not UDP')
    if flags_frag & 0x3FFF:
        raise ValueError('fragmented IPv4 packets are not expected')
    if internet_checksum(ip) != 0:
        raise ValueError('bad IPv4 header checksum')
    end = ETH_HEADER + total_len
    if total_len < IPV4_HEADER + UDP_HEADER or end > len(frame):
        raise ValueError(f'IPv4 total length {total_len} does not fit the {len(frame)}-byte frame')
    if len(frame) != max(ETH_MIN_FRAME, end):
        raise ValueError('frame has trailing bytes beyond the minimum-size padding')
    if any(frame[end:]):
        raise ValueError('Ethernet padding is not zero')
    src_ip = socket.inet_ntoa(ip[12:16])
    dst_ip = socket.inet_ntoa(ip[16:20])
    src_port, dst_port, payload, response = parse_udp_datagram(
        frame[ETH_HEADER + IPV4_HEADER:end], src_ip, dst_ip, require_response)
    return Frame(frame[0:6].hex(':'), frame[6:12].hex(':'), src_ip, dst_ip, ip_id, ttl,
                 bool(flags_frag & 0x4000), src_port, dst_port, len(frame), payload, response)


def read_mem_bytes(path):
    """Read a $readmemh-style file with one hex byte per line."""
    data = bytearray()
    for line in Path(path).read_text(encoding='ascii').splitlines():
        line = line.split('//')[0].strip()
        if line:
            data.append(int(line, 16))
    return bytes(data)


def iter_frames(stream, require_response=True):
    """Split back-to-back frames using each IPv4 total length."""
    offset = 0
    while offset < len(stream):
        if len(stream) - offset < ETH_HEADER + IPV4_HEADER:
            raise ValueError(f'truncated frame at byte {offset}')
        total_len, = struct.unpack_from('!H', stream, offset + ETH_HEADER + 2)
        size = max(ETH_MIN_FRAME, ETH_HEADER + total_len)
        yield parse_eth_frame(stream[offset:offset + size], require_response)
        offset += size


def iter_mem_frames(path, require_response=True):
    return iter_frames(read_mem_bytes(path), require_response)


def percentile(values, p):
    values = sorted(values)
    position = (len(values) - 1) * p
    lower = int(position)
    upper = min(lower + 1, len(values) - 1)
    return values[lower] + (values[upper] - values[lower]) * (position - lower)


class ResponseTracker:
    """Match responses to requests by (packet_seq, security_id, rpt_seq).

    expect() registers a request with its local monotonic send time and, if
    known, the reference label (e.g. the RTL model's expected output). Latency
    is only reported when both timestamps come from the same host clock.
    """

    def __init__(self):
        self.pending = {}
        self.records = []
        self.unmatched = 0
        self.duplicates = 0
        self._seen = set()

    def expect(self, key, sent_ns=None, label=None):
        key = tuple(key)
        if key in self.pending or key in self._seen:
            raise ValueError(f'request {key} registered twice')
        self.pending[key] = (sent_ns, label)

    def receive(self, response, recv_ns):
        key = response.key
        if key in self._seen:
            self.duplicates += 1
            return None
        if key not in self.pending:
            self.unmatched += 1
            return None
        sent_ns, label = self.pending.pop(key)
        self._seen.add(key)
        record = {**asdict(response), 'recv_ns': recv_ns,
                  'latency_us': None if sent_ns is None else (recv_ns - sent_ns) / 1000,
                  'expected_label': label,
                  'label_match': None if label is None else label == response.label}
        self.records.append(record)
        return record

    def summary(self):
        latencies = [r['latency_us'] for r in self.records if r['latency_us'] is not None]
        checked = [r for r in self.records if r['label_match'] is not None]
        return {
            'matched': len(self.records),
            'missing': len(self.pending),
            'unmatched': self.unmatched,
            'duplicates': self.duplicates,
            'labels_checked': len(checked),
            'label_mismatches': sum(not r['label_match'] for r in checked),
            'latency_us': None if not latencies else {
                'p50': percentile(latencies, 0.50), 'p95': percentile(latencies, 0.95),
                'p99': percentile(latencies, 0.99), 'samples': len(latencies)},
        }


def listen(bind='127.0.0.1', port=40001, count=1, timeout=5.0, tracker=None, sock=None):
    """Receive `count` responses on a UDP socket. Malformed payloads are counted, not fatal."""
    own = sock is None
    if own:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.bind((bind, port))
    sock.settimeout(timeout)
    received, malformed = [], 0
    try:
        while len(received) < count:
            try:
                payload, peer = sock.recvfrom(2048)
            except socket.timeout:
                break
            recv_ns = perf_counter_ns()
            try:
                response = parse_response_payload(payload)
            except ValueError:
                malformed += 1
                continue
            received.append((response, recv_ns, peer))
            if tracker is not None:
                tracker.receive(response, recv_ns)
    finally:
        if own:
            sock.close()
    return received, malformed


def load_expected(path):
    """JSONL rows: {"packet_seq", "security_id", "rpt_seq", "label"}."""
    rows = []
    for line in Path(path).read_text(encoding='utf-8').splitlines():
        if line.strip():
            row = json.loads(line)
            rows.append(((row['packet_seq'], row['security_id'], row['rpt_seq']), row.get('label')))
    return rows


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest='command', required=True)
    dec = sub.add_parser('decode', help='validate and decode frames from a .mem byte file')
    dec.add_argument('mem')
    dec.add_argument('--raw', action='store_true', help='do not require the response payload format')
    lis = sub.add_parser('listen', help='receive responses on a UDP socket')
    lis.add_argument('--bind', default='127.0.0.1')
    lis.add_argument('--port', type=int, default=40001)
    lis.add_argument('--count', type=int, default=1)
    lis.add_argument('--timeout', type=float, default=5.0)
    lis.add_argument('--expect', help='JSONL of expected responses for correlation and label checks')
    lis.add_argument('--out', help='directory for responses.jsonl and summary.json')
    args = parser.parse_args(argv)

    if args.command == 'decode':
        for frame in iter_mem_frames(args.mem, require_response=not args.raw):
            row = asdict(frame)
            row['udp_payload'] = frame.udp_payload.hex()
            print(json.dumps(row))
        return 0

    tracker = ResponseTracker()
    if args.expect:
        for key, label in load_expected(args.expect):
            tracker.expect(key, label=label)
    received, malformed = listen(args.bind, args.port, args.count, args.timeout, tracker)
    summary = {'received': len(received), 'malformed': malformed}
    if args.expect:
        summary.update(tracker.summary())
    rows = [{**asdict(r), 'recv_ns': t, 'peer': f'{p[0]}:{p[1]}'} for r, t, p in received]
    if args.out:
        out = Path(args.out)
        out.mkdir(parents=True, exist_ok=True)
        (out / 'responses.jsonl').write_text(''.join(json.dumps(r) + '\n' for r in rows))
        (out / 'summary.json').write_text(json.dumps(summary, indent=2) + '\n')
    else:
        for row in rows:
            print(json.dumps(row))
    print(json.dumps(summary))
    return 0 if listen_ok(summary, args.count, bool(args.expect)) else 1


def listen_ok(summary, count, expected):
    """Success means every requested response arrived, well formed and, with
    --expect, each expected response exactly once with the reference label."""
    ok = summary['received'] == count and summary['malformed'] == 0
    if expected:
        ok = ok and all(summary[k] == 0 for k in ('missing', 'unmatched', 'duplicates', 'label_mismatches'))
    return ok


if __name__ == '__main__':
    raise SystemExit(main())

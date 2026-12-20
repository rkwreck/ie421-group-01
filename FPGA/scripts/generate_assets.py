#!/usr/bin/env python3
"""Generate schema-audited CME fixtures, restricted tokenizer vectors, and UDP goldens."""
from __future__ import annotations

import hashlib
import json
import struct
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "schema" / "mdp3_templates_subset_v13.xml"
TOK = ROOT / "artifacts" / "model" / "tok512.bin"
OUT = ROOT / "fixtures" / "generated"


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def audit_schema() -> dict:
    root = ET.parse(SCHEMA).getroot()
    ns = {"s": "http://www.fixprotocol.org/ns/simple/1.0"}
    msg = next(m for m in root.findall("s:message", ns) if m.attrib["id"] == "46")
    # CME's file prefixes message elements with ns2 but leaves nested fields/groups
    # unprefixed; ElementTree therefore represents those children with no namespace.
    groups = msg.findall("group")
    assert root.attrib["id"] == "1" and root.attrib["version"] == "13"
    assert root.attrib["byteOrder"] == "littleEndian"
    assert msg.attrib["blockLength"] == "11"
    assert groups[0].attrib["blockLength"] == "32"
    assert groups[1].attrib["blockLength"] == "24"
    fields = {f.attrib["name"]: int(f.attrib.get("offset", "0")) for f in groups[0]}
    expected = {"MDEntryPx": 0, "MDEntrySize": 8, "SecurityID": 12,
                "RptSeq": 16, "NumberOfOrders": 20, "MDPriceLevel": 24,
                "MDUpdateAction": 25, "MDEntryType": 26, "TradeableSize": 27}
    assert fields == expected
    return {
        "schema_id": 1, "version": 13, "description": root.attrib["description"],
        "template_id": 46, "root_block_length": 11,
        "mbp_block_length": 32, "mbo_block_length": 24,
        "price_exponent": -9, "schema_subset_sha256": sha256(SCHEMA),
        "field_offsets": fields,
    }


def entry(price: int, qty: int, sec: int, rpt: int, orders: int,
          level: int, action: int, kind: str) -> bytes:
    b = bytearray(32)
    struct.pack_into("<q", b, 0, price)
    struct.pack_into("<i", b, 8, qty)
    struct.pack_into("<i", b, 12, sec)
    struct.pack_into("<I", b, 16, rpt)
    struct.pack_into("<i", b, 20, orders)
    b[24] = level
    b[25] = action
    b[26] = ord(kind)
    struct.pack_into("<i", b, 27, 0x7FFFFFFF)
    return bytes(b)


def book_message(entries: list[bytes], order_count: int = 1) -> bytes:
    root = struct.pack("<QB", 1_700_000_000_000_000_000, 0) + b"\x00\x00"
    mbp = struct.pack("<HB", 32, len(entries)) + b"".join(entries)
    order_dim = bytearray(8)
    struct.pack_into("<H", order_dim, 0, 24)
    order_dim[7] = order_count
    orders = bytearray(24 * order_count)
    if order_count:
        struct.pack_into("<Q", orders, 0, 0x1122334455667788)
        struct.pack_into("<Q", orders, 8, 99)
        struct.pack_into("<i", orders, 16, 5)
        orders[20] = 0
        orders[21] = 0
    body = root + mbp + bytes(order_dim) + bytes(orders)
    size = 10 + len(body)
    return struct.pack("<HHHHH", size, 11, 46, 1, 13) + body


def make_fixture() -> tuple[bytes, list[dict]]:
    unknown = struct.pack("<HHHHH", 10, 0, 12, 1, 13)
    rows = [
        (-123456789, 10, -42, 7, 3, 1, 0, "0"),
        (987654321, 20, 123, 8, 4, 2, 1, "1"),
        (111, 1, 5, 9, 1, 1, 0, "E"),  # well-formed implied entry: skipped
    ]
    packet = struct.pack("<IQ", 0x10203040, 1_700_000_000_000_000_111)
    packet += unknown + book_message([entry(*r) for r in rows], order_count=1)
    decoded = [
        {"price_mantissa": r[0], "price_exponent": -9, "quantity": r[1],
         "security_id": r[2], "rpt_seq": r[3], "number_of_orders": r[4],
         "price_level": r[5], "update_action": r[6], "entry_type": r[7],
         "packet_seq": 0x10203040}
        for r in rows[:2]
    ]
    return packet, decoded


def make_burst_fixture() -> bytes:
    rows = [entry(100_000_000 + i, 10 + i, 1000 + i, 200 + i,
                  1 + i, 1 + (i % 10), i % 3, "0" if i % 2 == 0 else "1")
            for i in range(6)]
    packet = struct.pack("<IQ", 0x55667788, 1_700_000_000_000_000_222)
    packet += struct.pack("<HHHHH", 10, 0, 12, 1, 13)
    packet += book_message(rows, order_count=0)
    return packet


def load_vocab() -> tuple[list[bytes], list[float]]:
    toks, scores = [], []
    with TOK.open("rb") as f:
        max_len = struct.unpack("<i", f.read(4))[0]
        assert max_len == 7
        for _ in range(512):
            scores.append(struct.unpack("<f", f.read(4))[0])
            n = struct.unpack("<i", f.read(4))[0]
            toks.append(f.read(n))
        assert not f.read(1)
    assert all(toks[i + 3] == f"<0x{i:02X}>".encode() for i in range(256))
    return toks, scores


def restricted_prompt(price: int, qty: int, side: str, level: int,
                      action: str, orders: int) -> str:
    return ("Classify A=BUY B=SELL C=HOLD;"
            f"P={price}e-9;Q={qty};S={side};L={level};X={action};O={orders};A=")


def restricted_ids(text: str) -> list[int]:
    raw = text.encode("ascii")
    return [1] + [b + 3 for b in raw]


def checksum_udp(src_ip: int, dst_ip: int, src_port: int, dst_port: int,
                 seq: int, sec: int, rpt: int, label: bytes) -> bytes:
    payload = struct.pack("!IiI", seq, sec, rpt) + label
    length = 8 + len(payload)
    udp = bytearray(struct.pack("!HHHH", src_port, dst_port, length, 0) + payload)
    pseudo = struct.pack("!IIBBH", src_ip, dst_ip, 0, 17, length)
    data = pseudo + udp
    if len(data) & 1:
        data += b"\x00"
    total = sum((data[i] << 8) | data[i + 1] for i in range(0, len(data), 2))
    while total >> 16:
        total = (total & 0xFFFF) + (total >> 16)
    csum = (~total) & 0xFFFF
    if csum == 0:
        csum = 0xFFFF
    struct.pack_into("!H", udp, 6, csum)
    return bytes(udp)


def write_mem(path: Path, data: bytes) -> None:
    path.write_text("".join(f"{b:02x}\n" for b in data), encoding="ascii")


# Transmit-path framing goldens (eth_ipv4_tx_framer). Locally administered MACs.
ETH_SRC_MAC = bytes.fromhex("020000000001")
ETH_DST_MAC = bytes.fromhex("020000000002")
IP_TTL = 64
ETH_MIN_FRAME = 60  # minimum Ethernet frame length excluding the 4-byte FCS


def udp_datagram(src_ip: int, dst_ip: int, src_port: int, dst_port: int,
                 payload: bytes) -> bytes:
    """Generic RFC 768 datagram with pseudo-header checksum (zero mapped to 0xffff)."""
    length = 8 + len(payload)
    udp = bytearray(struct.pack("!HHHH", src_port, dst_port, length, 0) + payload)
    data = struct.pack("!IIBBH", src_ip, dst_ip, 0, 17, length) + bytes(udp)
    if len(data) & 1:
        data += b"\x00"
    total = sum((data[i] << 8) | data[i + 1] for i in range(0, len(data), 2))
    while total >> 16:
        total = (total & 0xFFFF) + (total >> 16)
    csum = (~total) & 0xFFFF
    struct.pack_into("!H", udp, 6, csum or 0xFFFF)
    return bytes(udp)


def ipv4_header_checksum(header: bytes) -> int:
    total = sum((header[i] << 8) | header[i + 1] for i in range(0, len(header), 2))
    while total >> 16:
        total = (total & 0xFFFF) + (total >> 16)
    return (~total) & 0xFFFF


def eth_frame(udp: bytes, src_ip: int, dst_ip: int, ip_id: int,
              src_mac: bytes = ETH_SRC_MAC, dst_mac: bytes = ETH_DST_MAC) -> bytes:
    """Ethernet II + IPv4 (no options, DF set) around a UDP datagram, zero-padded to 60 bytes."""
    ip = bytearray(struct.pack("!BBHHHBBHII", 0x45, 0, 20 + len(udp), ip_id & 0xFFFF,
                               0x4000, IP_TTL, 17, 0, src_ip, dst_ip))
    struct.pack_into("!H", ip, 10, ipv4_header_checksum(ip))
    frame = dst_mac + src_mac + b"\x08\x00" + bytes(ip) + udp
    return frame + bytes(max(0, ETH_MIN_FRAME - len(frame)))


def write_eth_goldens(buy: bytes, sell_first: bytes, sell: bytes,
                      src_ip: int, dst_ip: int) -> int:
    """Framer test vectors: case i is framed with IPv4 identification i.

    Cases 0-2 are the exact udp_formatter goldens (BUY, SELL, SELL), so a
    formatter->framer chain test can reuse the first three expected frames.
    The rest cover every length residue mod 8, the 60-byte padding boundary,
    multi-beat payloads, and the largest datagram allowed by a 1500-byte MTU.
    """
    cases = [buy, sell_first, sell]
    for size in (0, 17, 18, 19, 21, 22, 23, 24, 25, 53, 92, 1472):
        payload = bytes((i * 37 + size) & 0xFF for i in range(size))
        cases.append(udp_datagram(src_ip, dst_ip, 40000, 40001, payload))
    frames = [eth_frame(udp, src_ip, dst_ip, i) for i, udp in enumerate(cases)]
    write_mem(OUT / "eth_in.mem", b"".join(cases))
    write_mem(OUT / "eth_out.mem", b"".join(frames))
    (OUT / "eth_in_lens.mem").write_text("".join(f"{len(c):04x}\n" for c in cases), encoding="ascii")
    (OUT / "eth_out_lens.mem").write_text("".join(f"{len(f):04x}\n" for f in frames), encoding="ascii")
    (OUT / "eth_case_count.txt").write_text(f"{len(cases)}\n", encoding="ascii")
    # End-to-end system goldens: the real CME fixture yields SELL then SELL,
    # framed with IPv4 identification 0 and 1 after reset.
    system = eth_frame(sell_first, src_ip, dst_ip, 0) + eth_frame(sell, src_ip, dst_ip, 1)
    write_mem(OUT / "eth_system_expected.mem", system)
    (OUT / "eth_expected.json").write_text(json.dumps({
        "src_mac": ETH_SRC_MAC.hex(":"), "dst_mac": ETH_DST_MAC.hex(":"),
        "ip_ttl": IP_TTL, "ip_flags": "DF", "ip_id": "case index, starting at 0",
        "frames_hex": [f.hex() for f in frames]}, indent=2) + "\n")
    return len(cases)


def udp_goldens() -> tuple[int, int, bytes, bytes, bytes]:
    src_ip, dst_ip = 0xC000020A, 0xC6336414
    buy = checksum_udp(src_ip, dst_ip, 40000, 40001, 0x10203040, -42, 7, b"BUY")
    sell_first = checksum_udp(src_ip, dst_ip, 40000, 40001, 0x10203040, -42, 7, b"SELL")
    sell = checksum_udp(src_ip, dst_ip, 40000, 40001, 0x10203040, 123, 8, b"SELL")
    return src_ip, dst_ip, buy, sell_first, sell


def eth_only() -> None:
    """Regenerate only the transmit-path framing goldens; no tokenizer download needed."""
    OUT.mkdir(parents=True, exist_ok=True)
    src_ip, dst_ip, buy, sell_first, sell = udp_goldens()
    print(f"ETH_ASSET_PASS cases={write_eth_goldens(buy, sell_first, sell, src_ip, dst_ip)}")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    schema = audit_schema()
    packet, decoded = make_fixture()
    malformed = packet[:-1]
    write_mem(OUT / "cme_valid.mem", packet)
    write_mem(OUT / "cme_truncated.mem", malformed)
    (OUT / "cme_valid.bin").write_bytes(packet)
    (OUT / "expected_records.json").write_text(json.dumps(decoded, indent=2) + "\n")
    burst = make_burst_fixture()
    write_mem(OUT / "cme_burst.mem", burst)
    (OUT / "cme_burst_count.txt").write_text(str(len(burst)) + "\n", encoding="ascii")

    toks, _ = load_vocab()
    labels = {name: toks.index(name.encode()) for name in ("A", "B", "C")}
    vectors = []
    for values in [
        (-123456789, 10, "B", 1, "N", 3),
        (987654321, 20, "O", 2, "C", 4),
        (0, 0, "B", 255, "D", 0),
        (-(1 << 63), -2147483648, "O", 1, "N", 2147483647),
    ]:
        text = restricted_prompt(*values)
        ids = restricted_ids(text)
        assert len(ids) <= 192
        vectors.append({"fields": values, "text": text, "ids": ids})
    tokenizer = {
        "mode": "restricted-byte-fallback-v1", "bos_token_id": 1,
        "byte_token_offset": 3, "vocab_size": 512,
        "tok512_sha256": sha256(TOK), "label_token_ids": labels,
        "tie_policy": "A then B then C", "vectors": vectors,
    }
    (OUT / "tokenizer_config.json").write_text(json.dumps(tokenizer, indent=2) + "\n")
    (OUT / "prompt0_tokens.mem").write_text(
        "".join(f"{token:03x}\n" for token in vectors[0]["ids"]), encoding="ascii")
    (OUT / "prompt0_count.txt").write_text(str(len(vectors[0]["ids"])) + "\n", encoding="ascii")
    (OUT / "prompt1_tokens.mem").write_text(
        "".join(f"{token:03x}\n" for token in vectors[1]["ids"]), encoding="ascii")
    (OUT / "prompt1_count.txt").write_text(str(len(vectors[1]["ids"])) + "\n", encoding="ascii")
    (OUT / "schema_audit.json").write_text(json.dumps(schema, indent=2) + "\n")

    src_ip, dst_ip, buy, sell_first, sell = udp_goldens()
    write_mem(OUT / "udp_buy.mem", buy)
    write_mem(OUT / "udp_sell_first.mem", sell_first)
    write_mem(OUT / "udp_sell.mem", sell)
    (OUT / "udp_expected.json").write_text(json.dumps({
        "src_ip": "192.0.2.10", "dst_ip": "198.51.100.20",
        "src_port": 40000, "dst_port": 40001,
        "buy_hex": buy.hex(), "sell_first_hex": sell_first.hex(),
        "sell_hex": sell.hex()}, indent=2) + "\n")
    eth_cases = write_eth_goldens(buy, sell_first, sell, src_ip, dst_ip)
    print(f"ETH_ASSET_PASS cases={eth_cases}")
    print(f"ASSET_PASS packet_bytes={len(packet)} decoded={len(decoded)} "
          f"labels={labels} schema_sha256={schema['schema_subset_sha256']}")


if __name__ == "__main__":
    import sys
    eth_only() if "--eth-only" in sys.argv[1:] else main()

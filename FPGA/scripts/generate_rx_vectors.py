#!/usr/bin/env python3
"""Generate independent Ethernet/IPv4/UDP RX fixtures and expected results."""
from __future__ import annotations

import json
import random
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "fixtures" / "generated"
SLOT = 1520
PAYLOAD_SLOT = 1472


def checksum(data: bytes) -> int:
    if len(data) & 1:
        data += b"\0"
    total = 0
    for index in range(0, len(data), 2):
        total += (data[index] << 8) | data[index + 1]
    while total >> 16:
        total = (total & 0xFFFF) + (total >> 16)
    return (~total) & 0xFFFF


def checksum_alt(data: bytes) -> int:
    """Struct-based cross-check, intentionally separate from checksum()."""
    if len(data) & 1:
        data += b"\0"
    words = struct.unpack(f"!{len(data)//2}H", data)
    total = sum(words)
    total = (total & 0xFFFF) + (total >> 16)
    total = (total & 0xFFFF) + (total >> 16)
    return (~total) & 0xFFFF


def ip_checksum(header: bytes) -> int:
    assert checksum(header) == checksum_alt(header)
    return checksum(header)


def udp_checksum(src_ip: int, dst_ip: int, datagram: bytes) -> int:
    pseudo = struct.pack("!IIBBH", src_ip, dst_ip, 0, 17, len(datagram))
    value = checksum(pseudo + datagram)
    assert value == checksum_alt(pseudo + datagram)
    return 0xFFFF if value == 0 else value


def response_udp(seq: int, security_id: int, rpt_seq: int, label: bytes) -> bytes:
    src_ip, dst_ip = 0xC000020A, 0xC6336414
    payload = struct.pack("!IiI", seq, security_id, rpt_seq) + label
    datagram = bytearray(struct.pack("!HHHH", 40000, 40001, 8 + len(payload), 0) + payload)
    struct.pack_into("!H", datagram, 6, udp_checksum(src_ip, dst_ip, bytes(datagram)))
    return bytes(datagram)


def make_frame(payload: bytes, *, src_ip: int = 0xC0000201,
               dst_ip: int = 0xE0000101, src_port: int = 5000,
               dst_port: int = 6000, udp_checksum_enabled: bool = True,
               dscp_ecn: int = 0, flags_fragment: int = 0x4000,
               ttl: int = 64, protocol: int = 17,
               dst_mac: bytes = bytes.fromhex("01005e010203"),
               pad_byte: int = 0xA5) -> bytes:
    udp_len = 8 + len(payload)
    udp = bytearray(struct.pack("!HHHH", src_port, dst_port, udp_len, 0) + payload)
    if udp_checksum_enabled:
        struct.pack_into("!H", udp, 6, udp_checksum(src_ip, dst_ip, bytes(udp)))
    total_len = 20 + len(udp)
    ip = bytearray(struct.pack("!BBHHHBBHII", 0x45, dscp_ecn, total_len,
                               0x1234, flags_fragment, ttl, protocol, 0,
                               src_ip, dst_ip))
    struct.pack_into("!H", ip, 10, ip_checksum(bytes(ip)))
    frame = bytearray(dst_mac + bytes.fromhex("021122334455") + b"\x08\x00" + ip + udp)
    frame.extend(bytes([pad_byte]) * max(0, 60 - len(frame)))
    return bytes(frame)


def set_ip_field(frame: bytes, offset: int, value: bytes) -> bytes:
    result = bytearray(frame)
    result[14 + offset:14 + offset + len(value)] = value
    result[24:26] = b"\0\0"
    result[24:26] = struct.pack("!H", ip_checksum(bytes(result[14:34])))
    return bytes(result)


def make_ihl6(payload: bytes) -> bytes:
    src_ip, dst_ip = 0xC0000201, 0xE0000101
    udp = bytearray(struct.pack("!HHHH", 5000, 6000, 8 + len(payload), 0) + payload)
    struct.pack_into("!H", udp, 6, udp_checksum(src_ip, dst_ip, bytes(udp)))
    options = bytes.fromhex("01010100")
    ip = bytearray(struct.pack("!BBHHHBBHII", 0x46, 0, 24 + len(udp), 0x1234,
                               0x4000, 64, 17, 0, src_ip, dst_ip) + options)
    struct.pack_into("!H", ip, 10, ip_checksum(bytes(ip)))
    frame = bytearray(bytes.fromhex("01005e0102030211223344550800") + ip + udp)
    frame.extend(b"\xA5" * max(0, 60 - len(frame)))
    return bytes(frame)


def recompute_udp(frame: bytes, declared_len: int | None = None) -> bytes:
    result = bytearray(frame)
    udp_len = declared_len if declared_len is not None else struct.unpack_from("!H", result, 38)[0]
    result[40:42] = b"\0\0"
    src_ip, dst_ip = struct.unpack_from("!II", result, 26)
    pseudo = struct.pack("!IIBBH", src_ip, dst_ip, 0, 17, udp_len)
    value = checksum(pseudo + bytes(result[34:34 + udp_len]))
    struct.pack_into("!H", result, 40, 0xFFFF if value == 0 else value)
    return bytes(result)


def write_mem(path: Path, values: list[int], width: int) -> None:
    digits = (width + 3) // 4
    path.write_text("".join(f"{value:0{digits}x}\n" for value in values), encoding="ascii")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    known = bytearray.fromhex("450000730000400040110000c0a80001c0a800c7")
    assert ip_checksum(bytes(known)) == 0xB861

    cases: list[dict] = []

    def add(name: str, frame: bytes, accept: bool, payload: bytes = b"",
            stream_mode: int = 0, tuser_mode: int = 0) -> None:
        cases.append({"name": name, "frame": frame, "accept": accept,
                      "payload": payload if accept else b"",
                      "stream_mode": stream_mode, "tuser_mode": tuser_mode})

    for length in range(1, 20):
        payload = bytes(((length * 17 + i * 29) & 0xFF) for i in range(length))
        add(f"payload_{length}", make_frame(payload, pad_byte=0x80 + length), True, payload)
    cme = (OUT / "cme_valid.bin").read_bytes()
    add("cme_174", make_frame(cme), True, cme)
    mtu = bytes((i * 37 + 11) & 0xFF for i in range(1472))
    add("mtu_1472", make_frame(mtu), True, mtu)
    zero_sum = b""
    for value in range(65536):
        candidate = b"ZC" + value.to_bytes(2, "big")
        frame = make_frame(candidate)
        if frame[40:42] == b"\xff\xff":
            zero_sum = candidate
            break
    assert zero_sum
    add("udp_computed_zero", make_frame(zero_sum), True, zero_sum)
    add("udp_checksum_disabled", make_frame(b"disabled", udp_checksum_enabled=False), True, b"disabled")
    add("source_port_zero", make_frame(b"portzero", src_port=0), True, b"portzero")
    add("dscp_df_clear", make_frame(b"dscp", dscp_ecn=0xAB, flags_fragment=0), True, b"dscp")
    add("broadcast_mac", make_frame(b"broadcast", dst_mac=b"\xff" * 6), True, b"broadcast")

    base = make_frame(b"negative-case")
    add("arp", base[:12] + b"\x08\x06" + base[14:], False)
    add("ipv6", base[:12] + b"\x86\xdd" + base[14:], False)
    add("vlan_8100", base[:12] + b"\x81\x00" + base[14:], False)
    add("vlan_88a8", base[:12] + b"\x88\xa8" + base[14:], False)
    add("runt", base[:40], False)
    add("terminal_mac_error", base, False, tuser_mode=1)
    add("early_mac_error", base, False, tuser_mode=2)
    add("sparse_final_keep", base, False, stream_mode=1)
    add("zero_final_keep", base, False, stream_mode=2)
    add("partial_nonfinal_keep", base, False, stream_mode=3)
    add("wrong_version", set_ip_field(base, 0, b"\x65"), False)
    add("ihl_too_small", set_ip_field(base, 0, b"\x44"), False)
    add("ihl_options", make_ihl6(b"options"), False)
    add("protocol_tcp", make_frame(b"proto", protocol=6), False)
    add("ttl_zero", make_frame(b"ttl", ttl=0), False)
    add("reserved_flag", make_frame(b"reserved", flags_fragment=0x8000), False)
    add("more_fragments", make_frame(b"fragment", flags_fragment=0x2000), False)
    add("fragment_offset", make_frame(b"fragment", flags_fragment=1), False)
    bad_ip = bytearray(base); bad_ip[24] ^= 1
    add("bad_ip_checksum", bytes(bad_ip), False)
    add("ip_total_too_small", set_ip_field(base, 2, struct.pack("!H", 27)), False)
    add("ip_total_too_large", set_ip_field(base, 2, struct.pack("!H", 1501)), False)
    add("ip_announced_beyond_frame", set_ip_field(base, 2, struct.pack("!H", 100)), False)
    udp_short = bytearray(base); struct.pack_into("!H", udp_short, 38, 7)
    add("udp_length_too_small", bytes(udp_short), False)
    udp_long = bytearray(base); struct.pack_into("!H", udp_long, 38, 200)
    add("udp_length_too_large", bytes(udp_long), False)
    declared = 8 + len(b"negative-case") - 1
    udp_opts = bytearray(base); struct.pack_into("!H", udp_opts, 38, declared)
    add("udp_options_area", recompute_udp(bytes(udp_opts), declared), False)
    add("empty_udp", make_frame(b""), False)
    bad_udp = bytearray(base); bad_udp[41] ^= 1
    add("bad_udp_checksum", bytes(bad_udp), False)
    corrupt_payload = bytearray(base); corrupt_payload[42] ^= 0x80
    add("corrupt_payload", bytes(corrupt_payload), False)
    corrupt_last = bytearray(base)
    corrupt_last[42 + len(b"negative-case") - 1] ^= 0x01
    add("corrupt_last_payload_byte", bytes(corrupt_last), False)
    add("excess_trailing_byte", base + b"\x55", False)
    oversize = make_frame(mtu) + b"\x55"
    add("oversize", oversize, False)

    rng = random.Random(0x421)
    for index in range(3):
        payload = rng.randbytes(rng.randrange(60, 1473))
        frame = make_frame(payload, src_ip=0xC6336401 + index,
                           dst_ip=0xEF101001 + index,
                           src_port=32000 + index, dst_port=12000 + index)
        broken = bytearray(frame)
        broken[42 + rng.randrange(len(payload))] ^= 0x10
        add(f"random_bad_{index}", bytes(broken), False)
        add(f"random_good_{index}", frame, True, payload)

    assert len(cases) <= 64
    flat_frames: list[int] = []
    flat_expected: list[int] = []
    frame_lengths: list[int] = []
    payload_lengths: list[int] = []
    accepts: list[int] = []
    stream_modes: list[int] = []
    tuser_modes: list[int] = []
    src_ips: list[int] = []
    dst_ips: list[int] = []
    src_ports: list[int] = []
    dst_ports: list[int] = []
    manifest = []
    for index, case in enumerate(cases):
        frame = case.pop("frame")
        payload = case.pop("payload")
        assert len(frame) <= SLOT and len(payload) <= PAYLOAD_SLOT
        flat_frames.extend(frame + bytes(SLOT - len(frame)))
        flat_expected.extend(payload + bytes(PAYLOAD_SLOT - len(payload)))
        frame_lengths.append(len(frame)); payload_lengths.append(len(payload))
        accepts.append(int(case["accept"])); stream_modes.append(case["stream_mode"])
        tuser_modes.append(case["tuser_mode"])
        src_ip, dst_ip, src_port, dst_port = struct.unpack_from("!IIHH", frame, 26) if case["accept"] else (0, 0, 0, 0)
        src_ips.append(src_ip); dst_ips.append(dst_ip)
        src_ports.append(src_port); dst_ports.append(dst_port)
        manifest.append({"index": index, "frame_len": len(frame),
                         "payload_len": len(payload), **case})

    write_mem(OUT / "rx_frames.mem", flat_frames, 8)
    write_mem(OUT / "rx_first_frame.mem", flat_frames[:frame_lengths[0]], 8)
    write_mem(OUT / "rx_expected_payloads.mem", flat_expected, 8)
    write_mem(OUT / "rx_frame_lengths.mem", frame_lengths, 16)
    write_mem(OUT / "rx_payload_lengths.mem", payload_lengths, 16)
    write_mem(OUT / "rx_accepts.mem", accepts, 1)
    write_mem(OUT / "rx_stream_modes.mem", stream_modes, 2)
    write_mem(OUT / "rx_tuser_modes.mem", tuser_modes, 2)
    write_mem(OUT / "rx_src_ips.mem", src_ips, 32)
    write_mem(OUT / "rx_dst_ips.mem", dst_ips, 32)
    write_mem(OUT / "rx_src_ports.mem", src_ports, 16)
    write_mem(OUT / "rx_dst_ports.mem", dst_ports, 16)
    (OUT / "rx_case_count.txt").write_text(f"{len(cases)}\n", encoding="ascii")
    (OUT / "rx_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="ascii")

    cme_frame = make_frame(cme)
    burst = bytes(int(line, 16) for line in (OUT / "cme_burst.mem").read_text().split())
    burst_frame = make_frame(burst)
    write_mem(OUT / "rx_cme_frame.mem", list(cme_frame), 8)
    write_mem(OUT / "rx_cme_bad_frame.mem", list(set_ip_field(cme_frame, 9, b"\x06")), 8)
    write_mem(OUT / "rx_burst_frame.mem", list(burst_frame), 8)
    mock_expected = b"".join(response_udp(0x55667788, 1000 + i, 200 + i, b"SELL")
                             for i in range(6))
    write_mem(OUT / "rx_mock_expected.mem", list(mock_expected), 8)
    (OUT / "rx_cme_frame_len.txt").write_text(f"{len(cme_frame)}\n", encoding="ascii")
    (OUT / "rx_burst_frame_len.txt").write_text(f"{len(burst_frame)}\n", encoding="ascii")
    print(f"RX_VECTOR_PASS cases={len(cases)} accept={sum(accepts)} drop={len(cases)-sum(accepts)} "
          f"known_ip_checksum=0xb861 cme_frame={len(cme_frame)} mtu_frame={len(oversize)-1}")


if __name__ == "__main__":
    main()

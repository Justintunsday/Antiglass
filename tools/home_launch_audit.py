"""Read launch spring defaults from the two documented iPhone 12 SpringBoard images."""
import argparse
from dataclasses import dataclass
import json
import math
from pathlib import Path
import struct


@dataclass(frozen=True)
class Profile:
    version: str
    damping: int
    center: int
    edge: int
    impulse: int
    portrait_offset: int
    medium: int
    large: int


# LC_UUID selects a known image. Locations are unslid addresses, in order:
# constant-pool entries, then MOVZ W2 sites just before the two widget setters.
PROFILES = {
    "9b1733ceb8da38078bcfec0103d41ddc": Profile(
        "14.7.1 (18G82)", 0x1A65228A8, 0x1A6522790, 0x1A6522948,
        0x1A65229D8, 0x1A6523388, 0x1A5F9323C, 0x1A5F93250),
    "41a13ba5dbb93781a21b60e52d96fa18": Profile(
        "18.5 (22F76)", 0x1D93732F8, 0x1D9372FC0, 0x1D93733A0,
        0x1D9373460, 0x1D93737D8, 0x1D8A793BC, 0x1D8A793C8),
}


def text_segment(data):
    if len(data) < 32:
        raise ValueError("Missing Mach-O header")
    magic, cpu, _, kind, count, extent, _, _ = struct.unpack_from("<8I", data)
    if (magic, cpu, kind) != (0xFEEDFACF, 0x0100000C, 6) or extent > len(data) - 32:
        raise ValueError("Expected an extracted thin arm64 SpringBoard framework")
    pos, end = 32, 32 + extent
    uuid = segment = None
    for _ in range(count):
        if pos + 8 > end:
            raise ValueError("Truncated load command")
        cmd, size = struct.unpack_from("<II", data, pos)
        if size < 8 or size % 8 or pos + size > end:
            raise ValueError("Invalid load command size")
        if cmd == 0x1B:  # LC_UUID
            if uuid is not None or size != 24:
                raise ValueError("Invalid LC_UUID")
            uuid = data[pos+8:pos+24].hex()
        elif cmd == 0x19:  # LC_SEGMENT_64
            if size < 72:
                raise ValueError("Truncated segment")
            name, address, vmsize, offset, length = struct.unpack_from("<16sQQQQ", data, pos + 8)
            if name.rstrip(b"\0") == b"__TEXT":
                if segment is not None or length > vmsize or offset + length > len(data):
                    raise ValueError("Invalid __TEXT mapping")
                segment = (address, offset, length)
        pos += size
    if pos != end or segment is None or not uuid:
        raise ValueError("Missing or inconsistent image metadata")
    return uuid, segment


def audit(data, height=844.0, y=473.0):
    uuid, (base, start, size) = text_segment(data)
    if uuid not in PROFILES:
        raise ValueError("Unsupported SpringBoard UUID. Use iPhone13,2 18G82 or 22F76.")
    profile = PROFILES[uuid]

    def read(addr, fmt):
        if addr < base or addr + struct.calcsize(fmt) > base + size:
            raise ValueError("Expected address outside __TEXT")
        return struct.unpack_from(fmt, data, start + addr - base)[0]

    def flag(addr):
        word = read(addr, "<I")
        # Single 32-bit MOVZ, destination w2, immediate either 0 or 1.
        if word & ~0x20 != 0x52800002:
            raise ValueError("Unexpected widget argument instruction")
        return bool(word & 0x20)

    damping, center, edge, impulse, offset = [
        read(addr, "<d") for addr in (profile.damping, profile.center, profile.edge,
                                      profile.impulse, profile.portrait_offset)]
    if any(not math.isfinite(n) or n <= 0 for n in (damping, center, edge, impulse, offset)):
        raise ValueError("Invalid spring constant or portrait offset")
    if not math.isfinite(height) or not math.isfinite(y) or not (height > offset and 0 <= y <= height):
        raise ValueError("Invalid portrait height or source center")
    weight = (2 * (y - offset) / (height - offset) - 1) ** 2
    return {
        "version": profile.version, "imageUUID": uuid,
        "allowIconZoomFromMediumWidgets": flag(profile.medium),
        "allowIconZoomFromLargeWidgets": flag(profile.large),
        "dampingRatio": damping, "retargetImpulse": impulse,
        "centerResponse": center, "edgeResponse": edge, "portraitOffset": offset,
        "example": {"height": height, "sourceCenterY": y, "edgeWeight": weight,
                    "response": center * (1 - weight) + edge * weight},
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("images", type=Path, nargs="+")
    parser.add_argument("--height", type=float, default=844)
    parser.add_argument("--y", type=float, default=473, help="Source center in portrait points")
    args = parser.parse_args()
    try:
        print(json.dumps([audit(path.read_bytes(), args.height, args.y) for path in args.images],
                         indent=2, allow_nan=False))
    except (OSError, ValueError) as error:
        parser.error(str(error))

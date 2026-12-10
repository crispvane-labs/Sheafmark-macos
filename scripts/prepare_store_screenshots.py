#!/usr/bin/env python3
"""Mac App Store screenshot dimension verifier and zero-metadata PNG sanitizer for Sheafmark.

Copyright 2026 Sheafmark Contributors
SPDX-License-Identifier: MIT

Pure Python 3 standard library only (zero third-party dependencies).
Verifies Apple App Store Connect 16:10 macOS screenshot dimensions (2880x1800, 2560x1600,
1440x900, or 1280x800), rejects alpha/transparency channels (Apple requires opaque RGB),
strips all ancillary PNG chunks (eXIf, tEXt, zTXt, iTXt, tIME, iCCP, pHYs, etc.), clears
macOS extended attributes on written outputs, and computes SHA-256 digests.
"""

from __future__ import annotations

import argparse
import hashlib
import struct
import subprocess
import sys
import zlib
from pathlib import Path
from typing import Dict, List, Tuple

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
CRITICAL_CHUNKS = {b"IHDR", b"PLTE", b"IDAT", b"IEND"}

# Official Apple App Store Connect macOS 16:10 accepted resolutions
ALLOWED_DIMENSIONS: Dict[Tuple[int, int], str] = {
    (2880, 1800): "primary-retina",
    (2560, 1600): "alternative-retina",
    (1440, 900): "legacy-2x-warning",
    (1280, 800): "minimum-fallback-warning",
}

COLOR_TYPE_NAMES: Dict[int, str] = {
    0: "Grayscale",
    2: "RGB",
    3: "Indexed",
    4: "Grayscale+Alpha",
    6: "RGBA",
}


def parse_and_validate_png(raw: bytes, source_label: str) -> Tuple[bytes, dict]:
    """Validates PNG signature, IHDR dimensions/color type, chunk CRCs, and returns stripped PNG bytes."""
    if len(raw) < 33 or raw[:8] != PNG_SIGNATURE:
        raise ValueError(f"{source_label}: not a valid PNG file (bad signature).")

    offset = 8
    kept_chunks: List[bytes] = []
    removed_chunk_types: List[str] = []
    width = 0
    height = 0
    bit_depth = 0
    color_type = -1
    saw_ihdr = False
    saw_idat = False
    saw_iend = False
    saw_trns = False

    while offset < len(raw):
        if offset + 12 > len(raw):
            raise ValueError(f"{source_label}: truncated PNG chunk header at byte {offset}.")
        length = struct.unpack(">I", raw[offset : offset + 4])[0]
        chunk_type = raw[offset + 4 : offset + 8]
        data_start = offset + 8
        data_end = data_start + length
        crc_end = data_end + 4
        if crc_end > len(raw):
            raise ValueError(f"{source_label}: truncated PNG chunk payload for {chunk_type!r}.")

        chunk_data = raw[data_start:data_end]
        stored_crc = struct.unpack(">I", raw[data_end:crc_end])[0]
        computed_crc = zlib.crc32(chunk_type + chunk_data) & 0xFFFFFFFF
        if stored_crc != computed_crc:
            raise ValueError(f"{source_label}: CRC mismatch in chunk {chunk_type!r}.")

        if chunk_type == b"IHDR":
            if saw_ihdr or length != 13:
                raise ValueError(f"{source_label}: duplicate or malformed IHDR chunk.")
            width, height, bit_depth, color_type, compression, flt, interlace = struct.unpack(
                ">IIBBBBB", chunk_data
            )
            if compression != 0 or flt != 0 or interlace not in (0, 1):
                raise ValueError(f"{source_label}: unsupported IHDR compression/filter/interlace.")
            saw_ihdr = True
        elif chunk_type == b"IDAT":
            saw_idat = True
        elif chunk_type == b"IEND":
            saw_iend = True
        elif chunk_type == b"tRNS":
            saw_trns = True

        if chunk_type in CRITICAL_CHUNKS:
            kept_chunks.append(raw[offset:crc_end])
        else:
            removed_chunk_types.append(chunk_type.decode("ascii", errors="replace"))

        offset = crc_end
        if saw_iend:
            break

    if not (saw_ihdr and saw_idat and saw_iend):
        raise ValueError(f"{source_label}: missing required IHDR/IDAT/IEND chunk(s).")

    if (width, height) not in ALLOWED_DIMENSIONS:
        allowed_str = ", ".join(f"{w}x{h}" for w, h in ALLOWED_DIMENSIONS)
        raise ValueError(
            f"{source_label}: unsupported macOS screenshot size {width}x{height} "
            f"(allowed 16:10 sizes: {allowed_str})."
        )

    if color_type in (4, 6) or saw_trns:
        cname = COLOR_TYPE_NAMES.get(color_type, f"type={color_type}")
        raise ValueError(
            f"{source_label}: alpha/transparency detected ({cname}"
            f"{', tRNS' if saw_trns else ''}); App Store Connect requires opaque RGB PNGs. "
            "Flatten transparency before running this sanitizer."
        )

    if color_type != 2:
        cname = COLOR_TYPE_NAMES.get(color_type, f"type={color_type}")
        raise ValueError(
            f"{source_label}: PNG color type is {cname}; convert to opaque 8-bit/16-bit RGB."
        )

    cleaned = PNG_SIGNATURE + b"".join(kept_chunks)
    meta = {
        "width": width,
        "height": height,
        "bit_depth": bit_depth,
        "color_type": COLOR_TYPE_NAMES.get(color_type, str(color_type)),
        "tier": ALLOWED_DIMENSIONS[(width, height)],
        "removed_chunks": removed_chunk_types,
        "input_bytes": len(raw),
        "output_bytes": len(cleaned),
        "sha256": hashlib.sha256(cleaned).hexdigest(),
    }
    return cleaned, meta


def clear_macos_xattrs(path: Path) -> None:
    if sys.platform != "darwin":
        return
    subprocess.run(["/usr/bin/xattr", "-c", str(path)], check=False, capture_output=True)


def collect_png_inputs(inputs: List[Path]) -> List[Path]:
    resolved: List[Path] = []
    for item in inputs:
        if item.is_dir():
            resolved.extend(sorted(p for p in item.iterdir() if p.is_file() and p.suffix.lower() == ".png"))
        elif item.is_file():
            resolved.append(item)
        else:
            raise FileNotFoundError(f"Input path not found: {item}")
    return resolved


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Verify 16:10 Mac App Store screenshot PNGs and strip all non-critical metadata chunks."
    )
    parser.add_argument(
        "inputs",
        nargs="+",
        type=Path,
        help="One or more PNG files or directories containing captured macOS screenshots.",
    )
    parser.add_argument(
        "--out",
        type=Path,
        default=None,
        help="Output directory for metadata-free PNGs (default: Git-ignored dist/screenshots).",
    )
    parser.add_argument(
        "--check-only",
        action="store_true",
        help="Validate dimensions, opacity, and zero ancillary chunks without writing files.",
    )
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    out_dir = args.out if args.out is not None else (repo_root / "dist" / "screenshots")

    try:
        png_files = collect_png_inputs(args.inputs)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    if not png_files:
        print("ERROR: No .png files found in provided input path(s).", file=sys.stderr)
        return 1

    if not args.check_only:
        out_dir.mkdir(parents=True, exist_ok=True)

    failures = 0
    for png_path in png_files:
        try:
            raw = png_path.read_bytes()
            cleaned, meta = parse_and_validate_png(raw, png_path.name)
            if args.check_only and meta["removed_chunks"]:
                raise ValueError(
                    f"{png_path.name}: contains ancillary metadata chunk(s): "
                    f"{', '.join(meta['removed_chunks'])}"
                )

            warning = ""
            if meta["tier"].endswith("warning"):
                warning = " [WARN: prefer 2880x1800 or 2560x1600 Retina]"

            if args.check_only:
                print(
                    f"PASS (check-only): {png_path.name} "
                    f"{meta['width']}x{meta['height']} {meta['color_type']} "
                    f"sha256={meta['sha256'][:16]}...{warning}"
                )
            else:
                dest = out_dir / png_path.name
                dest.write_bytes(cleaned)
                clear_macos_xattrs(dest)
                removed_desc = ",".join(meta["removed_chunks"]) if meta["removed_chunks"] else "none"
                print(
                    f"PASS: {png_path.name} -> {dest.name} "
                    f"({meta['width']}x{meta['height']} {meta['color_type']}, "
                    f"stripped={removed_desc}, {meta['input_bytes']}B -> {meta['output_bytes']}B, "
                    f"sha256={meta['sha256'][:16]}...){warning}"
                )
        except ValueError as exc:
            print(f"FAIL: {exc}", file=sys.stderr)
            failures += 1

    if failures:
        print(f"Screenshot validation failed: {failures} file(s) had errors.", file=sys.stderr)
        return 1

    print(f"SUCCESS: Verified {len(png_files)} Mac App Store screenshot PNG(s) with 0 errors.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

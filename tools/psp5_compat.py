#!/usr/bin/env python3
"""Adapta un paquete de gba2psp para que psp5 muestre titulo y caratula.

gba2psp guarda los metadatos del juego (titulo, ICON0, PIC0, PIC1) en
PBOOT.PBP, pero psp5 solo lee EBOOT.PBP. Este script:

  1. Escribe el titulo real en el PARAM.SFO de EBOOT.PBP y PBOOT.PBP.
  2. Incrusta en EBOOT.PBP una ICON0 de 144x80 (icono sobre el fondo) y la
     PIC1/PIC0 del PBOOT, sin tocar DATA.PSP ni DATA.PSAR.
  3. Deja el CATEGORY como MG: psp5 debe lanzarlo por la ruta de homebrew.
     Para que salga en la pestana Juegos hay que anadirlo a PSP5/moved.txt
     (lo hace psp_factory.sh si la PSP esta montada) o pulsar □ en psp5.

Es idempotente: ejecutarlo dos veces produce el mismo EBOOT/PBOOT.
"""
from __future__ import annotations

import argparse
import io
import json
import os
import re
import struct
import sys
from pathlib import Path

PBP_MAGIC = b"\0PBP"
SFO_MAGIC = b"\0PSF"
SECTIONS = ("param", "icon0", "icon1", "pic0", "pic1", "snd0", "psp", "psar")
ICON_W, ICON_H = 144, 80
PIC_W, PIC_H = 480, 272
PIC0_W, PIC0_H = 310, 180
ICON_RADIUS = 7.0


# --------------------------------------------------------------------------
# PBP
# --------------------------------------------------------------------------
def split_pbp(data: bytes) -> tuple[int, dict[str, bytes]]:
    if data[:4] != PBP_MAGIC:
        raise ValueError("no es un PBP")
    version = struct.unpack_from("<I", data, 4)[0]
    offs = struct.unpack_from("<8I", data, 8)
    secs: dict[str, bytes] = {}
    for i, name in enumerate(SECTIONS):
        start = offs[i]
        end = len(data) if i == len(SECTIONS) - 1 else offs[i + 1]
        secs[name] = b"" if start == 0 or end <= start else data[start:end]
    return version, secs


def build_pbp(version: int, secs: dict[str, bytes]) -> bytes:
    header = bytearray(40)
    header[0:4] = PBP_MAGIC
    struct.pack_into("<I", header, 4, version)
    offs: list[int] = []
    body = bytearray()
    pos = 40
    for name in SECTIONS:
        offs.append(pos)
        chunk = secs.get(name) or b""
        body += chunk
        pos += len(chunk)
    struct.pack_into("<8I", header, 8, *offs)
    return bytes(header) + bytes(body)


# --------------------------------------------------------------------------
# PARAM.SFO
# --------------------------------------------------------------------------
def split_sfo(sfo: bytes) -> tuple[int, list[dict]]:
    if sfo[:4] != SFO_MAGIC:
        raise ValueError("no es un PARAM.SFO")
    version, key_start, data_start, count = struct.unpack_from("<IIII", sfo, 4)
    entries = []
    for i in range(count):
        koff, fmt, dlen, dmax, doff = struct.unpack_from("<HHIII", sfo, 20 + i * 16)
        key = sfo[key_start + koff:sfo.index(b"\0", key_start + koff)].decode("latin-1")
        entries.append({
            "key": key,
            "fmt": fmt,
            "data": sfo[data_start + doff:data_start + doff + dlen],
            "max_len": dmax,
        })
    return version, entries


def build_sfo(version: int, entries: list[dict]) -> bytes:
    key_table = bytearray()
    key_offsets = []
    for e in entries:
        key_offsets.append(len(key_table))
        key_table += e["key"].encode("latin-1") + b"\0"
        while len(key_table) % 4:
            key_table += b"\0"

    data_table = bytearray()
    data_offsets = []
    for e in entries:
        data_offsets.append(len(data_table))
        data = e["data"]
        data_table += data
        while len(data_table) % 4:
            data_table += b"\0"

    key_start = 20 + 16 * len(entries)
    data_start = key_start + len(key_table)
    out = bytearray()
    out += SFO_MAGIC
    out += struct.pack("<IIII", version, key_start, data_start, len(entries))
    for i, e in enumerate(entries):
        out += struct.pack(
            "<HHIII",
            key_offsets[i],
            e["fmt"],
            len(e["data"]),
            len(e["data"]),
            data_offsets[i],
        )
    out += key_table
    out += data_table
    return bytes(out)


def set_sfo_title(sfo: bytes, title: str) -> bytes:
    """Cambia TITLE en el mismo hueco si cabe; si no, reconstruye el SFO."""
    raw = title.encode("utf-8") + b"\0"
    version, entries = split_sfo(sfo)
    for e in entries:
        if e["key"] == "TITLE":
            break
    else:
        entries.append({"key": "TITLE", "fmt": 0x0204, "data": raw, "max_len": len(raw)})
        return build_sfo(version, entries)

    if e["fmt"] != 0x0204:
        raise ValueError("TITLE no es una cadena")
    if e["max_len"] >= len(raw) and e["max_len"] > 0:
        # Parche in situ: mismo tamano de SFO, mismos offsets.
        key_start, data_start, count = struct.unpack_from("<III", sfo, 8)
        for i in range(count):
            koff, fmt, dlen, dmax, doff = struct.unpack_from("<HHIII", sfo, 20 + i * 16)
            key = sfo[key_start + koff:sfo.index(b"\0", key_start + koff)].decode("latin-1")
            if key == "TITLE":
                out = bytearray(sfo)
                start = data_start + doff
                out[start:start + dmax] = b"\0" * dmax
                out[start:start + len(raw)] = raw
                struct.pack_into("<I", out, 20 + i * 16 + 4, len(raw))
                return bytes(out)
    e["data"] = raw
    e["max_len"] = len(raw)
    return build_sfo(version, entries)


def get_sfo_title(sfo: bytes) -> str:
    try:
        _, entries = split_sfo(sfo)
    except (ValueError, struct.error):
        return ""
    for e in entries:
        if e["key"] == "TITLE":
            return e["data"].split(b"\0")[0].decode("utf-8", "replace")
    return ""


# --------------------------------------------------------------------------
# Imagenes (Pillow es opcional: sin el se incrustan las imagenes originales)
# --------------------------------------------------------------------------
def _pil():
    try:
        from PIL import Image, ImageDraw, ImageEnhance, ImageFilter
        return Image, ImageDraw, ImageEnhance, ImageFilter
    except ImportError:
        return None


def _open_png(data: bytes):
    pil = _pil()
    if not pil or not data:
        return None
    Image, *_ = pil
    try:
        return Image.open(io.BytesIO(data)).convert("RGBA")
    except Exception:
        return None


def _png_bytes(img) -> bytes:
    buf = io.BytesIO()
    img.save(buf, "PNG", optimize=True)
    return buf.getvalue()


def _lanczos():
    from PIL import Image
    return getattr(Image, "Resampling", Image).LANCZOS


def _cover_crop(img, w: int, h: int):
    sw, sh = img.size
    target = w / h
    if sw / sh > target:
        nw = round(sh * target)
        img = img.crop(((sw - nw) // 2, 0, (sw - nw) // 2 + nw, sh))
    else:
        nh = round(sw / target)
        img = img.crop((0, (sh - nh) // 2, sw, (sh - nh) // 2 + nh))
    return img.resize((w, h), _lanczos())


def _round_corners(img, radius: float):
    from PIL import Image, ImageDraw
    scale = 4
    mask = Image.new("L", (img.width * scale, img.height * scale), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, mask.width - 1, mask.height - 1), radius * scale, fill=255
    )
    mask = mask.resize(img.size, _lanczos())
    alpha = Image.composite(img.getchannel("A"), Image.new("L", img.size, 0), mask)
    img.putalpha(alpha)
    return img


def make_card(icon: bytes, pic: bytes) -> bytes | None:
    img = _open_png(pic)
    ic = _open_png(icon)
    pil = _pil()
    if not pil:
        return icon or None
    _, _, ImageEnhance, ImageFilter = pil
    if img:
        card = _cover_crop(img, ICON_W, ICON_H).convert("RGB")
        card = card.filter(ImageFilter.GaussianBlur(2))
        card = ImageEnhance.Brightness(card).enhance(0.55).convert("RGBA")
        if ic:
            ic = ic.copy()
            ic.thumbnail((64, 64), _lanczos())
            card.alpha_composite(ic, ((ICON_W - ic.width) // 2, (ICON_H - ic.height) // 2))
    elif ic:
        card = _cover_crop(ic, ICON_W, ICON_H)
    else:
        return None
    card = _round_corners(card, ICON_RADIUS)
    return _png_bytes(card)


def make_bg(icon: bytes, pic: bytes) -> bytes:
    img = _open_png(pic)
    if img:
        return pic
    ic = _open_png(icon)
    if not ic or not _pil():
        return b""
    _, _, _, ImageFilter = _pil()
    bg = _cover_crop(ic, PIC_W, PIC_H).filter(ImageFilter.GaussianBlur(10))
    return _png_bytes(bg.convert("RGB"))


# --------------------------------------------------------------------------
# Titulo
# --------------------------------------------------------------------------
def read_rom_title(folder: Path) -> str:
    candidates = sorted(folder.glob("roms/*.gba")) + sorted(folder.glob("*.gba"))
    for rom in candidates:
        try:
            with open(rom, "rb") as f:
                f.seek(0xA0)
                raw = f.read(12)
        except OSError:
            continue
        title = raw.decode("latin-1").strip().strip("\0")
        if title:
            return title
    return ""


def derive_title(folder: Path, mapping: dict, override: str | None) -> str:
    if override and override.strip():
        return override.strip()
    name = folder.name
    code = name[-4:] if re.fullmatch(r"[A-Za-z0-9]{4}", name[-4:]) else ""
    for key in (name, code):
        if key and key in mapping and str(mapping[key]).strip():
            return str(mapping[key]).strip()
    rom = read_rom_title(folder)
    if rom:
        return rom
    if code and len(name) > 4:
        title = name[:-4].strip()
        if title:
            return title
    return name.strip()


# --------------------------------------------------------------------------
# Proceso
# --------------------------------------------------------------------------
def process(folder: Path, title: str | None, mapping: dict, with_art: bool) -> int:
    eboot_path = folder / "EBOOT.PBP"
    pboot_path = folder / "PBOOT.PBP"
    if not eboot_path.is_file():
        print(f"ERROR: no existe {eboot_path}", file=sys.stderr)
        return 1

    final_title = derive_title(folder, mapping, title)
    eboot_data = eboot_path.read_bytes()
    eboot_ver, eboot_secs = split_pbp(eboot_data)

    old_title = get_sfo_title(eboot_secs["param"])
    eboot_secs["param"] = set_sfo_title(eboot_secs["param"], final_title)

    art_parts: list[str] = []
    if with_art and pboot_path.is_file():
        pboot_data = pboot_path.read_bytes()
        pboot_ver, pboot_secs = split_pbp(pboot_data)
        icon = pboot_secs["icon0"]
        pic = pboot_secs["pic1"]
        card = make_card(icon, pic)
        if card:
            eboot_secs["icon0"] = card
            art_parts.append(f"ICON0 {len(card)}B")
        if pboot_secs["pic1"]:
            eboot_secs["pic1"] = pboot_secs["pic1"]
            art_parts.append(f"PIC1 {len(pboot_secs['pic1'])}B")
        elif card:
            bg = make_bg(icon, pic)
            if bg:
                eboot_secs["pic1"] = bg
                art_parts.append(f"PIC1 {len(bg)}B (generada)")
        if pboot_secs["pic0"]:
            eboot_secs["pic0"] = pboot_secs["pic0"]
            art_parts.append(f"PIC0 {len(pboot_secs['pic0'])}B")

        # El PBOOT tambien se muestra en el XMB de ARK: ponle el nombre real.
        pboot_secs["param"] = set_sfo_title(pboot_secs["param"], final_title)
        new_pboot = build_pbp(pboot_ver, pboot_secs)
        if new_pboot != pboot_data:
            pboot_path.write_bytes(new_pboot)
            print(f"  PBOOT: TITLE -> {final_title!r}")
        else:
            print("  PBOOT: ya estaba adaptado")
    elif with_art:
        print("  aviso: no hay PBOOT.PBP; solo se cambia el titulo")

    new_eboot = build_pbp(eboot_ver, eboot_secs)
    if new_eboot != eboot_data:
        eboot_path.write_bytes(new_eboot)
        art = ", ".join(art_parts)
        print(f"  EBOOT: TITLE {old_title!r} -> {final_title!r}" + (f"; {art}" if art else ""))
    else:
        print("  EBOOT: ya estaba adaptado")

    print(f"  carpeta: {folder.name!r}")
    print(f"  en psp5: {final_title!r}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("folder", type=Path, help="carpeta generada por gba2psp")
    ap.add_argument("--title", default=os.environ.get("PSP5_TITLE", ""),
                    help="titulo manual (por defecto: mapa, cabecera del ROM o carpeta)")
    ap.add_argument("--map", type=Path,
                    default=Path(__file__).with_name("psp5_titles.json"),
                    help="JSON con titulos por carpeta o codigo de juego")
    ap.add_argument("--no-art", action="store_true", help="solo cambiar el titulo")
    args = ap.parse_args()

    mapping = {}
    if args.map and args.map.is_file():
        try:
            mapping = json.loads(args.map.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            print(f"aviso: no se pudo leer {args.map}: {exc}", file=sys.stderr)

    return process(args.folder, args.title, mapping, not args.no_art)


if __name__ == "__main__":
    raise SystemExit(main())

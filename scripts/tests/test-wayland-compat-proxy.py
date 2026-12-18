#!/usr/bin/env python3
"""Unit check for the BOS-90 Wayland compat proxy message rewriting.

Builds synthetic wl_registry.global and wl_registry.bind messages for the
capped interfaces and confirms only the version field moves, nothing else
does. No compositor needed; the live nested smoke is
scripts/test-nested-headless.sh.
"""

import importlib.util
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PROXY_PATH = ROOT / "scripts" / "wayland-compat-proxy.py"
spec = importlib.util.spec_from_file_location("wayland_compat_proxy", PROXY_PATH)
proxy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(proxy)


def wire_string(text):
    raw = text.encode() + b"\0"
    padded = raw + b"\0" * ((4 - len(raw) % 4) % 4)
    return struct.pack("I", len(raw)) + padded


def global_message(object_id, new_id, interface, version):
    body = struct.pack("I", new_id) + wire_string(interface) + struct.pack("I", version)
    return struct.pack("II", object_id, (8 + len(body)) << 16) + body


def bind_message(object_id, interface, version, new_id):
    body = wire_string(interface) + struct.pack("II", version, new_id)
    return struct.pack("II", object_id, (8 + len(body)) << 16) + body


def version_of_global(message):
    length = struct.unpack_from("I", message, 12)[0]
    offset = 16 + ((length + 3) // 4) * 4
    return struct.unpack_from("I", message, offset)[0]


def version_of_bind(message):
    length = struct.unpack_from("I", message, 8)[0]
    offset = 12 + ((length + 3) // 4) * 4
    return struct.unpack_from("I", message, offset)[0]


failures = []


def check(label, condition):
    print(("PASS " if condition else "FAIL ") + label)
    if not condition:
        failures.append(label)


announced = global_message(2, 7, "wl_compositor", 6)
rewritten = proxy.cap_global(announced)
check("global wl_compositor v6 capped to 5", version_of_global(rewritten) == 5)
check(
    "global rewrite only touches the version word",
    len(rewritten) == len(announced)
    and rewritten[:32] == announced[:32]
    and rewritten[36:] == announced[36:],
)

announced = global_message(2, 9, "xdg_wm_base", 6)
check(
    "global xdg_wm_base v6 capped to 5",
    version_of_global(proxy.cap_global(announced)) == 5,
)

announced = global_message(2, 11, "wl_seat", 10)
check("global wl_seat v10 untouched", proxy.cap_global(announced) == announced)

announced = global_message(2, 13, "wl_compositor", 4)
check("global wl_compositor v4 untouched", proxy.cap_global(announced) == announced)

bound = bind_message(2, "wl_compositor", 6, 21)
check("bind wl_compositor v6 capped to 5", version_of_bind(proxy.cap_bind(bound)) == 5)
check(
    "bind keeps the new id word",
    struct.unpack_from("I", proxy.cap_bind(bound), len(proxy.cap_bind(bound)) - 4)[0]
    == 21,
)

bound = bind_message(2, "xdg_wm_base", 7, 22)
check("bind xdg_wm_base v7 capped to 5", version_of_bind(proxy.cap_bind(bound)) == 5)


def current_bind_message(object_id, global_id, interface, version, new_id):
    # Current libwayland bind layout: global id uint, name, version, new_id.
    body = (
        struct.pack("I", global_id)
        + wire_string(interface)
        + struct.pack("II", version, new_id)
    )
    return struct.pack("II", object_id, (8 + len(body)) << 16) + body


bound = current_bind_message(2, 1, "wl_compositor", 6, 4)
check(
    "current layout bind wl_compositor v6 capped to 5",
    version_of_global(proxy.cap_bind(bound)) == 5,
)
check(
    "current layout bind keeps trailing new id",
    struct.unpack_from("I", proxy.cap_bind(bound), len(bound) - 4)[0] == 4,
)

bound = bind_message(2, "wl_shm", 1, 23)
check("bind wl_shm untouched", proxy.cap_bind(bound) == bound)

registry_ids = set()
get_registry = struct.pack("III", 1, (12) << 16 | 1, 2)
out = proxy.rewrite_message(get_registry, from_server=False, registry_ids=registry_ids)
check(
    "get_registry registers the new registry id and passes through",
    registry_ids == {2} and out == get_registry,
)

announced = global_message(2, 7, "wl_compositor", 6)
out = proxy.rewrite_message(announced, from_server=True, registry_ids=registry_ids)
check("routed global announcement capped", version_of_global(out) == 5)

bound = bind_message(2, "wl_compositor", 6, 21)
out = proxy.rewrite_message(bound, from_server=False, registry_ids=registry_ids)
check("routed bind request capped", version_of_bind(out) == 5)

other = global_message(99, 7, "wl_compositor", 6)
out = proxy.rewrite_message(other, from_server=True, registry_ids=registry_ids)
check("non registry object untouched", out == other)

announced = global_message(2, 7, "wl_compositor", 6)
out = proxy.rewrite_message(announced, from_server=True, registry_ids=set())
check("unknown registry id untouched", out == announced)

if failures:
    print(f"FAIL: {len(failures)} check(s) failed")
    sys.exit(1)
print("PASS: all proxy rewrite checks passed")

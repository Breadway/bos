#!/usr/bin/env python3
"""Test-only Wayland socket proxy: cap registry versions for nested Hyprland.

BOS-90: Aquamarine (the Wayland backend Hyprland uses when nested) passes the
advertised global version straight to wl_registry_bind for wl_compositor and
xdg_wm_base. Weston 15 and Sway advertise version 6 for both globals, while
the interface descriptors compiled into the packaged Aquamarine cap at
version 5, so libwayland rejects the bind ("invalid version for global
wl_compositor (1): expected at most 5, got 6") and Hyprland aborts in
CBackend::create before it can draw anything.

This proxy sits between a private headless host compositor (Weston or Sway)
and a nested Hyprland instance. It rewrites wl_registry.global announcements
from the host and wl_registry.bind requests from the client so the capped
interfaces (wl_compositor, xdg_wm_base) are never bound above the cap.
Everything else, including SCM_RIGHTS file descriptors, passes through
unchanged. It exists for disposable test sessions only; the durable fix is
upstream in Aquamarine (clamp the bind version to the compiled interface
version), tracked on BOS-90.

Usage: wayland-compat-proxy.py LISTEN_PATH UPSTREAM_PATH [CAP]

LISTEN_PATH and UPSTREAM_PATH are absolute Unix socket paths. CAP defaults
to 5. Both paths must live in short runtime directories; Hyprland IPC socket
paths are length limited.
"""

import array
import os
import selectors
import socket
import struct
import sys

CAPPED_INTERFACES = frozenset({b"wl_compositor", b"xdg_wm_base"})
DEFAULT_CAP = 5
HEADER = struct.Struct("II")
U32 = struct.Struct("I")


def _capped_version(message, count_offset, cap):
    """Rewrite the version field for one candidate name layout.

    count_offset is where the interface name string length uint32 sits.
    Returns the rewritten bytes, or None when this layout does not parse as
    a capped interface announcement or request.
    """
    if len(message) < count_offset + 4:
        return None
    (length,) = U32.unpack_from(message, count_offset)
    name_start = count_offset + 4
    name_end = name_start + length
    if length == 0 or length > 64 or name_end > len(message):
        return None
    name = bytes(message[name_start:name_end]).rstrip(b"\0")
    if name not in CAPPED_INTERFACES:
        return None
    version_offset = name_start + ((length + 3) // 4) * 4
    if len(message) < version_offset + 4:
        return None
    (version,) = U32.unpack_from(message, version_offset)
    if version > cap:
        message = bytearray(message)
        U32.pack_into(message, version_offset, cap)
        return bytes(message)
    return message


def cap_global(message, cap=DEFAULT_CAP):
    """Cap a wl_registry.global announcement (host to client).

    Layout: new_id uint, name string, version uint.
    """
    return _capped_version(message, 12, cap) or message


def cap_bind(message, cap=DEFAULT_CAP):
    """Cap a wl_registry.bind request (client to host).

    Current libwayland marshals bind as global id uint, name string,
    version uint, new_id uint, which is the same leading layout as a
    global announcement. Older libwayland put the name first (name string,
    version uint, new_id uint). Try the current layout first and fall back
    to the older one; a layout only matches when the name parses to a
    capped interface, so the fallback cannot misfire on current traffic.
    """
    return (
        _capped_version(message, 12, cap) or _capped_version(message, 8, cap) or message
    )


def rewrite_message(message, *, from_server, registry_ids, cap=DEFAULT_CAP):
    """Apply the cap to one complete Wayland message.

    registry_ids collects the object ids handed out by wl_display
    (object 1, opcode 1 get_registry) on this connection so registry
    traffic can be told apart from everything else. Announcements arrive
    from the server and bind requests go to the server; both facts select
    the argument layout.
    """
    if len(message) < HEADER.size:
        return message
    object_id, header = HEADER.unpack_from(message)
    opcode = header & 0xFFFF
    if not from_server and object_id == 1 and opcode == 1:
        if len(message) >= 12:
            (registry_id,) = U32.unpack_from(message, 8)
            registry_ids.add(registry_id)
        return message
    if object_id not in registry_ids or opcode != 0:
        return message
    if from_server:
        return cap_global(message, cap)
    return cap_bind(message, cap)


def relay(listen_path, upstream_path, cap=DEFAULT_CAP):
    listener = socket.socket(socket.AF_UNIX)
    listener.bind(listen_path)
    listener.listen(4)
    selector = selectors.DefaultSelector()
    selector.register(listener, selectors.EVENT_READ)
    peers = {}
    buffers = {}
    pending_fds = {}
    registries = {}
    is_server_side = {}

    def close_pair(sock):
        other = peers.pop(sock, None)
        for s in (sock, other):
            if s is None:
                continue
            peers.pop(s, None)
            try:
                selector.unregister(s)
            except (KeyError, ValueError):
                pass
            for fd in pending_fds.pop(s, []):
                os.close(fd)
            buffers.pop(s, None)
            registries.pop(s, None)
            is_server_side.pop(s, None)
            s.close()

    while True:
        for key, _ in selector.select():
            src = key.fileobj
            if src is listener:
                client, _ = listener.accept()
                server = socket.socket(socket.AF_UNIX)
                server.connect(upstream_path)
                peers[client] = server
                peers[server] = client
                shared = set()
                registries[client] = shared
                registries[server] = shared
                is_server_side[client] = False
                is_server_side[server] = True
                for s in (client, server):
                    buffers[s] = bytearray()
                    pending_fds[s] = []
                    selector.register(s, selectors.EVENT_READ)
                continue
            data, ancillary, _, _ = src.recvmsg(65536, socket.CMSG_SPACE(256 * 4))
            for level, kind, values in ancillary:
                if level == socket.SOL_SOCKET and kind == socket.SCM_RIGHTS:
                    fds = array.array("i")
                    fds.frombytes(values[: len(values) - len(values) % fds.itemsize])
                    pending_fds[src].extend(fds)
            if not data:
                close_pair(src)
                continue
            buffers[src].extend(data)
            while len(buffers[src]) >= HEADER.size:
                _, header = HEADER.unpack_from(buffers[src])
                size = header >> 16
                if size < HEADER.size or len(buffers[src]) < size:
                    break
                message = bytes(buffers[src][:size])
                del buffers[src][:size]
                message = rewrite_message(
                    message,
                    from_server=is_server_side[src],
                    registry_ids=registries[src],
                    cap=cap,
                )
                fds = pending_fds[src]
                control = (
                    [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", fds))]
                    if fds
                    else []
                )
                sent = peers[src].sendmsg([message], control)
                if sent < len(message):
                    peers[src].sendall(message[sent:])
                for fd in fds:
                    os.close(fd)
                pending_fds[src] = []


def main(argv):
    if len(argv) not in (3, 4):
        print(__doc__.splitlines()[-5], file=sys.stderr)
        return 2
    cap = int(argv[3]) if len(argv) == 4 else DEFAULT_CAP
    relay(argv[1], argv[2], cap)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))

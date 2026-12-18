#!/usr/bin/env bash
# Nested Hyprland smoke against private headless hosts (BOS-90).
#
# Aquamarine passes the advertised wl_compositor and xdg_wm_base versions
# (6 from Weston 15 and Sway) straight to wl_registry_bind, and the packaged
# build rejects version 6 against its version 5 interface descriptors, so
# Hyprland aborts in CBackend::create on those hosts. This harness runs the
# host and the nested Hyprland in private runtime directories and puts
# scripts/wayland-compat-proxy.py between them, capping both interfaces at
# version 5. It never talks to the live session.
#
#     scripts/test-nested-headless.sh [weston] [sway]
#
# With no arguments it runs every phase whose host binary is installed.
# Prints SKIP and exits 0 when a prerequisite is missing, so it is safe to
# call from a plain checkout or a machine without a compositor. Exits
# non-zero when a started phase fails to reach the nested client check.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PROXY="$HERE/wayland-compat-proxy.py"

for bin in Hyprland hyprctl kitty jq dbus-run-session python3; do
    if ! command -v "$bin" >/dev/null 2>&1; then
        echo "SKIP: $bin is not installed"
        exit 0
    fi
done

HOSTS=("$@")
if [ "${#HOSTS[@]}" -eq 0 ]; then
    HOSTS=(weston sway)
fi
RAN=0
for host in "${HOSTS[@]}"; do
    if ! command -v "$host" >/dev/null 2>&1; then
        echo "SKIP: $host phase, $host is not installed"
    else
        RAN=1
    fi
done
if [ "$RAN" -eq 0 ]; then
    exit 0
fi

# Keep the runtime path short: the nested Hyprland IPC socket appends
# /hypr/<signature>/.socket.sock and Unix socket paths are length limited.
S=$(mktemp -d "${TMPDIR:-/tmp}/b90.XXXXXX") || exit 1

LIVE_SIG=${HYPRLAND_INSTANCE_SIGNATURE:-}
unset HYPRLAND_INSTANCE_SIGNATURE HYPRLAND_CMD WAYLAND_DISPLAY DISPLAY SWAYSOCK
unset DBUS_SESSION_BUS_ADDRESS KITTY_LISTEN_ON KITTY_PID KITTY_WINDOW_ID

PIDS=()
cleanup() {
    local status=$?
    set +e
    for pid in "${PIDS[@]}"; do
        kill -- "-$pid" 2>/dev/null
        kill "$pid" 2>/dev/null
    done
    for pid in "${PIDS[@]}"; do
        wait "$pid" 2>/dev/null
    done
    rm -rf "$S"
    return $status
}
trap cleanup EXIT INT TERM

start_group() {
    local pidfile=$1 logfile=$2
    shift 2
    setsid bash -c 'echo $$ > "$1"; shift; exec "$@"' bash "$pidfile" "$@" >"$logfile" 2>&1 &
    local i
    for i in $(seq 1 50); do
        [ -s "$pidfile" ] && break
        sleep 0.1
    done
    if [ ! -s "$pidfile" ]; then
        echo "FAIL: could not start $* (see $logfile)"
        cat "$logfile" 2>/dev/null
        return 1
    fi
    PIDS+=("$(cat "$pidfile")")
}

wait_for_path() {
    local path=$1 i
    for i in $(seq 1 100); do
        [ -e "$path" ] && return 0
        sleep 0.1
    done
    return 1
}

phase_fail() {
    echo "FAIL: $1"
    [ -f "$2" ] && tail -20 "$2"
    return 1
}

run_phase() {
    local host=$1
    local base="$S/$host"
    local run="$base/run" home="$base/home"
    mkdir -p "$run" "$home"
    chmod 700 "$run"
    echo "== $host host phase =="

    local upstream=""
    if [ "$host" = weston ]; then
        start_group "$base/host.pid" "$base/host.log" \
            env XDG_RUNTIME_DIR="$run" HOME="$home" XDG_CONFIG_HOME="$home/.config" \
            weston --backend=headless --renderer=gl --width=1280 --height=800 \
            --socket=weston-test --no-config --idle-time=0 || return 1
        wait_for_path "$run/weston-test" || { phase_fail "weston did not create its socket" "$base/host.log"; return 1; }
        upstream="$run/weston-test"
    else
        # Sway keeps its own runtime directory: its auto named wayland-1
        # socket would collide with the nested Hyprland server socket.
        local hostrun="$base/run-host"
        mkdir -p "$hostrun"
        chmod 700 "$hostrun"
        : >"$base/empty.conf"
        start_group "$base/host.pid" "$base/host.log" \
            env XDG_RUNTIME_DIR="$hostrun" HOME="$home" XDG_CONFIG_HOME="$home/.config" \
            WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 \
            sway -c "$base/empty.conf" || return 1
        local i found=""
        for i in $(seq 1 200); do
            found=$(find "$hostrun" -maxdepth 1 -type s -name 'wayland-*' ! -name '*.lock' 2>/dev/null | head -1)
            [ -n "$found" ] && break
            sleep 0.1
        done
        [ -n "$found" ] || { phase_fail "sway did not create its socket" "$base/host.log"; return 1; }
        upstream="$found"
    fi

    start_group "$base/proxy.pid" "$base/proxy.log" \
        env XDG_RUNTIME_DIR="$run" HOME="$home" \
        python3 "$PROXY" "$run/compat-test" "$upstream" || return 1
    wait_for_path "$run/compat-test" || { phase_fail "compat proxy did not listen" "$base/proxy.log"; return 1; }

    cat >"$base/nest.lua" <<'EOF'
hl.config({ misc = { disable_hyprland_logo = true, disable_splash_rendering = true }, animations = { enabled = false }, xwayland = { enabled = false } })
EOF
    start_group "$base/hypr.pid" "$base/hypr.log" \
        env XDG_RUNTIME_DIR="$run" HOME="$home" XDG_CONFIG_HOME="$home/.config" \
        WAYLAND_DISPLAY=compat-test dbus-run-session -- Hyprland -c "$base/nest.lua" || return 1

    local sig="" i
    for i in $(seq 1 150); do
        sig=$(find "$run/hypr" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %f\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-)
        if [ -n "$sig" ] && [ -S "$run/hypr/$sig/.socket.sock" ]; then
            break
        fi
        sig=""
        sleep 0.1
    done
    [ -n "$sig" ] || { phase_fail "nested Hyprland did not create an instance socket" "$base/hypr.log"; return 1; }
    if [ -n "$LIVE_SIG" ] && [ "$sig" = "$LIVE_SIG" ]; then
        echo "FAIL: refusing to use the live Hyprland instance"
        return 1
    fi
    echo "nested signature: $sig"

    hyprctl_env() { XDG_RUNTIME_DIR="$run" HYPRLAND_INSTANCE_SIGNATURE="$sig" hyprctl "$@"; }

    local out
    out=$(hyprctl_env output create headless TEST-1 2>&1) || { phase_fail "headless output create failed: $out" "$base/hypr.log"; return 1; }
    local monitors=""
    for i in $(seq 1 100); do
        monitors=$(hyprctl_env monitors -j 2>/dev/null | jq -r '[.[].name] | join(" ")' 2>/dev/null)
        case " $monitors " in *" TEST-1 "*) break ;; esac
        sleep 0.1
    done
    case " $monitors " in
        *" TEST-1 "*) echo "  PASS  headless output TEST-1 present ($monitors)" ;;
        *) phase_fail "TEST-1 output missing (monitors: $monitors)" "$base/hypr.log"; return 1 ;;
    esac

    local nested="" sock
    for i in $(seq 1 100); do
        sock=$(find "$run" -maxdepth 1 -type s -name 'wayland-*' 2>/dev/null | head -1)
        [ -n "$sock" ] && { nested=$(basename "$sock"); break; }
        sleep 0.1
    done
    [ -n "$nested" ] || { phase_fail "nested Hyprland did not create a Wayland socket" "$base/hypr.log"; return 1; }

    start_group "$base/kitty.pid" "$base/kitty.log" \
        env XDG_RUNTIME_DIR="$run" WAYLAND_DISPLAY="$nested" HOME="$home" \
        XDG_CONFIG_HOME="$home/.config" \
        kitty --config NONE --title bos90-nested-smoke -o font_family=monospace -o font_size=11 || return 1

    local addr=""
    for i in $(seq 1 150); do
        addr=$(hyprctl_env clients -j 2>/dev/null | jq -r '.[] | select(.class == "kitty" and .title == "bos90-nested-smoke") | .address' 2>/dev/null | head -1)
        [ -n "$addr" ] && break
        sleep 0.1
    done
    [ -n "$addr" ] || { phase_fail "nested kitty did not map" "$base/kitty.log"; return 1; }
    echo "  PASS  nested kitty mapped at $addr"
    echo "PASS: $host phase"
    return 0
}

FAILURES=0
for host in "${HOSTS[@]}"; do
    command -v "$host" >/dev/null 2>&1 || continue
    run_phase "$host" || FAILURES=$((FAILURES + 1))
done

if [ "$FAILURES" -ne 0 ]; then
    echo "Result: FAIL ($FAILURES phase(s) failed)"
    exit 1
fi
echo "Result: PASS"

//! Automatic screen brightness for BOS.
//!
//! Uses the built-in ambient light sensor. When the SunplusIT 5986:2177 sensor
//! is stuck (kernel bug 220561 returns raw 0 or 1200), it falls back to a
//! fixed-exposure camera frame from /dev/video0. The camera light turns on
//! briefly for each sample.
//!
//! State in ~/.config/bos-auto-brightness/:
//!   mode   - auto | manual
//!   source - auto (default) | als (never use camera) | camera (always use)
//!
//! Commands: daemon, status, on, off, toggle, apply, restore

use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

const BRIGHTNESSCTL: &str = "/usr/bin/brightnessctl";
const V4L2CTL: &str = "/usr/bin/v4l2-ctl";
const FFMPEG: &str = "/usr/bin/ffmpeg";
const VIDEO: &str = "/dev/video0";
const STUCK_RAW_VALUES: [f64; 2] = [0.0, 1200.0];

fn home() -> PathBuf {
    PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/nonexistent".to_string()))
}

fn config_dir() -> PathBuf {
    match std::env::var("XDG_CONFIG_HOME") {
        Ok(x) if x.starts_with('/') => PathBuf::from(x).join("bos-auto-brightness"),
        _ => home().join(".config/bos-auto-brightness"),
    }
}

fn mode_file() -> PathBuf {
    config_dir().join("mode")
}

fn source_file() -> PathBuf {
    config_dir().join("source")
}

fn refresh_file() -> PathBuf {
    config_dir().join("refresh")
}

fn log(msg: &str) {
    let mut out = std::io::stdout().lock();
    let _ = writeln!(out, "bos-auto-brightness: {msg}");
    let _ = out.flush();
}

fn read_trim(path: &Path) -> String {
    fs::read_to_string(path)
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}

fn mode() -> String {
    if read_trim(&mode_file()) == "auto" {
        "auto".to_string()
    } else {
        "manual".to_string()
    }
}

fn set_mode(value: &str) {
    let _ = fs::create_dir_all(config_dir());
    let tmp = config_dir().join("mode.tmp");
    if fs::write(&tmp, format!("{value}\n")).is_ok() {
        let _ = fs::rename(tmp, mode_file());
    }
}

fn source_mode() -> String {
    let value = read_trim(&source_file());
    if matches!(value.as_str(), "auto" | "als" | "camera") {
        value
    } else {
        "auto".to_string()
    }
}

fn read_als_raw_lux() -> Option<(f64, f64)> {
    let mut devs: Vec<PathBuf> = fs::read_dir("/sys/bus/iio/devices")
        .ok()?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| {
            p.file_name()
                .and_then(|n| n.to_str())
                .map(|n| n.starts_with("iio:device"))
                .unwrap_or(false)
        })
        .collect();
    devs.sort();
    for dev in devs {
        if read_trim(&dev.join("name")) != "als" {
            continue;
        }
        let raw_text = read_trim(&dev.join("in_illuminance_raw"));
        let raw: f64 = raw_text.parse().ok()?;
        let scale: f64 = read_trim(&dev.join("in_illuminance_scale"))
            .parse()
            .unwrap_or(1.0);
        let offset: f64 = read_trim(&dev.join("in_illuminance_offset"))
            .parse()
            .unwrap_or(0.0);
        return Some((raw, ((raw + offset) * scale).max(0.0)));
    }
    None
}

fn target_percent(lux: f64) -> i64 {
    // 0 lux -> 10%, 10 lux -> 33%, 120 lux -> 57%, 1000 lux -> 78%, 10000+ -> 100%.
    let pct = 10.0 + 22.5 * (1.0 + lux.max(0.0)).log10();
    pct.clamp(10.0, 100.0).round() as i64
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum Reading {
    Als(f64),
    Camera,
    Hold,
}

fn choose_source(source: &str, als: Option<(f64, f64)>, stuck_count: u32) -> Reading {
    match source {
        "camera" => Reading::Camera,
        "als" => match als {
            Some((raw, lux)) if !STUCK_RAW_VALUES.contains(&raw) => Reading::Als(lux),
            _ => Reading::Hold,
        },
        _ => match als {
            Some((raw, lux)) => {
                if STUCK_RAW_VALUES.contains(&raw) {
                    if stuck_count >= 3 {
                        Reading::Camera
                    } else {
                        Reading::Hold
                    }
                } else {
                    Reading::Als(lux)
                }
            }
            None => Reading::Camera,
        },
    }
}

fn step_target(previous: i64, target: i64) -> i64 {
    if target < previous {
        // Room got darker: dim right away, including a 1-point step.
        target
    } else if target > previous {
        // Room got brighter: climb by at most 2 points per sample.
        target.min(previous + 2)
    } else {
        previous
    }
}

fn brightness_percent() -> Option<i64> {
    // Ask brightnessctl for the device it controls, so readings and writes
    // always target the same backlight when acpi_video0 and intel_backlight
    // both exist.
    if let Ok(out) = Command::new(BRIGHTNESSCTL)
        .args(["-c", "backlight", "-m", "info"])
        .stderr(Stdio::null())
        .output()
    {
        if out.status.success() {
            let text = String::from_utf8_lossy(&out.stdout);
            if let Some(line) = text.lines().next() {
                let parts: Vec<&str> = line.split(',').collect();
                if parts.len() >= 5 {
                    if let (Ok(cur), Ok(top)) = (parts[2].parse::<f64>(), parts[4].parse::<f64>()) {
                        if top > 0.0 {
                            return Some((100.0 * cur / top).round() as i64);
                        }
                    }
                }
            }
        }
    }
    let mut devs: Vec<PathBuf> = fs::read_dir("/sys/class/backlight")
        .ok()?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .collect();
    devs.sort();
    for base in devs {
        let cur: f64 = match read_trim(&base.join("brightness")).parse() {
            Ok(v) => v,
            Err(_) => continue,
        };
        let top: f64 = match read_trim(&base.join("max_brightness")).parse() {
            Ok(v) if v > 0.0 => v,
            _ => continue,
        };
        return Some((100.0 * cur / top).round() as i64);
    }
    None
}

fn apply_percent(pct: i64) -> bool {
    Command::new(BRIGHTNESSCTL)
        .args(["-c", "backlight", "set", &format!("{pct}%")])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|status| status.success())
        .unwrap_or(false)
}

fn v4l2(ctrl: &str) {
    let _ = Command::new(V4L2CTL)
        .args(["-d", VIDEO, &format!("--set-ctrl={ctrl}")])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

fn camera_mean() -> Option<f64> {
    if !Path::new(VIDEO).exists() {
        return None;
    }
    // Fixed manual exposure: auto exposure cancels out room light changes.
    v4l2("auto_exposure=1");
    v4l2("exposure_time_absolute=1250");
    v4l2("brightness=128");
    v4l2("gamma=120");

    let mut child = match Command::new(FFMPEG)
        .args([
            "-hide_banner",
            "-loglevel",
            "error",
            "-f",
            "v4l2",
            "-input_format",
            "yuyv422",
            "-video_size",
            "320x240",
            "-i",
            VIDEO,
            "-frames:v",
            "5",
            "-vf",
            "fps=5,scale=32:24,format=gray",
            "-f",
            "rawvideo",
            "-",
        ])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    {
        Ok(c) => c,
        Err(_) => {
            v4l2("auto_exposure=3");
            return None;
        }
    };

    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    break;
                }
                thread::sleep(Duration::from_millis(25));
            }
            Err(_) => {
                let _ = child.kill();
                let _ = child.wait();
                break;
            }
        }
    }

    let mut data = Vec::new();
    if let Some(mut out) = child.stdout.take() {
        let _ = out.read_to_end(&mut data);
    }
    // Put the camera back to normal auto exposure for other apps.
    v4l2("auto_exposure=3");

    let frame_size = 32 * 24;
    if data.len() < frame_size * 2 {
        return None;
    }
    // Discard the first frames: the sensor needs time to apply the exposure.
    let frames = data.len() / frame_size;
    let start = frames.saturating_sub(3) * frame_size;
    let slice = &data[start..frames * frame_size];
    if slice.iter().copied().max().unwrap_or(0) == 0 {
        // Completely black: camera privacy shutter is closed or sensor blocked.
        return None;
    }
    Some(slice.iter().map(|&b| b as f64).sum::<f64>() / slice.len() as f64)
}

fn camera_lux() -> Option<f64> {
    let mean = camera_mean()?;
    // Calibrated so a normal indoor room (mean ~18) maps to about 120 lux.
    let mut lux = ((mean - 2.0) * 7.0).max(0.0);
    if mean >= 250.0 {
        lux = lux.max(4000.0);
    }
    Some(lux)
}

fn apply_reading_with<C, A>(reading: Reading, camera: C, mut apply: A) -> bool
where
    C: FnOnce() -> Option<f64>,
    A: FnMut(i64) -> bool,
{
    match reading {
        Reading::Als(lux) => apply(target_percent(lux)),
        Reading::Camera => match camera() {
            Some(cam) => apply(target_percent(cam)),
            // Black frame, closed shutter or no camera: hold current brightness.
            None => false,
        },
        Reading::Hold => false,
    }
}

fn apply_reading(reading: Reading) -> bool {
    apply_reading_with(reading, camera_lux, apply_percent)
}

fn apply_auto() -> bool {
    let reading = choose_source(&source_mode(), read_als_raw_lux(), 3);
    apply_reading(reading)
}

fn restore_saved() -> bool {
    Command::new(BRIGHTNESSCTL)
        .args(["-c", "backlight", "-r"])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|status| status.success())
        .unwrap_or(false)
}

fn restore_policy<A, S>(is_auto: bool, wake_only: bool, apply_auto: A, restore_saved: S) -> bool
where
    A: FnOnce() -> bool,
    S: FnOnce() -> bool,
{
    if is_auto {
        if apply_auto() {
            return true;
        }
        if wake_only {
            return false;
        }
        restore_saved()
    } else if wake_only {
        // Wake after suspend in manual mode: the sleep hook did not dim or
        // save anything, so do not apply a stale brightnessctl save.
        true
    } else {
        restore_saved()
    }
}

fn restore(wake_only: bool) -> bool {
    restore_policy(mode() == "auto", wake_only, apply_auto, restore_saved)
}

fn start_service() {
    let _ = Command::new("/usr/bin/systemctl")
        .args(["--user", "start", "bos-auto-brightness.service"])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

fn daemon() {
    let mut smoothed: Option<f64> = None;
    let mut last_target: Option<i64> = None;
    let mut stuck_count: u32 = 0;
    let mut last_camera: Option<Instant> = None;
    let mut last_source: Option<&'static str> = None;
    let mut camera_fail_logged = false;

    loop {
        if mode() != "auto" {
            smoothed = None;
            last_target = None;
            stuck_count = 0;
            last_source = None;
            camera_fail_logged = false;
            thread::sleep(Duration::from_millis(500));
            continue;
        }
        if refresh_file().exists() {
            // Set by the wake hook after resume. Forget the old level so the
            // brightness is applied again from the fresh sensor reading.
            let _ = fs::remove_file(refresh_file());
            smoothed = None;
            last_target = None;
        }

        let source = source_mode();
        let als = read_als_raw_lux();
        if let Some((raw, _)) = als {
            if STUCK_RAW_VALUES.contains(&raw) {
                stuck_count += 1;
            } else {
                stuck_count = 0;
            }
        } else {
            stuck_count = 0;
        }

        let reading = choose_source(&source, als, stuck_count);
        let lux;
        match reading {
            Reading::Als(als_lux) => {
                lux = als_lux;
                camera_fail_logged = false;
                last_source = Some("als");
            }
            Reading::Hold => {
                // A stuck reading during the 3-sample confirmation window, or
                // no ALS in ALS-only mode: hold brightness.
                thread::sleep(Duration::from_secs(2));
                continue;
            }
            Reading::Camera => {
                // Sampling every 10 s keeps the camera-light blink short and rare.
                if let Some(t) = last_camera {
                    if t.elapsed() < Duration::from_secs(10) {
                        thread::sleep(Duration::from_secs(2));
                        continue;
                    }
                }
                last_camera = Some(Instant::now());
                match camera_lux() {
                    Some(cam) => {
                        camera_fail_logged = false;
                        lux = cam;
                        if last_source != Some("camera") {
                            if source == "camera" {
                                log("camera source active; using camera light estimate");
                            } else {
                                log("built-in light sensor stuck; using camera light estimate");
                            }
                            last_source = Some("camera");
                        }
                    }
                    None => {
                        // Sensor stuck or camera forced and unavailable: leave
                        // brightness alone.
                        if !camera_fail_logged {
                            if source == "camera" {
                                log("camera unavailable; holding brightness");
                            } else {
                                log(
                                    "light sensor stuck and camera unavailable; holding brightness",
                                );
                            }
                            camera_fail_logged = true;
                        }
                        thread::sleep(Duration::from_secs(5));
                        continue;
                    }
                }
            }
        }

        smoothed = Some(match smoothed {
            None => lux,
            Some(old) => {
                if lux < old {
                    // Follow darkening quickly so a dark room gets dim at once.
                    let alpha = if lux < old * 0.67 { 0.7 } else { 0.4 };
                    old * (1.0 - alpha) + lux * alpha
                } else {
                    // Brighten slowly. Screen light reaches the sensor, so a
                    // white page must not raise the brightness in a flash.
                    let alpha = if lux < old * 1.5 { 0.15 } else { 0.3 };
                    old * (1.0 - alpha) + lux * alpha
                }
            }
        });
        let target = target_percent(smoothed.unwrap_or(lux));

        let next_target = match last_target {
            None => target,
            Some(prev) => step_target(prev, target),
        };
        if brightness_percent() != Some(next_target) {
            let _ = apply_percent(next_target);
        }
        last_target = Some(next_target);
        thread::sleep(Duration::from_secs(2));
    }
}

fn usage() {
    eprintln!("usage: bos-auto-brightness daemon|status|on|off|toggle|apply|restore [--wake]");
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let cmd = args.first().map(|s| s.as_str()).unwrap_or("status");
    match cmd {
        "daemon" => daemon(),
        "status" => println!("{}", mode()),
        "on" => {
            set_mode("auto");
            apply_auto();
            start_service();
        }
        "off" => set_mode("manual"),
        "toggle" => {
            let next = if mode() == "auto" { "manual" } else { "auto" };
            set_mode(next);
            if next == "auto" {
                apply_auto();
                start_service();
            }
        }
        "apply" => {
            apply_auto();
        }
        "restore" => {
            let wake_only = args.get(1).map(|s| s.as_str()) == Some("--wake");
            if !restore(wake_only) {
                std::process::exit(1);
            }
        }
        _ => {
            usage();
            std::process::exit(2);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn step_dims_immediately_and_limits_brightening() {
        // 1-point darkening must apply at once.
        assert_eq!(step_target(50, 49), 49);
        // Big darkening jumps straight to the target.
        assert_eq!(step_target(50, 20), 20);
        // Brightening climbs by at most 2 points per sample, including 1-2 up.
        assert_eq!(step_target(50, 51), 51);
        assert_eq!(step_target(50, 52), 52);
        assert_eq!(step_target(50, 53), 52);
        assert_eq!(step_target(50, 90), 52);
        // Unchanged target keeps the previous value.
        assert_eq!(step_target(50, 50), 50);
    }

    #[test]
    fn source_override_is_honored() {
        let normal = Some((300.0, 120.0));
        let stuck = Some((0.0, 0.0));

        // ALS-only never asks for the camera; known-stuck raw values and a
        // missing sensor hold the current brightness instead of dimming.
        assert_eq!(choose_source("als", normal, 0), Reading::Als(120.0));
        assert_eq!(choose_source("als", stuck, 5), Reading::Hold);
        assert_eq!(choose_source("als", None, 5), Reading::Hold);

        // Camera-only always uses the camera, even with a readable ALS.
        assert_eq!(choose_source("camera", normal, 0), Reading::Camera);
        assert_eq!(choose_source("camera", stuck, 5), Reading::Camera);
        assert_eq!(choose_source("camera", None, 0), Reading::Camera);

        // Auto uses ALS when healthy, waits out 3 stuck samples, then camera.
        assert_eq!(choose_source("auto", normal, 0), Reading::Als(120.0));
        assert_eq!(choose_source("auto", stuck, 1), Reading::Hold);
        assert_eq!(choose_source("auto", stuck, 2), Reading::Hold);
        assert_eq!(choose_source("auto", stuck, 3), Reading::Camera);
        assert_eq!(choose_source("auto", None, 0), Reading::Camera);
    }

    #[test]
    fn apply_reading_reports_failure_and_fallback_plans() {
        use std::cell::Cell;

        // A failed brightnessctl set must report false so restore can fall back.
        let last = Cell::new(None);
        let ok = apply_reading_with(
            Reading::Als(120.0),
            || None,
            |pct| {
                last.set(Some(pct));
                false
            },
        );
        assert!(!ok);
        assert_eq!(last.get(), Some(57));

        // A black frame or missing camera holds and reports false.
        let camera_called = Cell::new(false);
        let ok = apply_reading_with(
            Reading::Camera,
            || {
                camera_called.set(true);
                None
            },
            |_| true,
        );
        assert!(!ok);
        assert!(camera_called.get());

        // Hold never applies or samples.
        let applied = Cell::new(false);
        let ok = apply_reading_with(
            Reading::Hold,
            || panic!("camera must not be sampled while holding"),
            |_| {
                applied.set(true);
                true
            },
        );
        assert!(!ok);
        assert!(!applied.get());

        // Camera success applies the mapped target for mean 18 (about 120 lux).
        let ok = apply_reading_with(
            Reading::Camera,
            || Some(18.0),
            |pct| {
                last.set(Some(pct));
                true
            },
        );
        assert!(ok);
        assert_eq!(last.get(), Some(39));
    }

    #[test]
    fn restore_falls_back_only_when_needed_and_never_on_manual_wake() {
        use std::cell::Cell;

        // Auto apply succeeds: saved brightness is not touched.
        let saved = Cell::new(false);
        assert!(restore_policy(
            true,
            false,
            || true,
            || {
                saved.set(true);
                true
            }
        ));
        assert!(!saved.get());

        // Auto apply fails: plain restore uses the saved brightness fallback.
        let saved = Cell::new(false);
        assert!(restore_policy(
            true,
            false,
            || false,
            || {
                saved.set(true);
                true
            }
        ));
        assert!(saved.get());

        // Auto apply fails after suspend/wake: no stale save fallback.
        let saved = Cell::new(false);
        assert!(!restore_policy(
            true,
            true,
            || false,
            || {
                saved.set(true);
                true
            }
        ));
        assert!(!saved.get());

        // Manual plain restore still restores a dim save.
        let saved = Cell::new(false);
        assert!(restore_policy(
            false,
            false,
            || panic!("manual must not auto-apply"),
            || {
                saved.set(true);
                true
            }
        ));
        assert!(saved.get());

        // Manual wake is a no-op, so a stale save cannot change brightness.
        let saved = Cell::new(false);
        assert!(restore_policy(
            false,
            true,
            || panic!("manual wake must not auto-apply"),
            || {
                saved.set(true);
                true
            }
        ));
        assert!(!saved.get());
    }

    #[test]
    fn curve_clamps_to_ten_and_hundred() {
        assert_eq!(target_percent(0.0), 10);
        assert_eq!(target_percent(10.0), 33);
        assert_eq!(target_percent(120.0), 57);
        assert_eq!(target_percent(1_000_000.0), 100);
    }
}

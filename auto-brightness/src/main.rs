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

fn brightness_percent() -> Option<i64> {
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

fn apply_percent(pct: i64) {
    let _ = Command::new(BRIGHTNESSCTL)
        .args(["set", &format!("{pct}%")])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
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

fn apply_auto() -> bool {
    match read_als_raw_lux() {
        None => match camera_lux() {
            Some(cam) => {
                apply_percent(target_percent(cam));
                true
            }
            None => false,
        },
        Some((raw, lux)) => {
            if STUCK_RAW_VALUES.contains(&raw) {
                match camera_lux() {
                    Some(cam) => {
                        apply_percent(target_percent(cam));
                        true
                    }
                    None => {
                        if raw == 0.0 {
                            apply_percent(10);
                            true
                        } else {
                            false
                        }
                    }
                }
            } else {
                apply_percent(target_percent(lux));
                true
            }
        }
    }
}

fn restore() {
    if mode() == "auto" {
        apply_auto();
    } else {
        let _ = Command::new(BRIGHTNESSCTL)
            .args(["-c", "backlight", "-r"])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    }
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

        let (raw, als_lux) = match read_als_raw_lux() {
            Some(v) => v,
            None => {
                thread::sleep(Duration::from_secs(2));
                continue;
            }
        };

        if STUCK_RAW_VALUES.contains(&raw) {
            stuck_count += 1;
        } else {
            stuck_count = 0;
        }

        let source = source_mode();
        let mut use_camera = source == "camera" || (source == "auto" && stuck_count >= 3);
        if source == "als" {
            use_camera = false;
        }

        let lux;
        if use_camera {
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
                        log("built-in light sensor stuck; using camera light estimate");
                        last_source = Some("camera");
                    }
                }
                None => {
                    // Sensor stuck and camera unavailable: leave brightness alone.
                    if !camera_fail_logged {
                        log("light sensor stuck and camera unavailable; holding brightness");
                        camera_fail_logged = true;
                    }
                    thread::sleep(Duration::from_secs(5));
                    continue;
                }
            }
        } else {
            lux = als_lux;
            camera_fail_logged = false;
            last_source = Some("als");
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

        match last_target {
            None => {
                if brightness_percent() != Some(target) {
                    apply_percent(target);
                }
                last_target = Some(target);
            }
            Some(prev) if target < prev - 1 => {
                // Room got darker: dim right away.
                if brightness_percent() != Some(target) {
                    apply_percent(target);
                }
                last_target = Some(target);
            }
            Some(prev) if target > prev + 2 => {
                // Room got brighter: climb by at most 2 points per 2 s.
                let next_target = target.min(prev + 2);
                if brightness_percent() != Some(next_target) {
                    apply_percent(next_target);
                }
                last_target = Some(next_target);
            }
            _ => {}
        }
        thread::sleep(Duration::from_secs(2));
    }
}

fn usage() {
    eprintln!("usage: bos-auto-brightness daemon|status|on|off|toggle|apply|restore");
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
        "restore" => restore(),
        _ => {
            usage();
            std::process::exit(2);
        }
    }
}

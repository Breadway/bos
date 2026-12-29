//! Wi-Fi, through NetworkManager.

use std::{
    io::Write,
    process::{Command, Stdio},
};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Network {
    pub name: String,
    pub signal: u32,
    pub open: bool,
    pub joined: bool,
}

/// `nmcli -t` puts a backslash before a colon that belongs to a name.
fn cells(line: &str) -> Vec<String> {
    let mut all = vec![String::new()];
    let mut letters = line.chars();
    while let Some(c) = letters.next() {
        match c {
            '\\' => all
                .last_mut()
                .into_iter()
                .for_each(|cell| cell.extend(letters.next())),
            ':' => all.push(String::new()),
            c => all.last_mut().into_iter().for_each(|cell| cell.push(c)),
        }
    }
    all
}

pub fn read(text: &str) -> Vec<Network> {
    let mut all: Vec<Network> = Vec::new();
    for line in text.lines() {
        let [joined, name, signal, security] = &cells(line)[..] else {
            continue;
        };
        // One name often comes from several places. The strongest is listed first.
        if name.is_empty() || all.iter().any(|n| n.name == *name) {
            continue;
        }
        all.push(Network {
            name: name.clone(),
            signal: signal.parse().unwrap_or(0),
            open: security.is_empty() || security == "--",
            joined: joined == "*",
        });
    }
    all
}

fn nmcli(words: &[&str]) -> Option<String> {
    let done = Command::new("nmcli")
        .args(words)
        .env("LC_ALL", "C.UTF-8")
        .output()
        .ok()?;
    done.status
        .success()
        .then(|| String::from_utf8_lossy(&done.stdout).into_owned())
}

/// Takes a few seconds.
pub fn networks() -> Vec<Network> {
    let words = [
        "-t",
        "-f",
        "IN-USE,SSID,SIGNAL,SECURITY",
        "device",
        "wifi",
        "list",
        "--rescan",
        "auto",
    ];
    nmcli(&words).map(|text| read(&text)).unwrap_or_default()
}

pub fn online() -> bool {
    nmcli(&["-t", "-f", "STATE", "general"]).is_some_and(|text| text.starts_with("connected"))
}

pub fn join(name: &str, password: &str) -> Result<(), String> {
    // Asked for on its input, so that the password is not in the list of
    // running programs.
    let child = Command::new("nmcli")
        .args(["--ask", "device", "wifi", "connect", name])
        .env("LC_ALL", "C.UTF-8")
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn();
    let mut child = child.map_err(|e| format!("NetworkManager could not be asked: {e}"))?;
    if let Some(mut to) = child.stdin.take() {
        let _ = writeln!(to, "{password}");
    }
    let right = child.wait().is_ok_and(|status| status.success());
    let why = || format!("Could not connect to {name}. Check the password and try again.");
    if right { Ok(()) } else { Err(why()) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_with_colons_and_doubles_are_read() {
        let all = read("*:Home\\: up:80:WPA2\n :Home\\: up:40:WPA2\n :Cafe:60:\n ::10:WPA2\n");
        assert_eq!(all.len(), 2);
        assert_eq!(
            (all[0].name.as_str(), all[0].joined, all[0].open),
            ("Home: up", true, false)
        );
        assert!(all[1].open && !all[1].joined);
    }
}

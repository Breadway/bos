//! Carries out a plan, and tells how far it is.

use std::{
    io::{BufRead, BufReader, Read, Write},
    process::{Command, Stdio},
    thread,
};

use serde::{Deserialize, Serialize};

use crate::{
    Res, fail,
    layout::{self, Place},
    probe,
    step::{Input, Secret, Step},
    system::{self, Choices, MAPPER, TARGET},
};

#[derive(Clone, Serialize, Deserialize)]
pub struct Answers {
    pub disk: String,
    pub place: Place,
    pub choices: Choices,
    #[serde(default)]
    pub login: String,
    #[serde(default)]
    pub disk_password: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum News {
    /// From 0 to 100, and what is being done.
    Progress(u32, String),
    /// A line for the log.
    Said(String),
    Failed(String),
    Done,
}

pub struct Plan {
    pub steps: Vec<Step>,
    pub erased: Vec<String>,
}

pub fn plan(answers: &Answers) -> Res<Plan> {
    let found = probe::disks()?;
    let Some(found) = found.iter().find(|f| f.disk.path == answers.disk) else {
        return fail(format!("{} is not there any more", answers.disk));
    };
    let choices = &answers.choices;
    let (parts, filesystems) = probe::new_ids()?;
    let layout = layout::plan(&found.disk, answers.place, choices.firmware, &parts)?;
    Ok(Plan {
        steps: system::plan(choices, &answers.disk, &layout, &filesystems)?,
        erased: layout.erased,
    })
}

fn input(step: &Step, answers: &Answers) -> Vec<u8> {
    match &step.input {
        Input::Nothing => Vec::new(),
        Input::Text(text) => text.clone().into(),
        Input::Secret(Secret::Disk) => answers.disk_password.clone().into(),
        Input::Login(name) => format!("{name}:{}\n", answers.login).into(),
    }
}

/// How long a step takes, compared with the others.
fn weight(step: &Step) -> u32 {
    let slow = ["unsquashfs", "kernel", "trust", "clean"];
    match step.command.iter().map(String::as_str).find(|w| slow.contains(w)) {
        Some("unsquashfs") => 300,
        Some("kernel") => 120,
        Some(_) => 30,
        None => 2,
    }
}

fn run(step: &Step, answers: &Answers, tell: &mut dyn FnMut(News), part: &dyn Fn(u32) -> u32) -> Res<()> {
    let name = &step.command[0];
    let mut child = Command::new(name)
        .args(&step.command[1..])
        .env("LC_ALL", "C.UTF-8")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("{name} could not be run: {e}"))?;
    let (to, text) = (child.stdin.take(), input(step, answers));
    let writer = thread::spawn(move || {
        // A program that does not read it all is not an error.
        let _ = to.map(|mut to| to.write_all(&text));
    });
    let errors = child.stderr.take();
    let errors = thread::spawn(move || {
        let mut text = Vec::new();
        let _ = errors.map(|mut e| e.read_to_end(&mut text));
        String::from_utf8_lossy(&text).into_owned()
    });
    let mut last = String::new();
    for line in child
        .stdout
        .take()
        .into_iter()
        .flat_map(|out| BufReader::new(out).split(b'\n'))
    {
        let Ok(line) = line else { break };
        let line = String::from_utf8_lossy(&line).trim().to_owned();
        if let Ok(percent @ 0..=100) = line.parse::<u32>() {
            tell(News::Progress(part(percent), step.title.clone()));
        } else if !line.is_empty() {
            tell(News::Said(line.clone()));
            last = line;
        }
    }
    let status = child.wait().map_err(|e| format!("{name}: {e}"))?;
    let _ = writer.join();
    for line in errors
        .join()
        .unwrap_or_default()
        .lines()
        .filter(|l| !l.trim().is_empty())
    {
        tell(News::Said(line.to_owned()));
        line.trim().clone_into(&mut last);
    }
    if status.success() {
        return Ok(());
    }
    fail(format!("{} did not work: {last}", step.title))
}

/// Let go of everything, also what an earlier try left behind.
fn let_go() {
    for command in [
        &["umount", "--recursive", TARGET][..],
        &["cryptsetup", "close", MAPPER][..],
    ] {
        let _ = Command::new(command[0]).args(&command[1..]).output();
    }
}

pub fn install(answers: &Answers, tell: &mut dyn FnMut(News)) -> Res<()> {
    for (secret, needed) in [
        (&answers.login, true),
        (&answers.disk_password, answers.choices.encrypt),
    ] {
        if needed && (secret.is_empty() || secret.contains(['\n', '\0'])) {
            return fail("A password is missing, or has more than one line");
        }
    }
    let_go();
    let steps = plan(answers)?.steps;
    let all: u32 = steps.iter().map(weight).sum();
    let mut done = 0;
    let mut log = String::new();
    let mut result = Ok(());
    for step in &steps {
        let own = weight(step);
        let part = |percent: u32| (done * 100 + own * percent) / all;
        let mut keep = |news: News| {
            if let News::Said(line) = &news {
                log += line;
                log.push('\n');
            }
            tell(news);
        };
        keep(News::Progress(part(0), step.title.clone()));
        keep(News::Said(format!("$ {}", step.command.join(" "))));
        result = run(step, answers, &mut keep, &part);
        if result.is_err() {
            break;
        }
        done += own;
    }
    // Next to the system it is about, if that is there to write to.
    let _ = std::fs::write(format!("{TARGET}/var/log/bos-install.log"), &log);
    let _ = Command::new("sync").status();
    let_go();
    result
}

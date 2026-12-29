//! `bos-install`: what the window runs with administrator rights.

use std::{io::Read, process::ExitCode};

use bos_install::{
    Res,
    job::{Answers, News, install, plan},
    probe,
};

const USAGE: &str = "Usage: bos-install disks | plan | run

disks  what is on the disks of this computer, in JSON
plan   what would be done, for answers in JSON on the standard input
run    do it, and tell how far it is in lines of JSON";

fn answers() -> Res<Answers> {
    let mut text = String::new();
    std::io::stdin()
        .read_to_string(&mut text)
        .map_err(|e| e.to_string())?;
    let mut answers: Answers =
        serde_json::from_str(&text).map_err(|e| format!("The answers cannot be read: {e}"))?;
    if answers.choices.sources.is_empty() {
        answers.choices.sources.push(probe::source()?);
    }
    Ok(answers)
}

fn tell(news: &News) {
    println!("{}", serde_json::to_string(news).unwrap_or_default());
}

fn go() -> Res<()> {
    match std::env::args().nth(1).as_deref() {
        Some("disks") => {
            let found = serde_json::to_string(&probe::disks()?).map_err(|e| e.to_string())?;
            println!("{found}");
        }
        Some("plan") => {
            let plan = plan(&answers()?)?;
            plan.erased.iter().for_each(|what| println!("ERASED: {what}"));
            plan.steps.iter().for_each(|step| println!("{step}"));
        }
        Some("run") => {
            let done = answers().and_then(|answers| install(&answers, &mut |news| tell(&news)));
            tell(&done.clone().map_or_else(News::Failed, |()| News::Done));
            return done;
        }
        _ => return Err(USAGE.into()),
    }
    Ok(())
}

fn main() -> ExitCode {
    match go() {
        Ok(()) => ExitCode::SUCCESS,
        Err(why) => {
            eprintln!("{why}");
            ExitCode::FAILURE
        }
    }
}

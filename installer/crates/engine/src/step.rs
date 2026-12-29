//! One thing to do. Nothing here does it.

use std::fmt;

/// Never part of a plan, only named in it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Secret {
    Login,
    Disk,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub enum Input {
    #[default]
    Nothing,
    Text(String),
    Secret(Secret),
    /// `name:password`, with the login password.
    Login(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Step {
    /// What the user is told.
    pub title: String,
    pub command: Vec<String>,
    pub input: Input,
}

impl Step {
    pub fn new(title: &str, command: &[&str]) -> Self {
        Self {
            title: title.into(),
            command: command.iter().map(|&word| word.into()).collect(),
            input: Input::Nothing,
        }
    }

    pub fn with(mut self, input: Input) -> Self {
        self.input = input;
        self
    }
}

impl fmt::Display for Step {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}\n    {}", self.title, self.command.join(" "))?;
        match &self.input {
            Input::Nothing => Ok(()),
            Input::Text(text) => text.lines().try_for_each(|line| write!(f, "\n    < {line}")),
            Input::Login(name) => write!(f, "\n    < {name}:the login password"),
            Input::Secret(which) => write!(f, "\n    < the {which:?} password"),
        }
    }
}

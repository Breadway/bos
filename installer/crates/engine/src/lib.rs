//! Installs BOS. What to do is worked out first, as a list of steps that can
//! be printed and tested, and only then done.

pub mod disk;
pub mod job;
pub mod layout;
pub mod probe;
pub mod step;
pub mod system;

pub type Res<T> = Result<T, String>;

pub fn fail<T>(why: impl Into<String>) -> Res<T> {
    Err(why.into())
}

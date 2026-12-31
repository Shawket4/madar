//! The swap: replace a Windows install folder with a staged build, in place.
//!
//! Started by madar-core (`updates.rs`, contract 1) from a fixed path under
//! `%LOCALAPPDATA%\Madar\<app>\updater\`, with:
//!
//! ```text
//! madar-updater.exe --contract 1 --pid <app pid> --install <D> --exe <madar.exe>
//!                   --root <R> --expect <version>+<build> --mode close|restart
//! ```
//!
//! 1. Wait for the app (`--pid`) to exit: its exe and `madar_frb.dll` hold
//!    the folder until then.
//! 2. Check it may write next to `D` (Controlled Folder Access or an ACL
//!    refuses a probe folder): if not, change nothing (`blocked`).
//! 3. `D` → `R\previous`, then `R\staged` → `D`. Both are renames on one
//!    volume, so each is atomic; if the second fails the first is undone at
//!    once. `R\swap.json` records a swap in flight, so a power cut between the
//!    two is put right by the next run (or `--recover`).
//! 4. Start `D\<exe>` (`close`: with `--madar-verify-boot`, which starts the
//!    core, writes `R\boot-ok` and exits unseen; `restart`: normally) and wait
//!    for `R\boot-ok` to name `--expect`. If it never does, the new build goes
//!    to `R\failed`, `R\previous` comes back to `D` and the build is marked bad
//!    (`R\bad-<expect>`), so it is never offered again.
//! 5. Write `R\last-result.json` and a line per step to `R\update.log`.
//!
//! The arguments are a frozen contract: the build installed today starts the
//! NEXT build's helper with them. Add, never change.

use std::collections::HashMap;
use std::ffi::OsString;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

pub const CONTRACT: u32 = 1;
pub const VERIFY_BOOT_ARG: &str = "--madar-verify-boot";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    /// "Restart now": start the new build for the person to use.
    Restart,
    /// At close: verify the new build unseen; nobody is waiting for it.
    Close,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Args {
    pub pid: u32,
    pub install: PathBuf,
    pub exe: String,
    pub root: PathBuf,
    pub expect: String,
    pub mode: Mode,
}

impl Args {
    pub fn staged(&self) -> PathBuf {
        self.root.join("staged")
    }
    pub fn previous(&self) -> PathBuf {
        self.root.join("previous")
    }
    pub fn failed(&self) -> PathBuf {
        self.root.join("failed")
    }
    pub fn boot_ok(&self) -> PathBuf {
        self.root.join("boot-ok")
    }
    pub fn result_file(&self) -> PathBuf {
        self.root.join("last-result.json")
    }
    pub fn bad_marker(&self) -> PathBuf {
        self.root.join(format!("bad-{}", self.expect))
    }
}

pub enum Cmd {
    Run(Args),
    /// Put a swap a power cut interrupted right, and nothing else.
    Recover {
        install: PathBuf,
        root: PathBuf,
    },
}

/// The helper's arguments (without the program name).
pub fn parse(argv: Vec<OsString>) -> Result<Cmd, String> {
    let mut it = argv.into_iter();
    let mut v: HashMap<String, OsString> = HashMap::new();
    let mut recover = false;
    while let Some(a) = it.next() {
        let k = a.to_string_lossy().into_owned();
        match k.as_str() {
            "--recover" => recover = true,
            "--contract" | "--pid" | "--install" | "--exe" | "--root" | "--expect" | "--mode" => {
                let val = it.next().ok_or_else(|| format!("{k} needs a value"))?;
                v.insert(k, val);
            }
            other => return Err(format!("unknown argument {other}")),
        }
    }
    let path = |k: &str| {
        v.get(k)
            .map(PathBuf::from)
            .ok_or_else(|| format!("{k} is missing"))
    };
    let text = |k: &str| {
        v.get(k)
            .map(|s| s.to_string_lossy().into_owned())
            .ok_or_else(|| format!("{k} is missing"))
    };
    if recover {
        return Ok(Cmd::Recover {
            install: path("--install")?,
            root: path("--root")?,
        });
    }
    let contract: u32 = text("--contract")?
        .parse()
        .map_err(|_| "--contract is not a number".to_string())?;
    if contract == 0 || contract > CONTRACT {
        return Err(format!(
            "contract {contract} is newer than this helper's {CONTRACT}"
        ));
    }
    let mode = match text("--mode")?.as_str() {
        "restart" => Mode::Restart,
        "close" => Mode::Close,
        m => return Err(format!("unknown mode {m}")),
    };
    let args = Args {
        pid: text("--pid")?
            .parse()
            .map_err(|_| "--pid is not a number".to_string())?,
        install: path("--install")?,
        exe: text("--exe")?,
        root: path("--root")?,
        expect: text("--expect")?,
        mode,
    };
    if args.exe.contains(['/', '\\']) || args.exe.is_empty() {
        return Err("--exe must be a file name".into());
    }
    Ok(Cmd::Run(args))
}

#[derive(Clone, Debug)]
pub struct Timeouts {
    /// How long the app may take to exit.
    pub app_exit: Duration,
    /// How long the new build may take to start its core.
    pub verify: Duration,
    /// Tries for a rename, or for the start of the new build, that an antivirus
    /// scan or a closing handle may hold up.
    pub rename_tries: u32,
    /// Tries to put the old build back (it must come back).
    pub restore_tries: u32,
    pub pause: Duration,
}

impl Default for Timeouts {
    fn default() -> Self {
        Self {
            app_exit: Duration::from_secs(300),
            verify: Duration::from_secs(180),
            rename_tries: 40,
            restore_tries: 240,
            pause: Duration::from_millis(500),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Outcome {
    /// `updated`, `reverted`, `blocked` (may not write beside the install),
    /// `busy` (the install could not be moved: something holds it), `failed`
    /// (nothing changed, or the old build is back), `app_still_running`,
    /// `broken` (the install folder could not be restored: `--recover`).
    pub result: &'static str,
    pub detail: Option<String>,
}

fn out(result: &'static str, detail: impl Into<Option<String>>) -> Outcome {
    Outcome {
        result,
        detail: detail.into(),
    }
}

fn now() -> String {
    stamp(time::OffsetDateTime::now_utc())
}

/// A log line's time as chrono's `to_rfc3339_opts(SecondsFormat::Secs, true)`
/// wrote it: `2026-12-11T09:07:55Z`, UTC, whole seconds.
fn stamp(at: time::OffsetDateTime) -> String {
    let at = at.to_offset(time::UtcOffset::UTC);
    format!(
        "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}Z",
        at.year(),
        u8::from(at.month()),
        at.day(),
        at.hour(),
        at.minute(),
        at.second()
    )
}

/// One line in `<root>/update.log`.
pub fn log(root: &Path, line: &str) {
    let _ = fs::create_dir_all(root);
    if let Ok(mut f) = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(root.join("update.log"))
    {
        let _ = writeln!(f, "{} helper {line}", now());
    }
}

fn write_atomic(path: &Path, text: &str) -> std::io::Result<()> {
    let tmp = path.with_extension("tmp");
    fs::write(&tmp, text)?;
    fs::rename(&tmp, path)
}

fn journal(root: &Path) -> PathBuf {
    root.join("swap.json")
}

fn write_journal(a: &Args, state: &str) {
    let j = serde_json::json!({ "state": state, "install": a.install, "expect": a.expect, "at": now() });
    let _ = write_atomic(&journal(&a.root), &j.to_string());
}

fn clear_journal(root: &Path) {
    let _ = fs::remove_file(journal(root));
}

/// A swap a power cut (or a killed helper) left between its two renames:
/// the install folder is missing. Put the old build back (else the new one).
pub fn recover_journal(install: &Path, root: &Path) -> Option<&'static str> {
    if !journal(root).exists() {
        return None;
    }
    let fixed = if install.exists() {
        None
    } else if fs::rename(root.join("previous"), install).is_ok() {
        Some("restored the previous build")
    } else if fs::rename(root.join("staged"), install).is_ok() {
        Some("installed the staged build")
    } else if fs::rename(root.join("failed"), install).is_ok() {
        Some("restored the last build")
    } else {
        log(
            root,
            &format!(
                "recover: {} is missing and nothing could be put back",
                install.display()
            ),
        );
        return Some("nothing to restore");
    };
    if let Some(f) = fixed {
        log(root, &format!("recover: {f} to {}", install.display()));
    }
    clear_journal(root);
    fixed
}

fn retry<T>(
    tries: u32,
    pause: Duration,
    mut f: impl FnMut() -> std::io::Result<T>,
) -> std::io::Result<T> {
    let mut last = None;
    for i in 0..tries.max(1) {
        match f() {
            Ok(v) => return Ok(v),
            Err(e) => last = Some(e),
        }
        if i + 1 < tries {
            std::thread::sleep(pause);
        }
    }
    Err(last.unwrap_or_else(|| std::io::Error::other("no try")))
}

/// May this process create, rename and delete folders in `dir`? Controlled
/// Folder Access and a deny ACL both refuse here before anything is moved.
fn probe(dir: &Path) -> std::io::Result<()> {
    let a = dir.join(format!(".madar-probe-{}", std::process::id()));
    let b = dir.join(format!(".madar-probe-{}-b", std::process::id()));
    let _ = fs::remove_dir(&a);
    let _ = fs::remove_dir(&b);
    fs::create_dir(&a)?;
    let renamed = fs::rename(&a, &b);
    let _ = fs::remove_dir(&a);
    let _ = fs::remove_dir(&b);
    renamed
}

fn clear(dir: &Path) -> std::io::Result<()> {
    match fs::remove_dir_all(dir) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e),
        _ => Ok(()),
    }
}

/// Files that are not the app's: carried into the new build's folder (a
/// shortcut or a note someone kept beside the exe). The app's own (`data`,
/// DLLs, exes) come only from the new build.
fn app_like(name: &str) -> bool {
    let n = name.to_ascii_lowercase();
    n == "data" || n.ends_with(".dll") || n.ends_with(".exe") || n.ends_with(".pdb")
}

fn carry_over(a: &Args) {
    let Ok(entries) = fs::read_dir(a.previous()) else {
        return;
    };
    for e in entries.flatten() {
        let name = e.file_name();
        let s = name.to_string_lossy();
        if app_like(&s) || a.install.join(&name).exists() {
            continue;
        }
        match fs::rename(e.path(), a.install.join(&name)) {
            Ok(()) => log(&a.root, &format!("kept {s} in the install folder")),
            Err(err) => log(&a.root, &format!("could not keep {s}: {err}")),
        }
    }
}

/// Wait for `pid` to end; `true` once it has (or it was never there).
pub fn wait_for_exit(pid: u32, timeout: Duration) -> bool {
    if pid == 0 {
        return true;
    }
    #[cfg(windows)]
    {
        use windows_sys::Win32::Foundation::{CloseHandle, WAIT_OBJECT_0};
        use windows_sys::Win32::System::Threading::{
            OpenProcess, WaitForSingleObject, PROCESS_SYNCHRONIZE,
        };
        // SAFETY: plain Win32 calls on a handle this function owns and closes.
        unsafe {
            let h = OpenProcess(PROCESS_SYNCHRONIZE, 0, pid);
            if h.is_null() {
                return true;
            }
            let ms = timeout.as_millis().min(u32::MAX as u128 - 1) as u32;
            let r = WaitForSingleObject(h, ms);
            CloseHandle(h);
            r == WAIT_OBJECT_0
        }
    }
    #[cfg(not(windows))]
    {
        let deadline = Instant::now() + timeout;
        loop {
            let alive = Command::new("kill")
                .arg("-0")
                .arg(pid.to_string())
                .stderr(Stdio::null())
                .status()
                .map(|s| s.success())
                .unwrap_or(false);
            if !alive {
                return true;
            }
            if Instant::now() >= deadline {
                return false;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
    }
}

/// No "the program can't start" or crash dialogs for the builds this
/// process starts to verify: a broken build must exit, not wait for a click.
pub fn quiet_errors() {
    #[cfg(windows)]
    {
        use windows_sys::Win32::System::Diagnostics::Debug::{
            SetErrorMode, SEM_FAILCRITICALERRORS, SEM_NOGPFAULTERRORBOX,
        };
        // SAFETY: sets this process's error mode; no pointers involved.
        unsafe {
            SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
        }
    }
}

/// Start the app. A verify boot inherits the quiet error mode; a build for
/// the person gets the default one and leaves this process's job if it may.
fn spawn_app(cmd: &mut Command, verify: bool) -> std::io::Result<Child> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
        const CREATE_DEFAULT_ERROR_MODE: u32 = 0x0400_0000;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        const CREATE_BREAKAWAY_FROM_JOB: u32 = 0x0100_0000;
        let base = if verify {
            CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW
        } else {
            CREATE_NEW_PROCESS_GROUP | CREATE_DEFAULT_ERROR_MODE
        };
        cmd.creation_flags(base | CREATE_BREAKAWAY_FROM_JOB);
        if let Ok(c) = cmd.spawn() {
            return Ok(c);
        }
        cmd.creation_flags(base);
    }
    let _ = verify;
    cmd.spawn()
}

/// Longer than this, CreateProcess refuses the folder as a working directory
/// ("The directory name is invalid", os error 267: found on the Windows
/// runner); the app reads `data\` beside its exe, not from the working
/// directory, so it then starts in the helper's own folder.
const MAX_WORKING_DIR: usize = 240;

fn app_command(a: &Args) -> Command {
    let mut cmd = Command::new(a.install.join(&a.exe));
    // As a double-click starts it: in its own folder, with this environment
    // (the app's own, which started this helper).
    if a.install.as_os_str().len() < MAX_WORKING_DIR {
        cmd.current_dir(&a.install);
    }
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    cmd
}

/// After a failed attempt in restart mode, the person gets their app back.
fn relaunch_old(a: &Args, o: Outcome) -> Outcome {
    if a.mode == Mode::Restart && a.install.join(&a.exe).is_file() {
        match spawn_app(&mut app_command(a), false) {
            Ok(c) => log(
                &a.root,
                &format!("started the installed build again (pid {})", c.id()),
            ),
            Err(e) => log(
                &a.root,
                &format!("could not start the installed build: {e}"),
            ),
        }
    }
    o
}

fn marker_ok(a: &Args) -> bool {
    fs::read_to_string(a.boot_ok())
        .map(|s| s.trim() == a.expect)
        .unwrap_or(false)
}

fn launch_and_verify(a: &Args, t: &Timeouts, start: Start<'_>) -> Result<(), String> {
    let mut cmd = app_command(a);
    if a.mode == Mode::Close {
        cmd.arg(VERIFY_BOOT_ARG);
    }
    // Tried again only while the start itself is refused (an antivirus scan holds
    // the exe that was just moved in): no process exists then. One that started
    // is never started a second time, whatever it does.
    let mut child = retry(t.rename_tries, t.pause, || {
        start(&mut cmd, a.mode == Mode::Close)
    })
    .map_err(|e| format!("could not start {}: {e}", a.install.join(&a.exe).display()))?;
    log(
        &a.root,
        &format!("started the new build (pid {}, {:?})", child.id(), a.mode),
    );
    let deadline = Instant::now() + t.verify;
    loop {
        if marker_ok(a) {
            if a.mode == Mode::Close {
                // It exits on its own right after the marker; never leave it.
                let end = Instant::now() + Duration::from_secs(30);
                while child.try_wait().ok().flatten().is_none() && Instant::now() < end {
                    std::thread::sleep(Duration::from_millis(100));
                }
                if child.try_wait().ok().flatten().is_none() {
                    let _ = child.kill();
                    let _ = child.wait();
                }
            }
            return Ok(());
        }
        match child.try_wait() {
            Ok(Some(status)) => {
                std::thread::sleep(Duration::from_millis(300));
                if marker_ok(a) {
                    return Ok(());
                }
                return Err(format!(
                    "the new build exited ({status}) before its core started"
                ));
            }
            Ok(None) => {}
            Err(e) => return Err(format!("could not watch the new build: {e}")),
        }
        if Instant::now() >= deadline {
            let _ = child.kill();
            let _ = child.wait();
            return Err(format!(
                "the new build did not start within {} s",
                t.verify.as_secs()
            ));
        }
        std::thread::sleep(Duration::from_millis(200));
    }
}

/// Starts the new build: the command, and whether it is started unseen.
pub type Start<'a> = &'a mut dyn FnMut(&mut Command, bool) -> std::io::Result<Child>;

/// The whole swap. Writes `last-result.json` and returns what it wrote.
pub fn run(a: &Args, t: &Timeouts) -> Outcome {
    run_starting(a, t, &mut spawn_app)
}

/// [`run`] with another way to start the new build, for the tests.
#[doc(hidden)]
pub fn run_starting(a: &Args, t: &Timeouts, start: Start<'_>) -> Outcome {
    log(
        &a.root,
        &format!(
            "start {} ({:?}): pid {}, install {}, expect {}",
            env!("CARGO_PKG_VERSION"),
            a.mode,
            a.pid,
            a.install.display(),
            a.expect
        ),
    );
    if let Some(f) = recover_journal(&a.install, &a.root) {
        log(
            &a.root,
            &format!("an interrupted swap was put right first: {f}"),
        );
    }
    let o = swap(a, t, start);
    let j = serde_json::json!({
        "result": o.result,
        "detail": o.detail,
        "to": a.expect,
        "at": now(),
        "helper": env!("CARGO_PKG_VERSION"),
    });
    let _ = write_atomic(&a.result_file(), &j.to_string());
    log(
        &a.root,
        &format!(
            "result {}{}",
            o.result,
            o.detail
                .as_deref()
                .map(|d| format!(": {d}"))
                .unwrap_or_default()
        ),
    );
    o
}

fn swap(a: &Args, t: &Timeouts, start: Start<'_>) -> Outcome {
    if !wait_for_exit(a.pid, t.app_exit) {
        return out(
            "app_still_running",
            format!(
                "pid {} still running after {} s",
                a.pid,
                t.app_exit.as_secs()
            ),
        );
    }
    let staged = a.staged();
    if !staged.join(&a.exe).is_file() {
        return relaunch_old(
            a,
            out("failed", format!("nothing staged at {}", staged.display())),
        );
    }
    if !a.install.join(&a.exe).is_file() {
        return out("failed", format!("no {} in {}", a.exe, a.install.display()));
    }
    let Some(parent) = a.install.parent() else {
        return out("failed", "the install folder has no parent".to_string());
    };
    if let Err(e) = probe(parent) {
        return relaunch_old(
            a,
            out(
                "blocked",
                format!("may not write in {}: {e}", parent.display()),
            ),
        );
    }
    if let Err(e) = clear(&a.previous()) {
        return relaunch_old(
            a,
            out(
                "failed",
                format!("could not clear the last previous build: {e}"),
            ),
        );
    }
    let _ = clear(&a.failed());

    write_journal(a, "swapping");
    if let Err(e) = retry(t.rename_tries, t.pause, || {
        fs::rename(&a.install, a.previous())
    }) {
        clear_journal(&a.root);
        return relaunch_old(
            a,
            out(
                "busy",
                format!("could not move the installed build aside: {e}"),
            ),
        );
    }
    if let Err(e) = retry(t.rename_tries, t.pause, || fs::rename(&staged, &a.install)) {
        return match retry(t.restore_tries, t.pause, || {
            fs::rename(a.previous(), &a.install)
        }) {
            Ok(()) => {
                clear_journal(&a.root);
                relaunch_old(
                    a,
                    out(
                        "failed",
                        format!(
                            "could not move the new build in ({e}); the installed build is back"
                        ),
                    ),
                )
            }
            Err(e2) => out(
                "broken",
                format!("could not move the new build in ({e}) nor the old one back ({e2})"),
            ),
        };
    }
    log(&a.root, "swapped; verifying the new build");
    write_journal(a, "verifying");
    let _ = fs::remove_file(a.boot_ok());
    // An older try's result is not this build's: it reads the file as it starts.
    let _ = fs::remove_file(a.result_file());
    match launch_and_verify(a, t, start) {
        Ok(()) => {
            carry_over(a);
            clear_journal(&a.root);
            out("updated", None)
        }
        Err(why) => {
            log(&a.root, &format!("{why}; putting the previous build back"));
            if let Err(e) = retry(t.rename_tries, t.pause, || {
                fs::rename(&a.install, a.failed())
            }) {
                clear_journal(&a.root);
                return out(
                    "failed",
                    format!("{why}; and the new build could not be moved aside: {e}"),
                );
            }
            if let Err(e) = retry(t.restore_tries, t.pause, || {
                fs::rename(a.previous(), &a.install)
            }) {
                // The install folder must exist: the new build back is better than none.
                let back = fs::rename(a.failed(), &a.install);
                return out(
                    "broken",
                    format!(
                        "{why}; the previous build could not come back ({e}); new build back: {}",
                        back.is_ok()
                    ),
                );
            }
            clear_journal(&a.root);
            let _ = fs::write(a.bad_marker(), why.as_bytes());
            relaunch_old(a, out("reverted", Some(why)))
        }
    }
}

#[cfg(test)]
mod stamp_tests {
    use super::stamp;
    use time::{Date, Month, PrimitiveDateTime, Time, UtcOffset};

    fn at(
        ymd: (i32, Month, u8),
        hms: (u8, u8, u8),
        nanos: u32,
        offset_h: i8,
    ) -> time::OffsetDateTime {
        let date = Date::from_calendar_date(ymd.0, ymd.1, ymd.2).unwrap();
        let time = Time::from_hms_nano(hms.0, hms.1, hms.2, nanos).unwrap();
        PrimitiveDateTime::new(date, time)
            .assume_offset(UtcOffset::from_hms(offset_h, 0, 0).unwrap())
    }

    /// Recorded from chrono 0.4.45: `to_rfc3339_opts(SecondsFormat::Secs, true)`
    /// of the same instants as `DateTime<Utc>`.
    #[test]
    fn a_log_stamp_is_what_chrono_wrote() {
        assert_eq!(
            stamp(at((2026, Month::December, 11), (9, 7, 55), 999_000_000, 3)),
            "2026-12-11T06:07:55Z"
        );
        assert_eq!(
            stamp(at((2026, Month::December, 11), (9, 7, 55), 0, 0)),
            "2026-12-11T09:07:55Z"
        );
        assert_eq!(
            stamp(at((99, Month::January, 2), (3, 4, 5), 500_000_000, 0)),
            "0099-01-02T03:04:05Z"
        );
        assert_eq!(
            stamp(at((2026, Month::June, 1), (0, 0, 0), 1, 0)),
            "2026-06-01T00:00:00Z"
        );
    }
}

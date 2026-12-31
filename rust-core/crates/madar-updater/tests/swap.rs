//! The swap, with real processes: `madar-fake-app` stands in for madar.exe
//! (copied in as `madar.exe`), and the helper binary itself is started the
//! way madar-core starts it. Everything here runs on every OS; the Windows
//! behaviours (a running exe or an open DLL holding the folder, access
//! denied, long paths, the real Desktop layout) run on the windows-2025
//! runner (`.github/workflows/ota-windows.yml`).

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

use madar_updater::{run, run_starting, Args, Mode, Outcome, Timeouts};

const FAKE: &str = env!("CARGO_BIN_EXE_madar-fake-app");
const HELPER: &str = env!("CARGO_BIN_EXE_madar-updater");

fn temp(name: &str) -> PathBuf {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let d = std::env::temp_dir().join(format!("madar-swap-{name}-{}-{nanos}", std::process::id()));
    fs::create_dir_all(&d).unwrap();
    d
}

/// A copy of an exe that can be started at once. On Unix a program of its own
/// writes it: the tests run side by side, and a process another one starts
/// while this one holds the file open for writing would hold it too, for a
/// moment in which Linux refuses to start it ("Text file busy"). The helper
/// itself writes no exe, so a real swap has no such moment.
fn copy_exe(from: &str, to: &Path) {
    if cfg!(unix) {
        let copied = Command::new("cp").arg(from).arg(to).status().unwrap();
        assert!(copied.success());
    } else {
        fs::copy(from, to).unwrap();
    }
}

/// A build folder like CI's zip: the exe, the Rust core DLL, the Flutter DLL
/// and `data/`, each naming its version so a test can tell builds apart.
fn build(dir: &Path, version: &str, behavior: &str, root: &Path) {
    fs::create_dir_all(dir.join("data").join("flutter_assets")).unwrap();
    copy_exe(FAKE, &dir.join("madar.exe"));
    fs::write(dir.join("madar_frb.dll"), format!("core {version}")).unwrap();
    fs::write(
        dir.join("flutter_windows.dll"),
        format!("flutter {version}"),
    )
    .unwrap();
    fs::write(dir.join("data").join("app.so"), format!("aot {version}")).unwrap();
    fs::write(
        dir.join("data")
            .join("flutter_assets")
            .join("AssetManifest.bin"),
        version,
    )
    .unwrap();
    let cfg = serde_json::json!({ "root": root, "version": version, "behavior": behavior, "stay_secs": 4 });
    fs::write(dir.join("fake.json"), cfg.to_string()).unwrap();
}

fn version_of(dir: &Path) -> String {
    fs::read_to_string(dir.join("madar_frb.dll")).unwrap_or_default()
}

struct Case {
    args: Args,
}

/// `<base>/Desktop/Madar` holding `old`, `<base>/LocalAppData/Madar/pos/staged`
/// holding `new`.
fn case(base: &Path, old: &str, new: &str, new_behavior: &str, mode: Mode) -> Case {
    case_at(
        &base.join("Desktop").join("Madar"),
        &base.join("LocalAppData").join("Madar").join("pos"),
        old,
        new,
        new_behavior,
        mode,
    )
}

fn case_at(
    install: &Path,
    root: &Path,
    old: &str,
    new: &str,
    new_behavior: &str,
    mode: Mode,
) -> Case {
    build(install, old, "ok", root);
    build(&root.join("staged"), new, new_behavior, root);
    Case {
        args: Args {
            pid: 0,
            install: install.to_path_buf(),
            exe: "madar.exe".into(),
            root: root.to_path_buf(),
            expect: new.into(),
            mode,
        },
    }
}

fn fast() -> Timeouts {
    Timeouts {
        app_exit: Duration::from_secs(30),
        verify: Duration::from_secs(20),
        rename_tries: 10,
        restore_tries: 20,
        pause: Duration::from_millis(200),
    }
}

fn result_json(root: &Path) -> serde_json::Value {
    serde_json::from_str(&fs::read_to_string(root.join("last-result.json")).unwrap()).unwrap()
}

#[test]
fn swaps_in_place_keeps_previous_and_verifies_unseen() {
    let base = temp("swap");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    let o = run(&c.args, &fast());
    assert_eq!(o.result, "updated", "{o:?}");
    assert_eq!(
        version_of(&c.args.install),
        "core 0.22.0+40",
        "the Rust core DLL is the new one"
    );
    assert_eq!(
        fs::read_to_string(c.args.install.join("data").join("app.so")).unwrap(),
        "aot 0.22.0+40"
    );
    assert_eq!(
        version_of(&c.args.previous()),
        "core 0.21.9+30",
        "the old build is kept as previous"
    );
    assert!(!c.args.staged().exists());
    assert_eq!(fs::read_to_string(c.args.boot_ok()).unwrap(), "0.22.0+40");
    assert_eq!(result_json(&c.args.root)["result"], "updated");
    assert!(
        !c.args.root.join("swap.json").exists(),
        "no swap left in flight"
    );
    let log = fs::read_to_string(c.args.root.join("update.log")).unwrap();
    assert!(log.contains("result updated"), "{log}");
}

#[test]
fn restart_mode_starts_the_new_build_for_the_person() {
    let base = temp("restart");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "stay", Mode::Restart);
    // An earlier try failed and nobody pressed OK on it.
    fs::write(c.args.result_file(), r#"{"result":"blocked"}"#).unwrap();
    let o = run(&c.args, &fast());
    assert_eq!(o.result, "updated", "{o:?}");
    assert_eq!(version_of(&c.args.install), "core 0.22.0+40");
    assert!(
        !c.args.root.join("read-at-start.json").exists(),
        "the new build read an older try's result"
    );
}

#[test]
fn waits_for_the_running_app_to_exit() {
    let base = temp("wait");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    // The installed build is running from the folder (as madar.exe would be,
    // with madar_frb.dll loaded): on Windows the folder cannot move until it exits.
    let cfg = serde_json::json!({ "version": "0.21.9+30", "behavior": "stay", "stay_secs": 3 });
    fs::write(c.args.install.join("fake.json"), cfg.to_string()).unwrap();
    let mut app = Command::new(c.args.install.join("madar.exe"))
        .current_dir(&c.args.install)
        .spawn()
        .unwrap();
    let args = Args {
        pid: app.id(),
        ..c.args.clone()
    };
    // Reaped as it exits (on Unix an unreaped child stays visible to `kill -0`).
    let reaper = std::thread::spawn(move || app.wait());
    let t0 = Instant::now();
    let o = run(&args, &fast());
    let waited = t0.elapsed();
    let _ = reaper.join();
    assert_eq!(o.result, "updated", "{o:?}");
    assert!(
        waited >= Duration::from_millis(2500),
        "it did not wait for the app: {waited:?}"
    );
    assert_eq!(version_of(&args.install), "core 0.22.0+40");
}

#[test]
fn an_app_that_never_exits_changes_nothing() {
    let base = temp("stuck");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    let cfg = serde_json::json!({ "version": "0.21.9+30", "behavior": "stay", "stay_secs": 20 });
    fs::write(c.args.install.join("fake.json"), cfg.to_string()).unwrap();
    let mut app = Command::new(c.args.install.join("madar.exe"))
        .spawn()
        .unwrap();
    let args = Args {
        pid: app.id(),
        ..c.args.clone()
    };
    let t = Timeouts {
        app_exit: Duration::from_secs(2),
        ..fast()
    };
    let o = run(&args, &t);
    let _ = app.kill();
    let _ = app.wait();
    assert_eq!(o.result, "app_still_running");
    assert_eq!(version_of(&args.install), "core 0.21.9+30");
    assert!(
        args.staged().join("madar.exe").is_file(),
        "the staged build waits for the next close"
    );
}

#[test]
fn a_new_build_that_crashes_is_rolled_back() {
    let base = temp("crash");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "crash", Mode::Close);
    let o = run(&c.args, &fast());
    assert_eq!(o.result, "reverted", "{o:?}");
    assert_eq!(
        version_of(&c.args.install),
        "core 0.21.9+30",
        "the old build is back, whole"
    );
    assert_eq!(
        fs::read_to_string(c.args.install.join("data").join("app.so")).unwrap(),
        "aot 0.21.9+30"
    );
    assert_eq!(version_of(&c.args.failed()), "core 0.22.0+40");
    assert!(c.args.bad_marker().is_file(), "never offered again");
    assert!(!c.args.root.join("swap.json").exists());
}

#[test]
fn a_new_build_that_hangs_is_stopped_and_rolled_back() {
    let base = temp("hang");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "hang", Mode::Close);
    let t = Timeouts {
        verify: Duration::from_secs(3),
        ..fast()
    };
    let o = run(&c.args, &t);
    assert_eq!(o.result, "reverted", "{o:?}");
    assert!(o.detail.unwrap().contains("did not start"));
    assert_eq!(version_of(&c.args.install), "core 0.21.9+30");
}

/// The swap, with the first `refused` starts of the new build refused as an
/// antivirus holding the exe does. How often it was tried, and how often a
/// build was started.
fn refusing(c: &Case, refused: u32) -> (Outcome, u32, u32) {
    let (mut tries, mut started) = (0, 0);
    let t = Timeouts {
        pause: Duration::from_millis(5),
        ..fast()
    };
    let o = run_starting(&c.args, &t, &mut |cmd, _| {
        tries += 1;
        if tries <= refused {
            return Err(std::io::Error::other("the file is in use"));
        }
        started += 1;
        cmd.spawn()
    });
    (o, tries, started)
}

#[test]
fn a_start_that_is_refused_for_a_moment_is_tried_again() {
    let base = temp("start-again");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    let (o, tries, started) = refusing(&c, 2);
    assert_eq!((o.result, tries, started), ("updated", 3, 1), "{o:?}");
    assert_eq!(version_of(&c.args.install), "core 0.22.0+40");
    assert!(!c.args.bad_marker().exists());
}

#[test]
fn a_start_that_stays_refused_puts_the_old_build_back() {
    let base = temp("start-never");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    let (o, tries, started) = refusing(&c, u32::MAX);
    assert_eq!((o.result, tries, started), ("reverted", 10, 0), "{o:?}");
    assert_eq!(version_of(&c.args.install), "core 0.21.9+30");
    assert!(c.args.bad_marker().is_file());
}

/// It ran, so a second one could run beside it: whatever it did, it is started
/// once.
#[test]
fn a_new_build_that_started_and_failed_is_not_started_again() {
    for behavior in ["crash", "wrong", "hang"] {
        let base = temp(&format!("start-once-{behavior}"));
        let c = case(&base, "0.21.9+30", "0.22.0+40", behavior, Mode::Close);
        let t = Timeouts {
            verify: Duration::from_secs(2),
            ..fast()
        };
        let mut started = 0;
        let o = run_starting(&c.args, &t, &mut |cmd, _| {
            started += 1;
            cmd.spawn()
        });
        assert_eq!((o.result, started), ("reverted", 1), "{behavior}: {o:?}");
        assert_eq!(version_of(&c.args.install), "core 0.21.9+30");
    }
}

#[test]
fn a_marker_for_another_build_does_not_count() {
    let base = temp("wrong");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "wrong", Mode::Close);
    let o = run(&c.args, &fast());
    assert_eq!(o.result, "reverted", "{o:?}");
    assert_eq!(version_of(&c.args.install), "core 0.21.9+30");
}

#[test]
fn a_restart_that_fails_gives_the_person_the_old_build_back() {
    let base = temp("restart-fail");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "crash", Mode::Restart);
    let o = run(&c.args, &fast());
    assert_eq!(o.result, "reverted");
    let log = fs::read_to_string(c.args.root.join("update.log")).unwrap();
    assert!(log.contains("started the installed build again"), "{log}");
}

#[test]
fn a_file_someone_kept_beside_the_exe_comes_along() {
    let base = temp("carry");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    fs::write(c.args.install.join("notes.txt"), "printer is COM3").unwrap();
    fs::write(
        c.args.install.join("old_plugin.dll"),
        "gone in the new build",
    )
    .unwrap();
    assert_eq!(run(&c.args, &fast()).result, "updated");
    assert_eq!(
        fs::read_to_string(c.args.install.join("notes.txt")).unwrap(),
        "printer is COM3"
    );
    assert!(
        !c.args.install.join("old_plugin.dll").exists(),
        "a DLL the new build dropped stays out"
    );
}

#[test]
fn nothing_staged_changes_nothing() {
    let base = temp("nothing");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    fs::remove_dir_all(c.args.staged()).unwrap();
    let o = run(&c.args, &fast());
    assert_eq!(o.result, "failed");
    assert_eq!(version_of(&c.args.install), "core 0.21.9+30");
}

#[test]
fn a_power_cut_between_the_renames_is_put_right() {
    let base = temp("power");
    let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    // The first rename happened, the second did not: no install folder.
    fs::rename(&c.args.install, c.args.previous()).unwrap();
    fs::write(c.args.root.join("swap.json"), r#"{"state":"swapping"}"#).unwrap();
    assert!(!c.args.install.exists());
    // The helper binary's own recover mode, as support would run it.
    let st = Command::new(HELPER)
        .arg("--recover")
        .arg("--install")
        .arg(&c.args.install)
        .arg("--root")
        .arg(&c.args.root)
        .status()
        .unwrap();
    assert!(st.success());
    assert_eq!(version_of(&c.args.install), "core 0.21.9+30");
    assert!(!c.args.root.join("swap.json").exists());

    // And the next update run does it by itself before anything else.
    fs::rename(&c.args.install, c.args.previous()).unwrap();
    fs::write(c.args.root.join("swap.json"), r#"{"state":"swapping"}"#).unwrap();
    let o = run(&c.args, &fast());
    assert_eq!(o.result, "updated", "{o:?}");
    assert_eq!(version_of(&c.args.install), "core 0.22.0+40");
}

/// The helper as madar-core starts it: a separate process, every path an
/// argument. Spaces, Arabic and a path past 260 characters must survive the
/// command line and the file system.
fn run_binary(c: &Case) -> std::process::ExitStatus {
    Command::new(HELPER)
        .arg("--contract")
        .arg("1")
        .arg("--pid")
        .arg("0")
        .arg("--install")
        .arg(&c.args.install)
        .arg("--exe")
        .arg("madar.exe")
        .arg("--root")
        .arg(&c.args.root)
        .arg("--expect")
        .arg(&c.args.expect)
        .arg("--mode")
        .arg("close")
        .status()
        .unwrap()
}

#[test]
fn spaces_and_arabic_in_every_path() {
    let base = temp("names");
    let install = base.join("سطح المكتب").join("Madar POS — كاشير");
    let root = base.join("Local App Data").join("مدار").join("pos");
    let c = case_at(&install, &root, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    let st = run_binary(&c);
    assert!(
        st.success(),
        "{st:?}: {}",
        fs::read_to_string(root.join("update.log")).unwrap_or_default()
    );
    assert_eq!(version_of(&install), "core 0.22.0+40");
    assert_eq!(version_of(&root.join("previous")), "core 0.21.9+30");
}

/// Paths past 260 characters INSIDE the build (deep `data\flutter_assets`
/// files under a long Desktop or user name) unzip, move and come back: std
/// takes the long-path route by itself. The exe's own path stays under 260,
/// as it must for Windows to start it at all (the next test).
#[test]
fn files_deeper_than_260_characters_move_with_the_build() {
    let base = temp("long");
    let mut install = base.clone();
    while install.to_string_lossy().len() < 150 {
        install = install.join("a-long-folder-name");
    }
    let install = install.join("Madar");
    let root = base.join("Local App Data").join("Madar").join("pos");
    let c = case_at(&install, &root, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
    let mut deep = c.args.staged().join("data").join("flutter_assets");
    while deep.to_string_lossy().len() < 320 {
        deep = deep.join("packages-design_system-assets");
    }
    fs::create_dir_all(&deep).unwrap();
    fs::write(deep.join("IBMPlexSansArabic-Bold.ttf"), "font").unwrap();
    let st = run_binary(&c);
    assert!(
        st.success(),
        "{st:?}: {}",
        fs::read_to_string(root.join("update.log")).unwrap_or_default()
    );
    assert_eq!(version_of(&install), "core 0.22.0+40");
    let moved = install
        .join(deep.strip_prefix(c.args.staged()).unwrap())
        .join("IBMPlexSansArabic-Bold.ttf");
    assert!(moved.to_string_lossy().len() > 260);
    assert_eq!(fs::read_to_string(moved).unwrap(), "font");
}

#[test]
fn bad_arguments_are_refused_without_touching_anything() {
    let st = Command::new(HELPER)
        .arg("--contract")
        .arg("2")
        .status()
        .unwrap();
    assert_eq!(st.code(), Some(2));
    let st = Command::new(HELPER).arg("--whatever").status().unwrap();
    assert_eq!(st.code(), Some(2));
    let st = Command::new(HELPER)
        .args([
            "--contract",
            "1",
            "--pid",
            "0",
            "--install",
            "x",
            "--exe",
            "..\\evil.exe",
            "--root",
            "r",
            "--expect",
            "1+1",
            "--mode",
            "close",
        ])
        .status()
        .unwrap();
    assert_eq!(st.code(), Some(2));
}

#[cfg(windows)]
mod windows {
    use super::*;
    use std::os::windows::fs::OpenOptionsExt;

    const FILE_SHARE_READ: u32 = 1;

    /// Open a file the way a loaded DLL is held: readable by others, never
    /// deletable or movable (no FILE_SHARE_DELETE).
    fn hold(path: &Path) -> fs::File {
        fs::OpenOptions::new()
            .read(true)
            .share_mode(FILE_SHARE_READ)
            .open(path)
            .unwrap()
    }

    #[test]
    fn a_dll_held_open_for_a_moment_is_waited_out() {
        let base = temp("held");
        let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
        let f = hold(&c.args.install.join("madar_frb.dll"));
        let t = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_secs(1));
            drop(f);
        });
        let o = run(&c.args, &fast());
        t.join().unwrap();
        assert_eq!(o.result, "updated", "{o:?}");
        assert_eq!(version_of(&c.args.install), "core 0.22.0+40");
    }

    #[test]
    fn a_dll_that_stays_held_leaves_the_old_build_whole() {
        let base = temp("held-forever");
        let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
        let f = hold(&c.args.install.join("madar_frb.dll"));
        let t = Timeouts {
            rename_tries: 3,
            ..fast()
        };
        let o = run(&c.args, &t);
        drop(f);
        assert_eq!(o.result, "busy", "{o:?}");
        assert_eq!(version_of(&c.args.install), "core 0.21.9+30");
        assert_eq!(
            fs::read_to_string(c.args.install.join("data").join("app.so")).unwrap(),
            "aot 0.21.9+30"
        );
        assert!(
            c.args.staged().join("madar.exe").is_file(),
            "staged, for the next close"
        );
        assert!(!c.args.previous().exists(), "nothing half-swapped");
    }

    /// Windows lets a folder move while an exe in it runs (the image is
    /// mapped with share-delete; found on the runner), so a running app does
    /// NOT stop the swap by itself. That is why the helper waits for the app's
    /// pid first (`waits_for_the_running_app_to_exit`). Without that wait the
    /// old app would keep running from `previous`, as here.
    #[test]
    fn a_running_exe_does_not_hold_its_folder_so_the_helper_waits_for_the_app() {
        let base = temp("running");
        let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
        let cfg =
            serde_json::json!({ "version": "0.21.9+30", "behavior": "stay", "stay_secs": 30 });
        fs::write(c.args.install.join("fake.json"), cfg.to_string()).unwrap();
        let mut app = Command::new(c.args.install.join("madar.exe"))
            .spawn()
            .unwrap();
        std::thread::sleep(Duration::from_millis(500));
        let o = run(&c.args, &fast());
        let still_running = app.try_wait().unwrap().is_none();
        let _ = app.kill();
        let _ = app.wait();
        assert_eq!(o.result, "updated", "{o:?}");
        assert!(still_running, "the old app ran on, from previous");
        assert_eq!(version_of(&c.args.previous()), "core 0.21.9+30");
    }

    #[test]
    fn the_new_build_held_open_is_undone_and_the_old_build_comes_back() {
        let base = temp("staged-held");
        let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
        let f = hold(&c.args.staged().join("madar_frb.dll"));
        let t = Timeouts {
            rename_tries: 3,
            ..fast()
        };
        let o = run(&c.args, &t);
        drop(f);
        assert_eq!(o.result, "failed", "{o:?}");
        assert_eq!(
            version_of(&c.args.install),
            "core 0.21.9+30",
            "the first rename was undone"
        );
        assert!(!c.args.previous().exists());
        assert!(!c.args.root.join("swap.json").exists());
    }

    fn icacls(args: &[&str]) {
        let st = Command::new("icacls").args(args).status().unwrap();
        assert!(st.success(), "icacls {args:?}");
    }

    fn me() -> String {
        std::env::var("USERNAME").unwrap()
    }

    /// Controlled Folder Access answers "access denied" to an app it does
    /// not trust. A deny ACE on the Desktop does the same to this process.
    #[test]
    fn access_denied_like_controlled_folder_access_changes_nothing() {
        let base = temp("denied");
        let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
        let desktop = c
            .args
            .install
            .parent()
            .unwrap()
            .to_string_lossy()
            .into_owned();
        let deny = format!("{}:(AD,WD,DC)", me());
        icacls(&[&desktop, "/deny", &deny]);
        let o = run(&c.args, &fast());
        icacls(&[&desktop, "/remove:d", &me()]);
        assert_eq!(o.result, "blocked", "{o:?}");
        assert!(o.detail.unwrap().to_lowercase().contains("denied"));
        assert_eq!(version_of(&c.args.install), "core 0.21.9+30");
        assert!(c.args.staged().join("madar.exe").is_file());
        assert!(!c.args.previous().exists());
        // Allowed again (the person allowed the helper): the next close installs.
        assert_eq!(run(&c.args, &fast()).result, "updated");
    }

    /// The install folder itself may not move (no delete on it, no
    /// delete-child on the Desktop; either one allows a rename, found on the
    /// runner) while new folders may still be made and moved beside it: the
    /// probe passes, the move does not, nothing is half-done.
    #[test]
    fn an_install_folder_that_may_not_move_changes_nothing() {
        let base = temp("nomove");
        let c = case(&base, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
        let install = c.args.install.to_string_lossy().into_owned();
        let desktop = c
            .args
            .install
            .parent()
            .unwrap()
            .to_string_lossy()
            .into_owned();
        icacls(&[&install, "/deny", &format!("{}:(DE)", me())]);
        icacls(&[&desktop, "/deny", &format!("{}:(DC)", me())]);
        let t = Timeouts {
            rename_tries: 3,
            ..fast()
        };
        let o = run(&c.args, &t);
        icacls(&[&install, "/remove:d", &me()]);
        icacls(&[&desktop, "/remove:d", &me()]);
        assert!(matches!(o.result, "busy" | "blocked"), "{o:?}");
        assert_eq!(version_of(&c.args.install), "core 0.21.9+30");
        assert!(c.args.staged().join("madar.exe").is_file());
    }

    /// Windows cannot start an exe whose own path is past 260 characters
    /// ("cannot find the path", found on the runner; Explorer cannot either,
    /// so no till runs from such a folder). Should one try, the new build
    /// never starts and the old one comes back whole: never a broken install.
    #[test]
    fn an_exe_path_past_260_characters_rolls_back_whole() {
        let base = temp("toolong");
        let mut install = base.clone();
        while install.to_string_lossy().len() < 280 {
            install = install.join("a-rather-long-folder-name-for-a-till");
        }
        let install = install.join("Madar");
        let root = base.join("root");
        let c = case_at(&install, &root, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
        let o = run(&c.args, &fast());
        assert_eq!(o.result, "reverted", "{o:?}");
        assert_eq!(version_of(&install), "core 0.21.9+30");
        assert!(c.args.bad_marker().is_file());
    }

    /// The real layout, `C:\Users\<runner>\Desktop\Madar`, with the root under
    /// `%LOCALAPPDATA%`. Only on the CI runner (it would touch a real Desktop).
    #[test]
    fn the_real_desktop_layout() {
        if std::env::var("MADAR_OTA_REAL_LAYOUT").as_deref() != Ok("1") {
            eprintln!("skipped: set MADAR_OTA_REAL_LAYOUT=1 (CI runner only)");
            return;
        }
        let install = PathBuf::from(std::env::var("USERPROFILE").unwrap())
            .join("Desktop")
            .join("Madar");
        let root = PathBuf::from(std::env::var("LOCALAPPDATA").unwrap())
            .join("Madar")
            .join("pos-swap-test");
        let _ = fs::remove_dir_all(&install);
        let _ = fs::remove_dir_all(&root);
        let c = case_at(&install, &root, "0.21.9+30", "0.22.0+40", "ok", Mode::Close);
        let st = run_binary(&c);
        assert!(
            st.success(),
            "{}",
            fs::read_to_string(root.join("update.log")).unwrap_or_default()
        );
        assert_eq!(version_of(&install), "core 0.22.0+40");
        assert_eq!(version_of(&root.join("previous")), "core 0.21.9+30");
        let _ = fs::remove_dir_all(&install);
        let _ = fs::remove_dir_all(&root);
    }
}

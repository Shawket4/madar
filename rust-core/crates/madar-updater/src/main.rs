// No console window on the till: this runs while the app is closing.
#![windows_subsystem = "windows"]

use madar_updater::{parse, quiet_errors, recover_journal, run, Cmd, Timeouts};

fn main() {
    let argv: Vec<_> = std::env::args_os().skip(1).collect();
    let code = match parse(argv) {
        Ok(Cmd::Run(args)) => {
            quiet_errors();
            if run(&args, &Timeouts::default()).result == "updated" {
                0
            } else {
                1
            }
        }
        Ok(Cmd::Recover { install, root }) => {
            recover_journal(&install, &root);
            0
        }
        Err(e) => {
            eprintln!("madar-updater: {e}");
            2
        }
    };
    std::process::exit(code);
}

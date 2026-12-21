//! Serial ports and raw device nodes on Linux and macOS: the poll-based write
//! loop both the `/dev/usb/lpN` node and a USB-serial port use, and the
//! termios setup for a serial printer (raw, 8N1, no flow control).

use std::fs::{File, OpenOptions};
use std::io;
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::fs::OpenOptionsExt;

use crate::model::{self, from_io};
use crate::{PrintError, WRITE_TIMEOUT};

/// Write all of `bytes` to a non-blocking `fd`. Before each write, wait for
/// the fd to take data; `WRITE_TIMEOUT` with nothing taken is
/// [`PrintError::Timeout`]. The timeout is for no progress, not for a chunk's
/// total, so a slow serial line that keeps draining never times out.
pub(crate) fn write_all_poll(fd: RawFd, path: &str, bytes: &[u8]) -> Result<(), PrintError> {
    let timeout_ms = WRITE_TIMEOUT.as_millis().min(i32::MAX as u128) as libc::c_int;
    model::write_chunked(bytes, |chunk| loop {
        let mut p = libc::pollfd {
            fd,
            events: libc::POLLOUT,
            revents: 0,
        };
        // SAFETY: `p` is a valid pollfd and nfds is 1.
        let r = unsafe { libc::poll(&mut p, 1, timeout_ms) };
        if r < 0 {
            let e = io::Error::last_os_error();
            if e.kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return Err(from_io(&e, path));
        }
        if r == 0 {
            return Err(PrintError::Timeout);
        }
        // SAFETY: `chunk` is a valid readable slice of the given length.
        let n = unsafe { libc::write(fd, chunk.as_ptr().cast(), chunk.len()) };
        if n < 0 {
            let e = io::Error::last_os_error();
            match e.kind() {
                io::ErrorKind::Interrupted | io::ErrorKind::WouldBlock => continue,
                _ => return Err(from_io(&e, path)),
            }
        }
        return Ok(n as usize);
    })
}

/// The termios speed constant for a baud rate the till offers.
fn speed(baud: u32) -> Result<libc::speed_t, PrintError> {
    #[cfg(target_os = "linux")]
    {
        Ok(match baud {
            9600 => libc::B9600,
            19200 => libc::B19200,
            38400 => libc::B38400,
            57600 => libc::B57600,
            115200 => libc::B115200,
            _ => return Err(PrintError::Io(format!("unsupported baud rate {baud}"))),
        })
    }
    #[cfg(not(target_os = "linux"))]
    {
        // macOS takes the number itself.
        if matches!(baud, 9600 | 19200 | 38400 | 57600 | 115200) {
            Ok(baud as libc::speed_t)
        } else {
            Err(PrintError::Io(format!("unsupported baud rate {baud}")))
        }
    }
}

/// Open the serial port `path` raw at `baud` (8N1, no flow control), write
/// `bytes` and wait for them to leave.
pub(crate) fn write(path: &str, bytes: &[u8], baud: u32) -> Result<(), PrintError> {
    let speed = speed(baud)?;
    let file: File = OpenOptions::new()
        .read(true)
        .write(true)
        .custom_flags(libc::O_NOCTTY | libc::O_NONBLOCK)
        .open(path)
        .map_err(|e| from_io(&e, path))?;
    let fd = file.as_raw_fd();
    // SAFETY: termios is plain data; tcgetattr fills it.
    let mut t: libc::termios = unsafe { std::mem::zeroed() };
    // SAFETY: fd is open; `t` is a valid termios.
    if unsafe { libc::tcgetattr(fd, &mut t) } != 0 {
        return Err(from_io(&io::Error::last_os_error(), path));
    }
    // SAFETY: `t` is a valid termios; these only edit it.
    unsafe {
        libc::cfmakeraw(&mut t);
        t.c_cflag |= libc::CLOCAL | libc::CREAD;
        t.c_cflag &= !libc::CRTSCTS;
        t.c_cc[libc::VMIN] = 0;
        t.c_cc[libc::VTIME] = 0;
        libc::cfsetispeed(&mut t, speed);
        libc::cfsetospeed(&mut t, speed);
    }
    // SAFETY: fd is open; `t` is initialised.
    if unsafe { libc::tcsetattr(fd, libc::TCSANOW, &t) } != 0 {
        return Err(from_io(&io::Error::last_os_error(), path));
    }
    write_all_poll(fd, path, bytes)?;
    // SAFETY: fd is open. A drain that fails (a pty, a port that went away)
    // is not a print failure: the bytes were accepted.
    unsafe { libc::tcdrain(fd) };
    Ok(())
}

#[cfg(all(test, target_os = "linux"))]
mod tests {
    use super::*;
    use std::io::Read;
    use std::os::fd::FromRawFd;

    fn pattern(n: usize) -> Vec<u8> {
        (0..n).map(|i| ((i * 7 + i / 256) % 256) as u8).collect()
    }

    #[test]
    fn serial_write_over_a_pty_is_byte_exact() {
        let (mut master, mut slave_fd) = (0, 0);
        let mut name = [0 as libc::c_char; 128];
        // SAFETY: valid out-pointers; name is large enough for a pty path.
        let rc = unsafe {
            libc::openpty(
                &mut master,
                &mut slave_fd,
                name.as_mut_ptr(),
                std::ptr::null(),
                std::ptr::null(),
            )
        };
        assert_eq!(rc, 0);
        // SAFETY: openpty returned a NUL-terminated name.
        let path = unsafe { std::ffi::CStr::from_ptr(name.as_ptr()) }
            .to_string_lossy()
            .into_owned();
        // Keep the slave open here so the master never sees a hang-up.
        let mut data: Vec<u8> = (0..=255u8).collect();
        data.extend(pattern(20 * 1024));
        let total = data.len();
        let writer = {
            let (path, data) = (path.clone(), data.clone());
            std::thread::spawn(move || write(&path, &data, 9600))
        };
        // SAFETY: master is a valid open fd we own.
        let mut m = unsafe { File::from_raw_fd(master) };
        let mut got = Vec::new();
        let mut buf = [0u8; 4096];
        while got.len() < total {
            let n = m.read(&mut buf).unwrap();
            assert!(n > 0);
            got.extend_from_slice(&buf[..n]);
        }
        writer.join().unwrap().unwrap();
        assert_eq!(got, data);
        // SAFETY: slave_fd is ours.
        unsafe { libc::close(slave_fd) };
    }

    #[test]
    fn unknown_baud_is_an_error() {
        assert!(matches!(
            write("/dev/null", b"x", 1234),
            Err(PrintError::Io(_))
        ));
    }

    #[test]
    fn missing_port_is_not_found() {
        assert_eq!(
            write("/dev/definitely-not-here", b"x", 9600),
            Err(PrintError::NotFound)
        );
    }
}

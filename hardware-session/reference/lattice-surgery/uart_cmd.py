#!/usr/bin/env python3
"""Run shell commands on the A72 Linux console and print their output.

    uart_cmd.py TTY LOG TIMEOUT_S CMD [CMD ...]

Each command is sent with CR; output is read until the busybox prompt
(`coyote-a72:... #`) returns or TIMEOUT_S passes (exit 2). The raw bytes are
appended to LOG; stdout gets the text with CR removed.
"""
import os, select, sys, time

PROMPT = b"coyote-a72:"


def run(fd, log, cmd, timeout):
    os.write(fd, cmd.encode() + b"\r")
    buf, end = b"", time.time() + timeout
    while time.time() < end:
        if select.select([fd], [], [], 0.2)[0]:
            chunk = os.read(fd, 4096)
            buf += chunk
            log.write(chunk)
            log.flush()
            lines = buf.rstrip().splitlines()
            if buf.rstrip().endswith(b"#") and lines and PROMPT in lines[-1]:
                return buf, True
    return buf, False


def main():
    tty, log_path, timeout = sys.argv[1], sys.argv[2], float(sys.argv[3])
    fd = os.open(tty, os.O_RDWR | os.O_NOCTTY)
    ok = True
    with open(log_path, "ab") as log:
        for cmd in [""] + sys.argv[4:]:
            out, done = run(fd, log, cmd, timeout)
            sys.stdout.write(out.decode(errors="replace").replace("\r", ""))
            sys.stdout.flush()
            if not done:
                print(f"\nUART_TIMEOUT after {timeout:.0f} s waiting for the prompt after {cmd!r}")
                ok = False
                break
    sys.exit(0 if ok else 2)


if __name__ == "__main__":
    main()

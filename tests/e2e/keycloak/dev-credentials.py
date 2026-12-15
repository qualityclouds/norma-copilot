#!/usr/bin/env python3
"""Reads the dev user of the qc-api-call skill: the user name from ~/.config/qc-api/credentials.ini and the password from
the credential store of the harness. The password goes to the file DIR/pw (mode 600), never to the output or a command line.
Usage: dev-credentials.py DIR  (prints the user name). NORMA_HARNESS_LIB is the lib folder of the norma-harness plugin."""
import configparser
import glob
import os
import sys
from pathlib import Path


def harness_lib():
    given = os.environ.get("NORMA_HARNESS_LIB")
    if given:
        return given
    found = sorted(glob.glob(str(Path.home() / ".claude/plugins/cache/norma-harness/norma-harness/*/lib")), key=os.path.getmtime)
    return found[-1] if found else None


def main(folder):
    lib = harness_lib()
    if not lib:
        sys.exit("dev-credentials: the norma-harness plugin lib folder was not found (set NORMA_HARNESS_LIB)")
    sys.path.insert(0, lib)
    import secret_store

    config = configparser.ConfigParser(interpolation=None)
    config.read(Path.home() / ".config/qc-api/credentials.ini", encoding="utf-8")
    user = config.get("dev", "username", fallback="").strip()
    password = secret_store.get("qc-api/dev/password")
    if not user or not password:
        sys.exit("dev-credentials: the dev user or password of qc-api-call is not set")
    target = Path(folder) / "pw"
    descriptor = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w") as handle:
        handle.write(password + "\n")
    print(user)


if __name__ == "__main__":
    main(sys.argv[1])

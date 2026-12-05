"""Installs an app on the Pi for Lab Monitor. Streamed over SSH like collector.py:

    ssh <host> python3 - '<recipe json>' < installer.py

1. Downloads the recipe's URL into ~/lab-apps/<id>: git repositories are cloned, .tar/.zip
   archives unpacked, anything else (a compose.yaml, a script) saved as is. Files already
   in the folder (data kept from an earlier install) are never overwritten.
2. Writes the recipe's files (such as a generated compose.yaml) into the folder.
3. Writes the app's details to .lab/app.json and each command to .lab/<command>.sh,
   so they can be read and edited on the Pi.
4. Runs .lab/setup.sh in the app's folder.

Progress goes to stdout, problems to stderr, and it exits non-zero if a step fails.
Standard library only.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.parse
import urllib.request
import zipfile

APPS_DIR = os.path.expanduser("~/lab-apps")
COMMANDS = ("setup", "update", "uninstall", "start", "stop")


class InstallError(Exception):
    pass


def validate(recipe):
    app_id = recipe.get("id", "")
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,39}", app_id):
        raise InstallError("The app id must be lowercase letters, digits and dashes.")
    url = (recipe.get("url") or "").strip()
    if url and not re.match(r"(https?://|ssh://|git@)", url):
        raise InstallError("The download URL must start with https://, http://, ssh:// or git@.")
    for name in recipe.get("files") or {}:
        if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9._-]*|\.env", name):
            raise InstallError(f"Can't write a file called {name!r}: use a plain file name.")
    port = recipe.get("web_port")
    if port is not None and not (isinstance(port, int) and 0 < port < 65536):
        raise InstallError("The web port must be a number from 1 to 65535.")
    return app_id, url


def is_git(url):
    if url.endswith(".git") or url.startswith(("git@", "ssh://")):
        return True
    # Repository pages like https://github.com/owner/repo answer git's own protocol.
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0")
    r = subprocess.run(["git", "ls-remote", "--exit-code", url, "HEAD"], env=env,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
    return r.returncode == 0


def fetch(url, dest):
    """Puts what `url` points to into the empty folder `dest`."""
    if is_git(url):
        print(f"Cloning {url}", flush=True)
        r = subprocess.run(["git", "clone", "--depth", "1", url, dest],
                           env=dict(os.environ, GIT_TERMINAL_PROMPT="0"),
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=1800)
        if r.returncode != 0:
            raise InstallError(f"git clone failed:\n{r.stdout.strip()}")
        return
    print(f"Downloading {url}", flush=True)
    name = os.path.basename(urllib.parse.urlparse(url).path) or "download"
    tmp = os.path.join(dest, ".download")
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "lab-monitor-installer"})
        with urllib.request.urlopen(req, timeout=60) as resp, open(tmp, "wb") as f:
            shutil.copyfileobj(resp, f)
    except Exception as e:
        raise InstallError(f"Download failed: {e}")
    unpack(tmp, dest, name)


def unpack(path, dest, name):
    """Unpacks an archive into `dest` (or keeps the file as `name`), then lifts a single
    top-level folder up a level, the way most release archives are packed."""
    if tarfile.is_tarfile(path):
        with tarfile.open(path) as t:
            if hasattr(tarfile, "data_filter"):
                t.extractall(dest, filter="data")    # refuses paths outside dest, devices, setuid
            else:
                for m in t.getmembers():
                    if m.name.startswith("/") or ".." in m.name.split("/") or not (m.isfile() or m.isdir()):
                        raise InstallError(f"Refusing unsafe archive entry: {m.name}")
                t.extractall(dest)
        os.remove(path)
    elif zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as z:
            for n in z.namelist():
                if n.startswith("/") or ".." in n.split("/"):
                    raise InstallError(f"Refusing unsafe archive entry: {n}")
            z.extractall(dest)
        os.remove(path)
    else:
        os.replace(path, os.path.join(dest, name))
        return
    entries = os.listdir(dest)
    if len(entries) == 1 and os.path.isdir(os.path.join(dest, entries[0])):
        inner = os.path.join(dest, entries[0])
        for e in os.listdir(inner):
            os.replace(os.path.join(inner, e), os.path.join(dest, e))
        os.rmdir(inner)


def merge(src, dest):
    """Moves everything from `src` into `dest`, keeping whatever `dest` already has."""
    for e in os.listdir(src):
        s, d = os.path.join(src, e), os.path.join(dest, e)
        if not os.path.lexists(d):
            os.replace(s, d)
        elif os.path.isdir(s) and os.path.isdir(d) and not os.path.islink(d):
            merge(s, d)


def write_lab(folder, recipe):
    lab = os.path.join(folder, ".lab")
    os.makedirs(lab, exist_ok=True)
    meta = {k: recipe.get(k) for k in ("name", "summary", "symbol", "url", "web_port")}
    with open(os.path.join(lab, "app.json"), "w") as f:
        json.dump(meta, f, indent=2)
    for c in COMMANDS:
        text = (recipe.get(c) or "").strip()
        with open(os.path.join(lab, c + ".sh"), "w") as f:
            # set -e: a multi-line script stops at the first failing command.
            f.write(f"# {c} for {meta['name']}. Runs in this app's folder.\nset -e\n{text}\n" if text else "")


def install(recipe):
    app_id, url = validate(recipe)
    folder = os.path.join(APPS_DIR, app_id)
    if os.path.exists(os.path.join(folder, ".lab", "app.json")):
        raise InstallError(f"{app_id} is already installed in {folder}.")
    os.makedirs(folder, exist_ok=True)
    if url:
        staging = tempfile.mkdtemp(prefix=f".{app_id}-", dir=APPS_DIR)
        try:
            fetch(url, staging)
            merge(staging, folder)
        finally:
            shutil.rmtree(staging, ignore_errors=True)
    for name, text in (recipe.get("files") or {}).items():
        with open(os.path.join(folder, name), "w") as f:
            f.write(text if text.endswith("\n") else text + "\n")
    write_lab(folder, recipe)
    if (recipe.get("setup") or "").strip():
        print("Running setup", flush=True)
        r = subprocess.run(["sh", ".lab/setup.sh"], cwd=folder, stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=3600)
        print(r.stdout, flush=True)
        if r.returncode != 0:
            tail = "\n".join(r.stdout.strip().splitlines()[-40:])
            raise InstallError(f"Setup stopped with exit code {r.returncode}. "
                               f"The app stays installed so you can fix it and choose Update, or uninstall it.\n\n{tail}")
    print(f"Installed {recipe.get('name')} in {folder}", flush=True)


def main():
    try:
        install(json.loads(sys.argv[1]))
    except InstallError as e:
        print(str(e), file=sys.stderr)
        sys.exit(1)
    except subprocess.TimeoutExpired as e:
        print(f"Timed out: {' '.join(map(str, e.cmd))}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()

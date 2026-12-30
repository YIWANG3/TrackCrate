"""Build the private, relocatable runtime for the native Apple Silicon app."""
from pathlib import Path
from subprocess import check_output, run
from tempfile import TemporaryDirectory
import hashlib
import os
import platform
import shutil
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / ".build/standalone-work"
LOCK = ROOT / "Scripts/media-requirements.txt"
PYTHON = "3.13.12"
DENO = "2.9.9"
FFMPEG = "8.0.4"
CONFIG = ("--disable-autodetect --disable-doc --disable-debug --disable-ffplay --disable-shared "
          "--enable-static --enable-gpl --enable-zlib --enable-bzlib --enable-iconv --enable-audiotoolbox "
          "--enable-videotoolbox --enable-securetransport --disable-x86asm --cc=clang")


def command(*args, **kwargs):
    run(args, check=True, **kwargs)


def fetch(path, url, checksum):
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists():
        command("curl", "-fsSL", "--proto", "=https", "--retry", "2", "-o", path, url)
    if hashlib.sha256(path.read_bytes()).hexdigest() != checksum:
        raise SystemExit(f"Check failed for {path}. Remove it and retry.")
    return path


def python_tools(root):
    runtime = CACHE / "runtime"
    env = dict(os.environ, UV_PYTHON_INSTALL_DIR=str(runtime), UV_CACHE_DIR=str(ROOT / ".build/uv-cache"))
    base = runtime / f"cpython-{PYTHON}-macos-aarch64-none"
    if not base.exists():
        command("uv", "python", "install", "--no-bin", PYTHON, env=env)
    dest = root / "lib/python3.13"
    shutil.copytree(base / "lib/python3.13", dest, ignore=shutil.ignore_patterns(
        "site-packages", "__pycache__", "*.pyc", "test", "tests", "tkinter", "idlelib", "_tkinter*", "_ctypes_test*"))
    lib = root / "lib/libpython3.13.dylib"
    shutil.copy2(base / "lib" / lib.name, lib)
    command("install_name_tool", "-id", "@rpath/" + lib.name, lib)
    command("codesign", "--force", "-s", "-", lib)
    python = root / "bin/python3"
    shutil.copy2(base / "bin/python3.13", python)
    site = dest / "site-packages"
    command("uv", "pip", "install", "--python", base / "bin/python3.13", "--target", site,
            "--link-mode", "copy", "--no-deps", "-r", LOCK, env=env)
    shutil.rmtree(site / "bin", ignore_errors=True)
    shutil.copy2(LOCK, root)
    for name, entry in [("bili", "-c 'from bili_cli.cli import cli; cli()'"),
                        ("yt-dlp", "-m yt_dlp --no-plugin-dirs")]:
        script = root / "bin" / name
        script.write_text('#!/bin/sh\nbin=${0%/*}\nexport PATH="$bin:$PATH"\nexec "$bin/python3" -I -B ' + entry + ' "$@"\n')
        script.chmod(0o755)


def native_tools(root):
    url = f"https://ffmpeg.org/releases/ffmpeg-{FFMPEG}.tar.xz"
    archive = fetch(CACHE / "ffmpeg" / url.split("/")[-1], url,
                    "4ac09a40b68b0d5328c195b264ed92021d821bfc26dfba80c3be25c47aec2e3a")
    source = CACHE / "ffmpeg-aarch64" / f"ffmpeg-{FFMPEG}"
    if not all((source / name).is_file() for name in ("ffmpeg", "ffprobe")):
        source.parent.mkdir(exist_ok=True)
        command("tar", "-xJf", archive, "-C", source.parent)
        command("./configure", *CONFIG.split(), cwd=source)
        command("make", "-j", str(os.cpu_count() or 4), "EXTRALIBS=-liconv", "ffmpeg", "ffprobe", cwd=source)
    for name in ("ffmpeg", "ffprobe"):
        shutil.copy2(source / name, root / "bin" / name)
    shutil.copy2(source / "COPYING.GPLv2", root / "FFmpeg-COPYING.GPLv2")
    (root / "FFmpeg-build.txt").write_text(f"{url}\n./configure {CONFIG}\nmake EXTRALIBS=-liconv ffmpeg ffprobe\n")
    deno = fetch(CACHE / f"deno-{DENO}-aarch64.zip",
                 f"https://github.com/denoland/deno/releases/download/v{DENO}/deno-aarch64-apple-darwin.zip",
                 "09a92f9c78ae8f6215631156dd5585f038aa81f9e20d185d6f8a7dcfe925e17f")
    license_file = fetch(CACHE / f"deno-{DENO}-LICENSE.md", f"https://raw.githubusercontent.com/denoland/deno/v{DENO}/LICENSE.md",
                         "f62497fffecc0852960c8d3e6934b9db86d16396e9b604072e923892cae3a588")
    shutil.copy2(license_file, root / "Deno-LICENSE.md")
    with zipfile.ZipFile(deno) as archive:
        Path(archive.extract("deno", root / "bin")).chmod(0o755)


def sign(root, identity):
    for file in root.rglob("*"):
        if not file.is_file() or not (file.suffix in {".dylib", ".so"} or
                                       file.parent == root / "bin" and file.name not in {"bili", "yt-dlp"}):
            continue
        deps = check_output(["otool", "-arch", "arm64", "-L", file], text=True).splitlines()[1:]
        # otool includes a dylib's install name before its actual dependencies.
        if file.suffix == ".dylib":
            deps = deps[1:]
        if any(not line.strip().startswith(("/System/", "/usr/lib/", "@")) for line in deps):
            raise SystemExit(f"Non-portable dependency of {file}: {deps}")
        options = ["--options", "runtime", "--timestamp"] if identity != "-" else []
        command("codesign", "--force", "--sign", identity, *options, file)


def verify(root):
    with TemporaryDirectory() as work:
        env = dict(HOME=work, TMPDIR=work, PATH="/usr/bin:/bin", LANG="en_US.UTF-8")
        for name in ("yt-dlp", "bili", "deno", "ffmpeg", "ffprobe"):
            option = "-version" if name.startswith("ff") else "--version"
            version = check_output([root / "bin" / name, option], env=env, cwd=work, text=True)
            print(name, version.splitlines()[0])
        env["PATH"] = str(root / "bin") + ":" + env["PATH"]
        command(root / "bin/python3", "-I", "-B", ROOT / "Tests/BiliMediaTests.py", cwd=work, env=env)
        command(root / "bin/ffmpeg", "-v", "error", "-f", "lavfi", "-i", "anullsrc", "-t", "0.1",
                "-c:a", "aac", "silence.m4a", cwd=work, env=env)
        command(root / "bin/ffprobe", "-v", "error", "-show_entries", "stream=codec_name", "silence.m4a", cwd=work, env=env)


if __name__ == "__main__":
    destination = Path(sys.argv[1]).resolve()
    if sys.argv[2] == "--verify":
        verify(destination)
    else:
        if platform.machine() != "arm64" or destination.name != "MediaTools":
            raise SystemExit("This standalone target requires an arm64 Mac and a MediaTools destination.")
        CACHE.mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(dir=CACHE) as work:
            tools = Path(work) / "MediaTools"
            (tools / "bin").mkdir(parents=True)
            python_tools(tools)
            native_tools(tools)
            sign(tools, sys.argv[2])
            verify(tools)
            if destination.exists():
                shutil.rmtree(destination)
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(tools, destination)

"""Anonymous media operations for the Python environment that provides bili."""
import asyncio
import json
import os
import re
import sys
from urllib.parse import urlsplit
from urllib.request import getproxies_environment, proxy_bypass_environment

# bilibili-api needs Brotli 1.1, and aiohttp 3.14 can only read "br" replies with 1.2. When aiohttp doesn't find it,
# it doesn't ask for them.
sys.modules["brotli"] = sys.modules["brotlicffi"] = None
import aiohttp
del sys.modules["brotli"], sys.modules["brotlicffi"]
from bili_cli import client, payloads
from bilibili_api import HEADERS, request_settings
from bili_cli.exceptions import AuthenticationError, NetworkError, NotFoundError, RateLimitError


def readable(data, frames):
    """The SDK fails on a picture codec it has no name for, even when only the sound is wanted."""
    dash = data.get("dash")
    if not dash:
        return data
    pictures = []
    if frames:
        # H.265 comes as "hev1" or "hvc1", and the SDK only knows the first.
        named = [dict(row, codecs=row.get("codecs", "").replace("hvc1", "hev1")) for row in dash.get("video") or []]
        pictures = [row for row in named if any(codec.value in row["codecs"] for codec in client.video.VideoCodecs)]
    return dict(data, dash=dict(dash, video=pictures))


def stream(data, frames):
    # bili audio targets speech recognition and caps ordinary audio at 64K.
    # Use its own SDK picker with its native quality range, before passing
    # the chosen stream to bili-cli's downloader. Never join unrelated parts.
    video = client.video
    detector = video.VideoDownloadURLDataDetecter(readable(data, frames))
    if len(data.get("durl") or []) > 1:
        # The SDK only returns the first file of a segmented legacy upload.
        raise ValueError("segmented media")
    flac = ((data.get("dash") or {}).get("flac") or {}).get("audio")
    choices = detector.detect_best_streams(video_max_quality=video.VideoQuality._720P,
                                           no_dolby_audio=bool(flac))
    if detector.check_flv_mp4_stream():
        if len(choices) != 1:
            raise ValueError("segmented media")
        chosen = choices[0]
    else:
        chosen = choices[0 if frames else 1]
    if not chosen:
        raise NotFoundError("no public stream")
    return secure_url(chosen.url)


def secure_url(url):
    if url.startswith("http://"):
        url = "https://" + url[7:]
    parts = urlsplit(url)
    if parts.scheme != "https" or not parts.hostname or parts.username or parts.password:
        raise ValueError("invalid media address")
    return url


async def bounded_range(request, handler):
    # Bilibili's CDN expects an inclusive end even for the first byte range.
    # The CLI advances the offset and verifies each Content-Range and ETag.
    match = re.fullmatch(r"bytes=(\d+)-", request.headers.get("Range", ""))
    if match:
        start = int(match[1])
        request.headers["Range"] = f"bytes={start}-{start + (10 << 20) - 1}"
    response = await handler(request)
    # The app reads the current staged file size. Report the size of the whole
    # object, never an individual range or the signed URL.
    if match and match[1] == "0" and response.status in (200, 206):
        content_range = response.headers.get("Content-Range", "")
        total = content_range.partition("/")[2] if response.status == 206 else str(response.content_length)
        if total.isdigit():
            print(f"TC:0:{total}", file=sys.stderr, flush=True)
    return response


async def download(urls, name):
    # Use the pinned bili-cli transfer routine with a session that respects
    # the user's network settings. Each mirror writes a fresh staged file.
    timeout = aiohttp.ClientTimeout(total=90, sock_connect=15, sock_read=45)
    async with aiohttp.ClientSession(timeout=timeout, trust_env=True, auto_decompress=False,
                                     middlewares=(bounded_range,)) as session:
        for index, url in enumerate(urls):
            try:
                return await client._download_audio_mirror(session, url, os.path.abspath(name))
            except (aiohttp.ClientError, TimeoutError, NetworkError) as exc:
                if index + 1 == len(urls) or getattr(exc, "status", 0) in (401, 403, 412, 429):
                    raise


async def search(phrase):
    # The CLI's default JSON formatter drops the thumbnail used by the panel.
    rows = await client.search_video(phrase)
    return [dict(payloads.normalize_search_video(row), pic=row.get("pic")) for row in rows[:20]]


async def handle(action, bv, page, cached=None, part=None):
    if not re.fullmatch(r"BV[0-9a-zA-Z]{10}", bv) or not 1 <= page <= 3:
        raise ValueError("invalid video")
    # "page" paginates comments only. A selected video part is independent of it.
    if part is not None and (action not in {"audio", "streams"} or type(part) is not int or part < 1):
        raise ValueError("invalid part")
    if action == "subtitles":
        _, cues = await client.get_video_subtitle(bv)
        return {"bvid": bv, "items": cues}
    if action == "comments":
        comments = await client.get_video_comments(bv, page=page)
        return {"bvid": bv, "comments": comments}
    if action not in {"info", "audio", "streams", "frames"}:
        raise ValueError("invalid action")
    info = cached or await client.get_video_info(bv)
    if info.get("bvid") != bv:
        raise ValueError("wrong video")
    result = {key: info.get(key) for key in ("bvid", "title", "aid", "cid", "desc", "duration", "pic")}
    result["owner"] = {"name": (info.get("owner") or {}).get("name")}
    result["pages"] = [{key: part.get(key) for key in ("page", "part", "duration", "cid")}
                       for part in info.get("pages") or []]
    if action == "info":
        return result
    pages = result["pages"]
    cid, index, key, title, duration = info.get("cid"), 0, bv, info.get("title"), info.get("duration")
    if part is not None:
        # Never use the upload's top-level CID for a selected part, including P1.
        matches = [(i, p) for i, p in enumerate(pages) if type(p["page"]) is int and p["page"] == part]
        if len(matches) != 1:
            raise ValueError("invalid part")
        index, selected = matches[0]
        cid = selected["cid"]
        if type(cid) is not int or cid <= 0:
            raise ValueError("missing part cid")
        key = f"{bv}-p{part}"
        title = " ".join((selected["part"] or "").split()) or f"P{part}"
        duration = selected["duration"]
    elif len(pages) > 1:
        raise ValueError("multipart")
    if not hasattr(client, "_download_audio_mirror") or not hasattr(client, "_stream_urls"):
        raise ImportError("bilibili-cli needs ranged download support")
    source = client.video.Video(bvid=bv)
    data = await source.get_download_url(page_index=index, cid=cid)
    url = stream(data, action == "frames")
    urls = list(dict.fromkeys(secure_url(candidate) for candidate in client._stream_urls(data, url)))
    if action == "streams":
        return {"id": key, "bvid": bv, "urls": urls, "info": result}
    name = "clip.mp4" if action == "frames" else "source.m4a"
    size = await download(urls, name)
    if not size or os.stat(name).st_size != size:
        raise ValueError("empty output")
    return {"id": key, "bvid": bv, "info": result, "title": title, "thumbnail": info.get("pic"),
            "uploader": (info.get("owner") or {}).get("name"), "duration": duration}


def error_code(exc):
    if isinstance(exc, ImportError):
        return "need_setup"
    code = getattr(exc, "status", None) or getattr(exc, "code", None)
    if isinstance(exc, RateLimitError) or code in (-412, 412, 429) or "HTTP 429" in str(exc):
        return "rate_limited"
    if code == -352 or "HTTP 412" in str(exc):
        return "verification"
    if isinstance(exc, AuthenticationError) or code in (-101, -111, 401):
        return "not_authenticated"
    if isinstance(exc, NotFoundError) or code in (-404, 403, 404, 62002, 62004):
        return "not_found"
    if isinstance(exc, (TimeoutError, asyncio.TimeoutError)):
        return "timeout"
    if isinstance(exc, (NetworkError, aiohttp.ClientError, client.NetworkException)):
        return "network_error"
    if str(exc) == "multipart":
        return "multipart"
    return "upstream_error"


if __name__ == "__main__":
    try:
        proxies = getproxies_environment()
        if proxies.get("https") and not proxy_bypass_environment("api.bilibili.com", proxies):
            request_settings.set_proxy(proxies["https"])
            # Some configured HTTP proxies already decompress Brotli responses.
            HEADERS["Accept-Encoding"] = "identity"
        request_settings.set_timeout(14)
        if sys.argv[1] == "search":
            response = asyncio.run(search(sys.argv[2]))
        else:
            cached = sys.stdin.read()
            response = asyncio.run(handle(sys.argv[1], sys.argv[2], int(sys.argv[3]),
                                          json.loads(cached) if cached else None,
                                          int(sys.argv[4]) if len(sys.argv) > 4 else None))
        print(json.dumps({"ok": True, "data": response}, ensure_ascii=False))
    except Exception as exc:
        # Do not pass signed addresses or response bodies to the UI.
        error = {"code": error_code(exc)}
        delay = (getattr(exc, "headers", None) or {}).get("Retry-After", "")
        if delay.isdigit() and len(delay) <= 8:
            error["retry_after_seconds"] = int(delay)
        print(json.dumps({"ok": False, "error": error}))
        sys.exit(1)

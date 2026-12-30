"""Offline tests against the installed bili-cli and its actual stream picker."""
import asyncio
from contextlib import redirect_stderr
from io import StringIO
from types import SimpleNamespace
import os
import sys
import tempfile
import shutil
import subprocess
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
import bili_media as media  # It decides how aiohttp is loaded.
from aiohttp import web


BV = "BV1gb4y127eg"
INFO = {"bvid": BV, "title": "Test", "pages": [{"cid": 7}], "owner": {"name": "U"}}
DASH = {"dash": {
    "video": [{"id": 64, "baseUrl": "https://example.org/frame", "codecs": "avc1"}],
    "audio": [{"id": code, "baseUrl": f"https://example.org/{quality}"}
              for code, quality in [(30232, 132), (30280, 192), (30216, 64)]]}}


class MediaTest(unittest.TestCase):
    def test_stream(self):
        self.assertEqual(media.stream(DASH, False), "https://example.org/192")
        self.assertEqual(media.stream(DASH, True), "https://example.org/frame")
        single = {"dash": dict(DASH["dash"], audio=DASH["dash"]["audio"][-1:])}
        self.assertEqual(media.stream(single, False), "https://example.org/64")
        flac = {"audio": {"id": 30251, "base_url": "https://example.org/flac"}}
        self.assertEqual(media.stream({"dash": dict(DASH["dash"], flac=flac)}, False), "https://example.org/flac")
        with self.assertRaises(ValueError):
            media.stream({"format": "mp4", "durl": [{"url": "file:///private/file"}]}, False)

    def test_unnamed_picture_codecs(self):
        # As Bilibili lists them: the same quality in several codecs, H.265 as "hvc1".
        def listing(*codecs):
            rows = [{"id": 32, "baseUrl": f"https://example.org/{codec}", "codecs": codec + ".1"} for codec in codecs]
            return {"dash": dict(DASH["dash"], video=rows)}

        mixed = listing("avc1", "hvc1", "av01")
        self.assertEqual(media.stream(mixed, False), "https://example.org/192")
        self.assertIn(media.stream(mixed, True), {f"https://example.org/{codec}" for codec in ("avc1", "hvc1", "av01")})
        self.assertEqual(media.stream(listing("hvc1"), True), "https://example.org/hvc1")
        self.assertEqual(media.stream(listing("vvc1", "avc1", "vvc1"), True), "https://example.org/avc1")
        self.assertEqual(media.stream(listing("vvc1", "vvc1"), False), "https://example.org/192")
        with self.assertRaises(media.NotFoundError):
            media.stream(listing("vvc1", "vvc1"), True)
        self.assertEqual(mixed["dash"]["video"][1]["codecs"], "hvc1.1", "The reply itself stays as it is")

    def test_search(self):
        row = dict(INFO, pic="//i1.hdslb.com/cover.jpg", author="U", duration="03:40")
        with patch.object(media.client, "search_video", AsyncMock(return_value=[row])) as search:
            songs = asyncio.run(media.search("--title"))
            search.assert_awaited_once_with("--title")
            self.assertEqual(songs[0]["pic"], row["pic"])
            self.assertEqual(songs[0]["duration"], "03:40")

    def test_replies_can_be_read(self):
        # The versions of aiohttp and Brotli that are installed together can't read "br".
        async def verify():
            asked = []

            async def reply(request):
                asked.append(request.headers.get("Accept-Encoding", ""))
                answer = web.json_response({"ok": True})
                answer.enable_compression()
                return answer

            app = web.Application()
            app.router.add_get("/", reply)
            runner = web.AppRunner(app)
            await runner.setup()
            site = web.TCPSite(runner, "127.0.0.1", 0)
            await site.start()
            try:
                port = site._server.sockets[0].getsockname()[1]
                async with media.aiohttp.ClientSession() as session, session.get(f"http://127.0.0.1:{port}/") as response:
                    self.assertEqual(await response.json(), {"ok": True})
            finally:
                await runner.cleanup()
            self.assertIn("gzip", asked[0])
            self.assertNotIn("br", asked[0])
        asyncio.run(verify())
        # Live rooms of bilibili-api use it themselves.
        import brotli
        self.assertTrue(brotli.compress(b"x"))

    def test_progress_uses_the_complete_object(self):
        async def read(start, status, headers, length):
            request = SimpleNamespace(headers={"Range": f"bytes={start}-"})
            response = SimpleNamespace(status=status, headers=headers, content_length=length)
            with redirect_stderr(StringIO()) as log:
                returned = await media.bounded_range(request, AsyncMock(return_value=response))
            self.assertIs(returned, response)
            return log.getvalue()

        self.assertEqual(asyncio.run(read(0, 206, {"Content-Range": "bytes 0-99/400"}, 100)), "TC:0:400\n")
        self.assertEqual(asyncio.run(read(100, 206, {"Content-Range": "bytes 100-399/400"}, 300)), "")
        self.assertEqual(asyncio.run(read(0, 200, {}, 512)), "TC:0:512\n")
        self.assertEqual(asyncio.run(read(0, 200, {}, None)), "")
        self.assertEqual(asyncio.run(read(0, 403, {}, 512)), "")

    @unittest.skipUnless(shutil.which("ffmpeg"), "FFmpeg is required to generate silence")
    def test_local_transfer(self):
        # Only the address is stubbed. The real CLI transfers an AAC fixture
        # from a loopback-only server. No Bilibili requests or accounts.
        async def verify():
            subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i",
                            "anullsrc=d=2", "-c:a", "aac", "silence.m4a"], check=True)
            raw = Path("silence.m4a").read_bytes()

            requests = []
            split = len(raw) // 2

            async def silence(request):
                requests.append(request.headers.get("Range"))
                start, end = (0, split) if len(requests) == 1 else (split, len(raw))
                return web.Response(body=raw[start:end], status=206, content_type="audio/mp4",
                                    headers={"Content-Range": f"bytes {start}-{end - 1}/{len(raw)}"})

            app = web.Application()
            app.router.add_get("/silent", silence)
            runner = web.AppRunner(app)
            await runner.setup()
            try:
                await web.TCPSite(runner, "127.0.0.1", 0).start()
                url = f"http://127.0.0.1:{runner.addresses[0][1]}/silent"
                with patch.dict(os.environ, {"NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1"}):
                    size = await media.download([url], "source.m4a")
                    self.assertEqual(size, len(raw))
                    self.assertEqual(requests, ["bytes=0-10485759", f"bytes={split}-{split + 10485759}"])
                    self.assertEqual(Path("source.m4a").read_bytes(), raw)
            finally:
                await runner.cleanup()

        original = os.getcwd()
        with tempfile.TemporaryDirectory() as directory:
            os.chdir(directory)
            try:
                asyncio.run(verify())
            finally:
                os.chdir(original)

    def test_download(self):
        async def fake_download(session, url, path):
            self.assertTrue(session.trust_env)
            self.assertEqual(url, "https://example.org/192")
            self.assertEqual(Path(path).name, "source.m4a")
            return Path(path).write_bytes(b"fixture")

        original = os.getcwd()
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(media.client, "get_video_info", AsyncMock(return_value=INFO)) as lookup, \
                patch.object(media.client.video.Video, "get_download_url", AsyncMock(return_value=DASH)), \
                patch.object(media.client, "_download_audio_mirror", AsyncMock(side_effect=fake_download)) as download:
            os.chdir(directory)
            try:
                result = asyncio.run(media.handle("audio", BV, 1))
                self.assertEqual((result["id"], result["uploader"]), (BV, "U"))
                response = asyncio.run(media.handle("streams", BV, 1, cached=result["info"]))
                self.assertEqual(response["urls"][0], "https://example.org/192")
                lookup.assert_awaited_once_with(BV)
                download.assert_awaited_once()
            finally:
                os.chdir(original)

    def test_selected_parts_reuse_individual_cids(self):
        pages = [{"page": n, "part": f"  Part  {n} ", "cid": 100+n, "duration": n*10} for n in range(1, 6)]
        info = dict(INFO, pages=pages, cid=999)
        original = os.getcwd()
        with tempfile.TemporaryDirectory() as directory, \
                patch.object(media.client, "get_video_info", AsyncMock(return_value=info)) as lookup, \
                patch.object(media.client.video.Video, "get_download_url", AsyncMock(return_value=DASH)) as play, \
                patch.object(media, "download", AsyncMock(side_effect=lambda urls, path: Path(path).write_bytes(b"fixture"))):
            os.chdir(directory)
            try:
                cached = asyncio.run(media.handle("info", BV, 1))
                for n in (1, 5):
                    for action in ("streams", "audio"):
                        result = asyncio.run(media.handle(action, BV, 1, cached, part=n))
                        play.assert_awaited_with(page_index=n-1, cid=100+n)
                        self.assertEqual(result["id"], f"{BV}-p{n}")
                    self.assertEqual((result["title"], result["duration"]), (f"Part {n}", n*10))
                for n in (None, 0, -1, 6, True):
                    with self.assertRaises(ValueError):
                        asyncio.run(media.handle("streams", BV, 1, cached, part=n))
                for bad in [[pages[0], pages[0]], [dict(pages[0], cid=None), pages[1]]]:
                    with self.assertRaises(ValueError):
                        asyncio.run(media.handle("audio", BV, 1, dict(cached, pages=bad), part=1))
                lookup.assert_awaited_once_with(BV)
                self.assertEqual(play.await_count, 4)
            finally:
                os.chdir(original)

    def test_parts_and_mismatched_ids(self):
        for info in [dict(INFO, bvid="BV12g4y137UA"), dict(INFO, pages=[{}, {}])]:
            with patch.object(media.client, "get_video_info", AsyncMock(return_value=info)), \
                    patch.object(media.client, "_download_audio_mirror", AsyncMock()) as download:
                with self.assertRaises(ValueError):
                    asyncio.run(media.handle("audio", BV, 1))
                download.assert_not_called()

    def test_old_cli_requests_update(self):
        with patch.object(media.client, "_download_audio_mirror"), \
                patch.object(media.client.video.Video, "get_download_url", AsyncMock()) as lookup:
            del media.client._download_audio_mirror
            with self.assertRaises(ImportError) as error:
                asyncio.run(media.handle("audio", BV, 1, cached=INFO))
            self.assertEqual(media.error_code(error.exception), "need_setup")
            lookup.assert_not_called()

    def test_mirror_retry(self):
        urls = ["https://example.org/a", "https://example.org/b"]
        with patch.object(media.client, "_download_audio_mirror", AsyncMock(side_effect=[TimeoutError(), 17])) as transfer:
            self.assertEqual(asyncio.run(media.download(urls, "source.m4a")), 17)
            self.assertEqual([call.args[1] for call in transfer.await_args_list], urls)
        limited = media.aiohttp.ClientResponseError(None, (), status=429)
        with patch.object(media.client, "_download_audio_mirror", AsyncMock(side_effect=limited)) as transfer:
            with self.assertRaises(media.aiohttp.ClientResponseError):
                asyncio.run(media.download(urls, "source.m4a"))
            transfer.assert_awaited_once()
            self.assertEqual(media.error_code(limited), "rate_limited")


if __name__ == "__main__":
    unittest.main()

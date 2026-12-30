import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync, existsSync } from "node:fs"
import { createHash } from "node:crypto"
import { pageTarget, feedTarget, currentCard } from "../Browser/capture.mjs"

const root = new URL("../.build/TrackCrate-Chrome/", import.meta.url)
const config = JSON.parse(readFileSync(new URL("manifest.json", root)))
const language = id => JSON.parse(readFileSync(new URL("_locales/" + id + "/messages.json", root)))
const zh = language("zh_CN"), en = language("en")
const yt = "vid0001___0", bv = "BV1gb4y127eg", clip = "7540627736889691431"
const tt = "7369787872284511493"

test("packaged action has a stable ID, no global host grants and no popup", () => {
  assert.equal(config.manifest_version, 3)
  assert.equal(config.default_locale, "en")
  assert.deepEqual(Object.keys(zh).sort(), Object.keys(en).sort())
  assert.ok(Object.values(en).every(x => x.message && !/\p{Script=Han}/u.test(x.message)))
  assert.deepEqual(config.permissions.sort(), ["activeTab", "nativeMessaging", "scripting"])
  assert.equal(config.host_permissions, undefined)
  assert.equal(config.action.default_popup, undefined)
  for (const path of [config.background.service_worker, ...Object.values(config.icons)]) {
    assert.ok(existsSync(new URL(path, root)))
  }
  const id = createHash("sha256").update(Buffer.from(config.key, "base64")).digest("hex")
    .slice(0, 32).replace(/./g, c => String.fromCharCode(97 + parseInt(c, 16)))
  const host = readFileSync(new URL("../Sources/TrackCrate/BrowserService.swift", import.meta.url), "utf8")
  assert.ok(host.includes("chrome-extension://" + id + "/"))
})

test("one recording per URL, excluding creator names, playlists and tracking", () => {
  for (const [site, id, paths] of [
    ["youtube", yt, ["www.youtube.com/watch?v=" + yt + "&list=PL1&t=240", "music.youtube.com/watch?v=" + yt,
      "m.youtube.com/shorts/" + yt + "?si=private", "youtu.be/" + yt, "youtube.com/embed/" + yt]],
    ["bilibili", bv, ["www.bilibili.com/video/" + bv + "/?p=1&spm_id_from=test", "m.bilibili.com/video/bv1gb4y127eg"]],
    ["douyin", clip, ["www.douyin.com/video/" + clip, "www.douyin.com/user/test?modal_id=" + clip, "www.iesdouyin.com/share/video/" + clip]],
    ["tiktok", tt, ["www.tiktok.com/@creator.name/video/" + tt + "?lang=zh", "tiktok.com/embed/v2/" + tt]]
  ]) {
    for (const path of paths) assert.deepEqual(pageTarget("https://" + path), { site, id })
  }
})

test("refuse spoofed origins, ambiguous pages, playlists and multipart", () => {
  for (const url of [undefined, "chrome://extensions", "file:///video/" + bv, "https://www.youtube.com@foo.invalid/watch?v=" + yt,
    "https://www.youtube.com.evil.invalid/watch?v=" + yt, "https://foo@youtube.com/watch?v=" + yt,
    "https://www.bilibili.com:4321/video/" + bv]) assert.equal(pageTarget(url), null)
  for (const url of ["youtube.com/watch?v=short", "youtube.com/playlist?list=sample", "youtube.com/results?v=" + yt,
    "youtube.com/watch?v=" + yt + "&v=" + yt, "www.bilibili.com/video/" + bv + "more", "douyin.com/?modal_id=123",
    "www.douyin.com/?modal_id=" + clip + "&modal_id=" + tt]) {
    assert.equal(pageTarget("https://" + url)?.error, "detail")
  }
  assert.equal(pageTarget("https://www.bilibili.com/video/" + bv + "?p=1&p=2").error, "multipart")
})

test("short-video feeds pick one visible player and reject conflicting IDs", () => {
  const url = "https://www.tiktok.com/foryou"
  assert.deepEqual(pageTarget(url), { site: "tiktok", feed: true })
  const link = "https://www.tiktok.com/@someone/video/" + tt
  const card = { ids: [], links: [link, link + "?lang=en"] }
  assert.deepEqual(feedTarget("tiktok", card), { site: "tiktok", id: tt })
  assert.equal(feedTarget("tiktok", { ...card, ids: [clip] }).error, "detail")
  assert.equal(feedTarget("douyin", card).error, "detail")
  assert.equal(feedTarget("tiktok", null).error, "detail")
  const video = (id, paused) => ({
    paused, checkVisibility: () => true, matches: () => false,
    getBoundingClientRect: () => ({ left: 0, top: 0, right: 400, bottom: 500, width: 400, height: 500 }),
    querySelectorAll: () => [], getAttribute: key => key === "data-e2e-vid" ? id : null
  })
  const videos = [video(clip, true), video(tt, false)]
  Object.assign(globalThis, { document: { querySelectorAll: () => videos }, location: { href: url }, innerHeight: 600, innerWidth: 500 })
  assert.deepEqual(currentCard(url), { ids: [tt], links: [] })
  videos[0].paused = false
  assert.equal(currentCard(url), null)
  assert.equal(currentCard(url + "?next"), null)
})

test("a toolbar click sends one minimal native message and reports actual completion", async () => {
  const event = () => ({ addListener(fn) { this.fire = fn } })
  const sent = [], badges = [], messages = []
  let disconnects = 0
  const port = { onMessage: event(), onDisconnect: event(), postMessage: msg => sent.push(msg), disconnect() { disconnects++ } }
  globalThis.chrome = {
    i18n: { getMessage: key => zh[key]?.message || '' },
    action: { onClicked: event(), setBadgeBackgroundColor: async () => {}, setTitle: async () => {},
      setBadgeText: async ({ text }) => badges.push(text) },
    runtime: { connectNative(name) { assert.equal(name, "local.yiwang.trackcrate"); return port }, getManifest: () => config },
    tabs: { onRemoved: event(), onUpdated: event() },
    scripting: { executeScript: async ({ args }) => messages.push(args[2]) }
  }
  await import(new URL(config.background.service_worker, root))
  await chrome.action.onClicked.fire({ id: 12, url: "https://www.youtube.com/watch?v=" + yt + "&list=private" })
  assert.deepEqual(sent, [{ site: "youtube", id: yt }])
  for (const state of ["queued", "running", "completed"]) port.onMessage.fire({ state })
  assert.deepEqual(badges, ["…", "…", "✓"])
  assert.deepEqual(messages, ["已加入下载队列", "正在下载音轨", "音轨已存入曲库"])
  await chrome.action.onClicked.fire({ id: 12, url: "https://www.youtube.com/playlist?list=private" })
  assert.equal(sent.length, 1)
  assert.equal(badges.at(-1), "!")
  chrome.tabs.onRemoved.fire(12)

  const tab = { id: 16, url: "https://www.bilibili.com/video/" + bv }
  await chrome.action.onClicked.fire(tab)
  const before = disconnects
  chrome.tabs.onUpdated.fire(tab.id, { url: "https://www.bilibili.com/" })
  assert.equal(disconnects, before, "let the native host receive the click")
  const count = messages.length
  port.onMessage.fire({ state: "running" })
  assert.equal(disconnects, before + 1)
  assert.equal(messages.length, count, "never show a stale notice on the next page")
  assert.equal(badges.at(-1), "")
  await chrome.action.onClicked.fire(tab)
  port.onDisconnect.fire()
  assert.match(messages.at(-1), /设置/)
  chrome.tabs.onRemoved.fire(tab.id)
})

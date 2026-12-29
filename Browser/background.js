import { pageTarget, currentCard, feedTarget } from "./capture.mjs"
import { showToast } from "./feedback.mjs"

const labels = { youtube: "YouTube", bilibili: "B 站", douyin: "抖音", tiktok: "TikTok" }
const messages = {
  unsupported: "请打开 B 站、YouTube、抖音或 TikTok 视频",
  detail: "请打开一条视频的详情页再试",
  invalid: "没有识别到视频，请打开视频详情页",
  multipart: "暂不支持 B 站多分 P 视频",
  offline: "请在 TrackCrate 的「设置 → 通用」开启 Chrome 扩展",
  connecting: "正在连接 TrackCrate",
  catalog: "请先在 TrackCrate 检查当前曲库",
  queued: "已加入下载队列",
  running: "正在下载音轨",
  existing: "音轨已在曲库中",
  completed: "音轨已存入曲库",
  cancelled: "已取消下载",
  noAudio: "这个视频没有音轨",
  unknown: "已提交，请在 TrackCrate 查看进度",
  failed: "下载失败，请在 TrackCrate 查看原因"
}
const active = new Map()
const ignore = () => {} // A tab may close or lose its activeTab grant during a download.

function clear(tabId) {
  const request = active.get(tabId)
  if (!request) return
  active.delete(tabId)
  clearTimeout(request.timer)
  // Even an immediate navigation should deliver the click. Close the port
  // after the app has acknowledged it, leaving the queue to finish the job.
  if (request.accepted && !request.done) request.port?.disconnect()
  chrome.action.setBadgeText({ tabId, text: "" }).catch(ignore)
  chrome.action.setTitle({ tabId, title: chrome.runtime.getManifest().action.default_title }).catch(ignore)
}

function report(request, state, detail) {
  const { tabId, url, site } = request
  if (active.get(tabId) !== request) return request.port?.disconnect()
  clearTimeout(request.timer)
  const busy = state === "queued" || state === "running" || state === "connecting"
  const ok = state === "completed" || state === "existing"
  const message = detail || messages[state] || messages.failed
  const kind = busy ? "busy" : ok ? "ok" : "error"
  chrome.action.setBadgeBackgroundColor({ tabId, color: busy || ok ? "#282828" : "#AC492B" }).catch(ignore)
  chrome.action.setBadgeText({ tabId, text: busy ? "…" : ok ? "✓" : "!" }).catch(ignore)
  chrome.action.setTitle({ tabId, title: "TrackCrate · " + message }).catch(ignore)
  if (site) {
    chrome.scripting.executeScript({
      target: { tabId }, func: showToast, args: [url, labels[site], message, kind]
    }).catch(ignore)
  }
  if (busy) {
    request.accepted = state !== "connecting"
  } else {
    request.done = true
    request.port?.disconnect()
    request.timer = setTimeout(() => {
      if (active.get(tabId) === request) clear(tabId)
    }, ok ? 4000 : 7000)
  }
}

chrome.action.onClicked.addListener(async tab => {
  const { id: tabId, url } = tab
  if (tabId == null) return
  clear(tabId)
  let target = pageTarget(url)
  const request = { tabId, url, site: target?.site }
  active.set(tabId, request)
  if (!target) return report(request, "unsupported")
  if (target.feed) {
    const result = await chrome.scripting.executeScript({
      target: { tabId }, func: currentCard, args: [url]
    }).catch(() => [])
    if (active.get(tabId) !== request) return
    target = feedTarget(target.site, result[0]?.result)
  }
  if (target.error) return report(request, target.error)

  try {
    const port = chrome.runtime.connectNative("local.yiwang.trackcrate")
    request.port = port
    port.onMessage.addListener(({ state, message }) => report(request, state, message))
    port.onDisconnect.addListener(() => {
      void chrome.runtime.lastError
      request.port = null
      if (!request.done) report(request, request.accepted ? "unknown" : "offline")
    })
    request.timer = setTimeout(() => report(request, "connecting"), 350)
    port.postMessage({ site: target.site, id: target.id })
  } catch {
    report(request, "offline")
  }
})

chrome.tabs.onRemoved.addListener(clear)
chrome.tabs.onUpdated.addListener((tabId, change) => {
  const request = active.get(tabId)
  if (request && (change.status === "loading" || (change.url && change.url !== request.url))) clear(tabId)
})

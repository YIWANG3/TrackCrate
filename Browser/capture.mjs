// Discard tracking parameters, playlist IDs and timestamps in the browser.
// The native host accepts only {site, id} and validates both independently.
const hosts = {
  youtube: ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be"],
  bilibili: ["bilibili.com", "www.bilibili.com", "m.bilibili.com"],
  douyin: ["douyin.com", "www.douyin.com", "m.douyin.com", "www.iesdouyin.com", "iesdouyin.com"],
  tiktok: ["tiktok.com", "www.tiktok.com", "m.tiktok.com"]
}

const numeric = /^[0-9]{15,21}$/

export function pageTarget(raw) {
  let url
  try { url = new URL(raw) } catch { return null }
  if (!["http:", "https:"].includes(url.protocol) || url.port || url.username || url.password) return null
  const site = Object.keys(hosts).find(key => hosts[key].includes(url.hostname))
  if (!site) return null
  const path = url.pathname.replace(/\/$/, "")
  const params = url.searchParams
  let id
  if (site === "youtube") {
    if (url.hostname === "youtu.be") id = path.slice(1)
    else if (path === "/watch" && params.getAll("v").length === 1) id = params.get("v")
    else id = path.match(/^\/(?:shorts|live|embed)\/([\w-]+)$/)?.[1]
    if (!/^[\w-]{11}$/.test(id ?? "")) id = null
  } else if (site === "bilibili") {
    const suffix = path.match(/^\/video\/[Bb][Vv]([A-Za-z0-9]{10})$/)?.[1]
    if (suffix && params.getAll("p").some(p => p !== "1")) return { site, error: "multipart" }
    if (suffix) id = "BV" + suffix
  } else {
    if (site === "douyin") {
      if (params.getAll("modal_id").length > 1 || params.getAll("vid").length > 1) return { site, error: "detail" }
      id = params.get("modal_id") ?? path.match(/^\/(?:share\/)?video\/(\d+)$/)?.[1] ?? params.get("vid")
    } else {
      id = path.match(/^\/(?:@[\w.]{0,64}\/video|video|v|embed(?:\/v2)?|player\/v1)\/(\d+)(?:\.html)?$/)?.[1]
    }
    if (!id) return { site, feed: true }
    if (!numeric.test(id)) id = null
  }
  return id ? { site, id } : { site, error: "detail" }
}

// Serialized by chrome.scripting into the isolated world only on a feed click.
// Stop at the current card. A neighbouring card must never supply the ID.
export function currentCard(expectedURL) {
  if (location.href !== expectedURL) return null
  const visible = [...document.querySelectorAll("video")].filter(video => {
    const r = video.getBoundingClientRect()
    const w = Math.min(r.right, innerWidth) - Math.max(r.left, 0)
    const h = Math.min(r.bottom, innerHeight) - Math.max(r.top, 0)
    return !video.ended && w > 80 && h > 80 && w * h >= r.width * r.height * 0.4
      && video.checkVisibility({ opacityProperty: true, visibilityProperty: true })
  })
  const playing = visible.filter(v => !v.paused)
  const candidates = playing.length ? playing : visible
  if (candidates.length !== 1) return null
  for (let node = candidates[0]; node && node !== document.body; node = node.parentElement) {
    if (node.querySelectorAll("video").length > 1) break
    const ids = ["data-e2e-vid", "data-video-id", "data-aweme-id", "data-item-id"]
      .map(key => node.getAttribute(key)).filter(id => /^[0-9]{15,21}$/.test(id ?? ""))
    const links = [...node.querySelectorAll('a[href*="/video/"], a[href*="modal_id="]')]
    if (node.matches("a[href]")) links.push(node)
    if (ids.length || links.length) return { ids, links: links.map(a => a.href) }
    if (node.matches('article, [data-e2e="feed-active-video"], [data-e2e="recommend-list-item-container"]')) break
  }
  return null
}

export function feedTarget(site, card) {
  const ids = new Set(card?.ids.filter(id => numeric.test(id)))
  for (const link of card?.links ?? []) {
    const target = pageTarget(link)
    if (target?.site === site && target.id) ids.add(target.id)
  }
  return ids.size === 1 ? { site, id: [...ids][0] } : { site, error: "detail" }
}

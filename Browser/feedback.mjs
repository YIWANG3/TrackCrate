// A short-lived, non-interactive overlay. No page styles, clipboard or media access.
export function showToast(expectedURL, label, message, kind) {
  if (location.href !== expectedURL) return
  globalThis.trackCrateToast?.remove()
  const host = document.createElement("div")
  globalThis.trackCrateToast = host
  host.style.cssText = "all:initial!important;position:fixed!important;z-index:2147483647!important;top:18px!important;right:18px!important;pointer-events:none!important"
  const root = host.attachShadow({ mode: "closed" })
  const style = document.createElement("style")
  style.textContent = [
    ".toast {display:flex;align-items:center;gap:13px;padding:13px 19px 13px 16px;max-width:min(340px,calc(100vw - 76px));",
    "border:1px solid #ffffff30;border-radius:19px;color:#fff;background:#161616e8;backdrop-filter:blur(28px) saturate(150%);",
    "box-shadow:0 7px 26px #0003,0 1px 3px #0002,inset 0 1px #fff1;font:500 14px/1.45 -apple-system,BlinkMacSystemFont,sans-serif;direction:ltr;text-align:left}",
    "small {display:block;color:#fffc;font-size:11.5px;font-weight:500;margin-bottom:2px}",
    "svg {width:28px;height:28px;flex:none;color:#fcfaf4}",
    ".error svg {color:#ffbb92}",
    "@media(prefers-reduced-motion:no-preference) {",
    ".toast {animation:enter .22s ease-out both} .busy path {transform-origin:center;animation:wave .72s ease-in-out infinite alternate}",
    "@keyframes enter {from {opacity:0;transform:translateY(-6px) scale(.98)}} @keyframes wave {to {transform:scaleY(.38)}} }"
  ].join("")
  const toast = document.createElement("div")
  toast.setAttribute("role", "status")
  toast.className = "toast " + kind
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg")
  svg.setAttribute("viewBox", "0 0 28 28")
  svg.setAttribute("aria-hidden", "true")
  const paths = kind === "busy" ? ["M4 11v6", "M9 7v14", "M14 3v22", "M19 8v12", "M24 11v6"] :
    ["M14 2.5a11.5 11.5 0 1 0 0 23a11.5 11.5 0 1 0 0-23", kind === "ok" ? "M9 14l3.4 3.5L19 10.6" : "M14 8.5v6.5M14 19v.2"]
  for (const [i, d] of paths.entries()) {
    const path = document.createElementNS(svg.namespaceURI, "path")
    path.setAttribute("d", d)
    path.setAttribute("fill", "none")
    path.setAttribute("stroke", "currentColor")
    path.setAttribute("stroke-width", kind === "busy" ? "2.6" : "2")
    path.setAttribute("stroke-linecap", "round")
    path.setAttribute("stroke-linejoin", "round")
    path.style.animationDelay = (-i * 0.21) + "s"
    svg.append(path)
  }
  const copy = document.createElement("div")
  const brand = document.createElement("small")
  brand.textContent = "TrackCrate  ·  " + label
  copy.append(brand, message)
  toast.append(svg, copy)
  root.append(style, toast)
  document.documentElement.append(host)
  setTimeout(() => {
    host.remove()
    if (globalThis.trackCrateToast === host) delete globalThis.trackCrateToast
  }, kind === "error" ? 5000 : 2600)
}

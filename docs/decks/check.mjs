// Renders every slide of a built deck in headless Chromium and checks that each
// LikeC4 view is drawn (custom element upgraded, non-empty SVG).
// Usage: node check.mjs <deck slides.md> <built deck dir>   (screenshots in <deck>/check/)
import http from 'node:http'
import fs from 'node:fs'
import path from 'node:path'
import { parseSync } from '@slidev/parser'
import { chromium } from 'playwright'

const entry = path.resolve(process.argv[2] ?? 'self-healing/slides.md')
const root = path.resolve(process.argv[3] ?? path.join(path.dirname(entry), 'dist'))
const out = path.join(path.dirname(entry), 'check')
const total = parseSync(fs.readFileSync(entry, 'utf8'), entry).slides.length
fs.mkdirSync(out, { recursive: true })
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.png': 'image/png' }

const server = http.createServer((req, res) => {
  const url = decodeURIComponent(new URL(req.url, 'http://x').pathname)
  let file = path.join(root, url)
  if (!file.startsWith(root) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) {
    file = path.join(root, 'index.html')
  }
  res.writeHead(200, { 'Content-Type': types[path.extname(file)] ?? 'application/octet-stream' })
  fs.createReadStream(file).pipe(res)
}).listen(0)
const base = `http://localhost:${server.address().port}`

const browser = await chromium.launch()
const page = await browser.newPage({ viewport: { width: 1280, height: 720 } })
const errors = []
page.on('pageerror', e => errors.push(e.message))
// Slidev asks for a screen wake lock: refused in headless browsers, harmless.
const ignored = /Wake Lock/

if (!total) throw new Error(`No slides in ${entry}`)

let views = 0
const failures = []
for (let n = 1; n <= total; n++) {
  await page.goto(`${base}/${n}`)
  await page.waitForLoadState('networkidle')
  await page.waitForTimeout(1000)
  const ids = await page.locator('likec4-demo-view').evaluateAll(els =>
    els.filter(e => e.getBoundingClientRect().width > 0).map(e => e.getAttribute('view-id')))
  for (const id of ids) {
    views++
    // Playwright locators pierce the open shadow roots of the web component.
    const drawn = await page
      .locator(`likec4-demo-view[view-id="${id}"] .react-flow__node`)
      .first()
      .waitFor({ timeout: 20000 })
      .then(() => true, () => false)
    if (!drawn) failures.push(`slide ${n}: view ${id} not drawn`)
  }
  await page.screenshot({ path: path.join(out, `slide-${String(n).padStart(2, '0')}.png`) })
}
await browser.close()
server.close()

console.log(`${total} slides, ${views} LikeC4 views, screenshots in ${out}`)
const real = errors.filter(e => !ignored.test(e))
if (real.length) console.log('page errors:\n' + real.join('\n'))
if (failures.length || real.length) {
  console.error(failures.join('\n'))
  process.exit(1)
}

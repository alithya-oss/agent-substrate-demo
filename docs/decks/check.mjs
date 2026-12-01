// Renders every slide of a built deck in headless Chromium and checks that each
// LikeC4 view is drawn, that the wheel zooms it and a drag pans it, and that
// neither changes the slide.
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
let viewers = 0
// Slide whose zoom is saved as zoom-before.png / zoom-after.png.
const zoomSlide = Number(process.env.ZOOM_SLIDE ?? 6)
const failures = []
for (let n = 1; n <= total; n++) {
  await page.goto(`${base}/${n}`)
  await page.waitForLoadState('networkidle')
  await page.waitForTimeout(1000)
  const ids = await page.locator('.c4-view').evaluateAll(els =>
    els.filter(e => e.getBoundingClientRect().width > 0).map(e => e.dataset.viewId))
  for (const id of ids) {
    views++
    const view = page.locator(`.c4-view[data-view-id="${id}"]`)
    // Playwright locators pierce the open shadow roots of the view.
    const drawn = await view
      .locator('.react-flow__node')
      .first()
      .waitFor({ timeout: 20000 })
      .then(() => true, () => false)
    if (!drawn) {
      failures.push(`slide ${n}: view ${id} not drawn`)
      continue
    }
    const viewport = view.locator('.react-flow__viewport').first()
    const transform = () => viewport.evaluate(e => getComputedStyle(e).transform)
    const box = await view.boundingBox()
    const cx = box.x + box.width / 2
    const cy = box.y + box.height / 2
    const before = await transform()
    if (n === zoomSlide) {
      await page.screenshot({ path: path.join(out, `zoom-before.png`) })
    }
    await page.mouse.move(cx, cy)
    await page.mouse.wheel(0, -400)
    await page.waitForTimeout(500)
    const zoomed = await transform()
    await page.mouse.down()
    await page.mouse.move(cx + 120, cy + 60, { steps: 8 })
    await page.mouse.up()
    await page.waitForTimeout(300)
    const panned = await transform()
    if (n === zoomSlide) {
      await page.screenshot({ path: path.join(out, `zoom-after.png`) })
    }
    const slide = new URL(page.url()).pathname
    if (zoomed === before) failures.push(`slide ${n}: view ${id} does not zoom`)
    if (panned === zoomed) failures.push(`slide ${n}: view ${id} does not pan`)
    if (slide !== `/${n}`) failures.push(`slide ${n}: zoom or pan changed the slide to ${slide}`)
    // Back to the fitted view for the screenshot of the slide.
    await page.goto(`${base}/${n}`)
    await page.waitForLoadState('networkidle')
    await view.locator('.react-flow__node').first().waitFor({ timeout: 20000 })
    await page.waitForTimeout(800)
  }
  // Full LikeC4 viewer in an iframe: it loads and draws its overview.
  for (const handle of await page.locator('iframe[data-likec4-viewer]').elementHandles()) {
    // Slidev keeps the neighbour slides in the DOM, hidden.
    if (!(await handle.isVisible())) continue
    const frame = await handle.contentFrame()
    const drawn = await frame
      .locator('.react-flow__node')
      .first()
      .waitFor({ timeout: 30000 })
      .then(() => true, () => false)
    if (!drawn) failures.push(`slide ${n}: LikeC4 viewer not drawn`)
    viewers++
  }
  await page.screenshot({ path: path.join(out, `slide-${String(n).padStart(2, '0')}.png`) })
}
await browser.close()
server.close()

console.log(`${total} slides, ${views} LikeC4 views, ${viewers} LikeC4 viewer(s), screenshots in ${out}`)
const real = errors.filter(e => !ignored.test(e))
if (real.length) console.log('page errors:\n' + real.join('\n'))
if (failures.length || real.length) {
  console.error(failures.join('\n'))
  process.exit(1)
}

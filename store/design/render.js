// Renders store/design/carousel.html into the App Store pictures of each
// language: store/screenshots/<lang>/<n>-<name>.png, 1320 x 2868.
//   node store/design/render.js            # en and fr
//   node store/design/render.js fr         # one language
// Needs Playwright with Chromium. Optional: OUT=dir writes them there instead,
// and PREVIEW=dir also writes the whole strip per language, for a look at the
// carousel in one picture.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const NAMES = ['friend', 'shut', 'ask', 'answer', 'focus', 'allowance', 'hold'];
const PW = 1320, PH = 2868;
const root = path.resolve(__dirname, '..', '..');
const langs = process.argv.slice(2).length ? process.argv.slice(2) : ['en', 'fr'];

(async () => {
  const browser = await chromium.launch();
  for (const lang of langs) {
    const page = await browser.newPage({ viewport: { width: PW * NAMES.length, height: PH }, deviceScaleFactor: 1 });
    page.on('pageerror', e => { console.error(e); process.exitCode = 1; });
    await page.goto('file://' + path.join(__dirname, 'carousel.html') + '?lang=' + lang);
    await page.waitForFunction(() => window.ready !== undefined);
    await page.evaluate(() => window.ready);
    const out = path.join(process.env.OUT || path.join(root, 'store', 'screenshots'), lang);
    fs.mkdirSync(out, { recursive: true });
    for (const f of fs.readdirSync(out)) if (f.endsWith('.png')) fs.unlinkSync(path.join(out, f));
    for (const [i, name] of NAMES.entries()) {
      const file = path.join(out, `${i + 1}-${name}.png`);
      await page.screenshot({ path: file, clip: { x: i * PW, y: 0, width: PW, height: PH } });
      console.log(path.relative(root, file));
    }
    if (process.env.PREVIEW) {
      await page.screenshot({ path: path.join(process.env.PREVIEW, `strip-${lang}.png`) });
    }
    await page.close();
  }
  await browser.close();
})().catch(e => { console.error(e); process.exit(1); });

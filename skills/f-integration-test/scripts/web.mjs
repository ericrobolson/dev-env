// Records one browser case: video, boxed screenshots, and case.json for report.py.
// Run setup-web.sh first.
import { createRequire } from 'node:module';
import { existsSync, mkdirSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const home = process.env.F_INTEGRATION_HOME ?? join(homedir(), '.cache/f-integration-test');
const require = createRequire(join(home, 'package.json'));
const { chromium } = require('playwright');
export const { expect } = require('playwright/test');

const slugify = (text) => text.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 60);

// A rerun of the same case name reuses its folder, so old results never linger.
function caseDir(run, name) {
  const root = join(run, 'cases');
  mkdirSync(root, { recursive: true });
  const slug = slugify(name);
  const dirs = readdirSync(root).filter((d) => /^\d+-/.test(d));
  const next = Math.max(0, ...dirs.map((d) => parseInt(d, 10))) + 1;
  const found = dirs.find((d) => d.replace(/^\d+-/, '') === slug);
  const dir = join(root, found ?? `${String(next).padStart(2, '0')}-${slug}`);
  if (existsSync(dir)) rmSync(dir, { recursive: true });
  mkdirSync(dir);
  return dir;
}

export async function runCase(run, name, { expected = '', context: options = {} } = {}, body) {
  const dir = caseDir(run, name);
  const result = { name, status: 'pass', expected, notes: '', errors: [], video: 'video.webm', screenshots: [] };
  const viewport = options.viewport ?? { width: 1280, height: 720 };
  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({
      ...options,
      viewport,
      deviceScaleFactor: 1, // so element boxes are also screenshot pixels
      slowMo: 150,
      recordVideo: { dir, size: viewport, showActions: { duration: 600 } },
    });
    const page = await context.newPage();
    page.on('console', (m) => m.type() === 'error' && result.errors.push(`console: ${m.text()}`));
    page.on('pageerror', (e) => result.errors.push(`page error: ${e.message}`));
    page.on('response', (r) => r.status() >= 500 && result.errors.push(`${r.status()} ${r.url()}`));

    const shot = async (title, ...locators) => {
      if (locators.length) await locators[0].scrollIntoViewIfNeeded();
      const boxes = [];
      for (const locator of locators) {
        const b = await locator.boundingBox();
        if (!b) throw new Error(`shot "${title}": ${locator} is not visible`);
        boxes.push([b.x, b.y, b.width, b.height].map(Math.round));
      }
      const file = `${String(result.screenshots.length + 1).padStart(2, '0')}-${slugify(title)}.png`;
      await page.screenshot({ path: join(dir, file) });
      result.screenshots.push({ title, file, boxes });
    };

    try {
      await body({ page, context, browser, shot });
    } catch (error) {
      result.status = 'fail';
      result.notes = String(error.message ?? error).replace(/\x1b\[[0-9;]*m/g, '');
      await shot('At the moment of failure').catch(() => {});
    }
    await page.waitForTimeout(1000).catch(() => {}); // hold the final state in the video
    const video = page.video();
    await context.close();
    renameSync(await video.path(), join(dir, result.video));
  } finally {
    await browser.close();
  }
  writeFileSync(join(dir, 'case.json'), JSON.stringify(result, null, 2));
  console.log(`${result.status.toUpperCase()}  ${name}${result.notes ? `\n      ${result.notes.split('\n')[0]}` : ''}`);
  return result;
}

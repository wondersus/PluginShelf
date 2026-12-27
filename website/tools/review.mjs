import { mkdir, writeFile } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { chromium } from 'playwright-core';
import AxeBuilder from '@axe-core/playwright';

const [url = 'http://127.0.0.1:4173/', destination = '.work/review'] = process.argv.slice(2);
const output = resolve(destination);
const sizes = [
  [1920, 1080], [1440, 900], [1280, 800], [1024, 768],
  [768, 1024], [390, 844], [375, 812],
];
const tags = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const latestAPI = /api\.github\.com\/repos\/wondersus\/PluginShelf\/releases?\/latest/i;

async function settle(page) {
  await page.evaluate(async () => {
    const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
    const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
    await Promise.race([document.fonts.ready, wait(5000)]);
    // 逐屏触发视口观察器，避免整页截图留下未显示的内容。
    for (let top = 0; top < document.documentElement.scrollHeight && top < 100000; top += innerHeight * 0.8) {
      window.scrollTo({ top, behavior: 'instant' });
      await frame();
      await frame();
    }
    window.scrollTo({ top: 0, behavior: 'instant' });
    await frame();
    await frame();
    await Promise.race([
      Promise.allSettled([...document.images].filter(img => img.getClientRects().length).map(img => img.decode())),
      wait(5000),
    ]);
    const finite = document.getAnimations().filter(a =>
      a.playState === 'running' && Number.isFinite(a.effect?.getComputedTiming().endTime));
    await Promise.race([Promise.allSettled(finite.map(a => a.finished)), wait(1000)]);
  });
}

function inspectLayout() {
  const { clientWidth, scrollWidth, scrollHeight } = document.documentElement;
  const box = element => {
    if (!element) return null;
    const { x, y, width, height } = element.getBoundingClientRect();
    return { x, y, width, height };
  };
  const sections = Object.fromEntries(['header', 'main', 'h1', '#features', '#download', 'footer']
    .map(selector => [selector, box(document.querySelector(selector))]));
  const images = Array.from(document.images, img => ({
    src: (img.currentSrc || img.src).startsWith('data:') ? 'data:' : (img.currentSrc || img.src),
    box: box(img),
    width: img.naturalWidth,
    height: img.naturalHeight,
    broken: img.complete ? !img.naturalWidth : Boolean(img.getClientRects().length),
  }));
  return { clientWidth, scrollWidth, scrollHeight, overflow: scrollWidth - clientWidth, sections, images };
}

async function accessibility(page) {
  const result = await new AxeBuilder({ page }).withTags(tags).analyze();
  const summarize = ({ id, impact, help, helpUrl, nodes }) => ({
    id, impact, help, helpUrl,
    nodes: nodes.map(({ target, failureSummary }) => ({ target, failureSummary })),
  });
  return {
    version: result.testEngine.version,
    passed: result.passes.length,
    violations: result.violations.map(summarize),
    incomplete: result.incomplete.map(summarize),
  };
}

async function review(browser, width, height, colorScheme) {
  const name = `${width}x${height}-${colorScheme}`;
  const context = await browser.newContext({
    viewport: { width, height }, colorScheme, deviceScaleFactor: 1,
    locale: 'zh-CN', acceptDownloads: false,
  });
  const run = { name, width, height, colorScheme, errors: [], releaseWarnings: [], screenshots: {} };
  const record = message => {
    const bucket = latestAPI.test(message) ? run.releaseWarnings : run.errors;
    if (!bucket.includes(message)) bucket.push(message);
  };
  try {
    const page = await context.newPage();
    page.setDefaultTimeout(15000);
    page.on('pageerror', error => record(`脚本错误 ${error.message}`));
    page.on('console', message => {
      if (message.type() === 'error') record(`控制台 ${message.location().url} ${message.text()}`);
    });
    page.on('response', response => {
      if (response.status() >= 400) record(`HTTP ${response.status()} ${response.url()}`);
    });
    page.on('requestfailed', request => {
      const error = request.failure()?.errorText;
      if (error !== 'net::ERR_ABORTED' || latestAPI.test(request.url())) {
        record(`请求失败 ${error} ${request.url()}`);
      }
    });
    await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 30000 });
    await page.locator('h1').first().waitFor({ state: 'visible' });
    await settle(page);
    run.layout = await page.evaluate(inspectLayout);
    if (run.layout.overflow > 0) record(`页面横向溢出 ${run.layout.overflow}px`);
    for (const image of run.layout.images) if (image.broken) record(`图片未加载 ${image.src}`);
    for (const kind of ['viewport', 'full']) {
      const file = `${name}-${kind}.png`;
      await page.screenshot({ path: join(output, file), fullPage: kind === 'full', animations: 'disabled' });
      run.screenshots[kind] = file;
    }
    if (width === 1440 || width === 390) run.axe = await accessibility(page);
  } catch (error) {
    run.errors.push(error.message);
  } finally {
    await context.close();
  }
  run.ok = !run.errors.length && !run.axe?.violations.length;
  return run;
}

await mkdir(output, { recursive: true });
const browser = await chromium.launch({
  executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true,
});
const report = { url, browser: browser.version(), tags, runs: [] };
try {
  for (const [width, height] of sizes) {
    for (const colorScheme of ['light', 'dark']) {
      const run = await review(browser, width, height, colorScheme);
      report.runs.push(run);
      console.log(run.name, run.ok ? '通过' : '需检查', '错误', run.errors.length,
        'axe 违规规则', run.axe?.violations.length ?? '未检查', '版本接口提示', run.releaseWarnings.length);
      if (!run.ok) process.exitCode = 1;
    }
  }
} finally {
  await browser.close();
  await writeFile(join(output, 'report.json'), JSON.stringify(report, null, 2) + '\n');
}

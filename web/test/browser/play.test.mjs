import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { serve, launch } from './helpers.mjs';

let site, browser;
before(async () => { site = await serve(); browser = await launch(); });
after(async () => { await browser?.close(); site?.close(); });
const SHOTS = process.env.SHOTS;

test('play: honest shot, four cheats refused, silence burned, zero kept, nothing leaves the page', { timeout: 55_000 }, async () => {
  if (SHOTS) await mkdir(SHOTS, { recursive: true });
  const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
  const errors = [], outside = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('request', (r) => { if (!r.url().startsWith(site.url) && !r.url().startsWith('data:')) outside.push(r.url()); });
  const shot = async (n, o) => SHOTS && page.screenshot({ path: `${SHOTS}/${n}.png`, ...o });
  const press = async (name) => { await page.getByRole('button', { name, exact: true }).click(); await page.waitForFunction(() => ![...document.querySelectorAll('#turn button')].some((b) => b.disabled)); };
  const last = () => page.locator('#log li').first().innerText();
  const round = (n) => page.locator('#rounds li').nth(n - 1).innerText();
  await page.goto(site.url);
  await page.getByRole('button', { name: 'Call 2M' }).waitFor();
  await shot('b1-start', { fullPage: true });

  await press('Call 2M');
  assert.match(await round(1), /\?/);
  await press('Sell now'); assert.match(await last(), /only in the last day/);
  await press('Swap the call for another'); assert.match(await last(), /never be replaced|has begun/);
  await shot('b2-called');
  await press('Go to the shooting window');
  await press('Shoot 5M instead'); assert.match(await last(), /not the number/);
  await press('Say it was zero'); assert.match(await last(), /not the number/);
  await shot('b3-window');
  await press('Shoot 2M'); assert.match(await round(1), /2M\s+sold/);

  await press('Call 2M'); await press('Go to the shooting window');
  await press('Let the market drop first');
  const [, was, now] = (await last()).match(/fetched ([\d.]+) BNB; now it fetches ([\d.]+) BNB/);
  assert.ok(Number(now) < Number(was), 'the price really fell');
  await press('Stay silent');
  await page.locator('#amount').fill('0');
  await press('Call 0');
  assert.match(await round(2), /5M\s+burned/);
  await press('Go to the shooting window'); await press('Shoot 0');
  assert.match(await round(3), /0\s+sold, by choice/);
  await shot('b4-three-rounds', { fullPage: true });

  for (const n of [4, 5, 6]) { await press('Call 2M'); await press('Go to the shooting window'); await press(n === 6 ? 'Stay silent' : 'Shoot 2M'); }
  assert.match(await round(6), /5M\s+burned/);
  assert.match(await page.locator('#clock').innerText(), /Six rounds played/);
  assert.match(await page.locator('#totals').innerText(), /24M/); // 40 - 2 - 5 - 0 - 2 - 2 - 5
  const refused = await page.locator('#log li.no').allInnerTexts();
  assert.equal(refused.length, 4); // the four cheats and nothing else
  assert.ok(refused.every((t) => t.includes('Refused.')));
  assert.deepEqual(errors, []);
  assert.deepEqual(outside, []);
  await page.setViewportSize({ width: 390, height: 844 });
  await shot('b5-phone', { fullPage: true });
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
  await page.close();
});

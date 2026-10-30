#!/usr/bin/env node
// Reads property-level Search Console screens through the already authorised
// ShareSpider Chrome profile. No URL inspection and no extra browser window.
import { mkdir, writeFile, rm } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
const core = process.env.SHARESPIDER_PLAYWRIGHT_CORE;
if (!core) throw new Error('The bundled Playwright runtime is unavailable.');
const { chromium } = await import(core);
const args = Object.fromEntries(process.argv.slice(2).reduce((out, item, index, all) => {
  if (item.startsWith('--')) out.push([item.slice(2), all[index + 1]]);
  return out;
}, []));
const target = String(args.target || '').trim();
const output = resolve(String(args.output || 'gsc-property-reports.json'));
const status = resolve(String(args.status || 'gsc-property-reports-status.json'));
const metrics = [];
async function state(message) { await mkdir(dirname(status), { recursive: true }); await writeFile(status, JSON.stringify({ message, updatedAt: new Date().toISOString() })); }
function resource(value) { const url = new URL(value); url.search = ''; url.hash = ''; return `${url.protocol}//${url.host}/`; }
function number(value) { return String(value || '').replace(/[\s,]/g, '').replace(/[^0-9.]/g, ''); }
function findValue(text, patterns) {
  for (const pattern of patterns) {
    const found = text.match(pattern);
    if (found?.[1]) return number(found[1]) || found[1].trim();
  }
  return '';
}
function add(group, label, value) { if (value !== '' && value !== undefined && value !== null) metrics.push({ group, label, value: String(value) }); }
async function visit(page, url, label) { await state(`Opening ${label}`); await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 30_000 }); await page.waitForTimeout(3500); return await page.locator('body').innerText(); }
async function tableRows(page, max = 20) {
  return await page.locator('table').evaluateAll((tables, maxRows) => {
    for (const table of tables) {
      const rows = [...table.querySelectorAll('tbody tr')].map(row => [...row.querySelectorAll('td')].map(cell => (cell.innerText || '').trim().replace(/\s+/g, ' '))).filter(row => row.length > 1 && row[0]);
      if (rows.length) return rows.slice(0, maxRows);
    }
    return [];
  }, max).catch(() => []);
}
let browser; let page;
try {
  if (!target) throw new Error('A target property URL is required.');
  await mkdir(dirname(output), { recursive: true }); await rm(output, { force: true });
  browser = await chromium.connectOverCDP('http://127.0.0.1:9222');
  const context = browser.contexts()[0]; if (!context) throw new Error('The ShareSpider Chrome profile is not ready.');
  page = await context.newPage();
  const id = encodeURIComponent(resource(target));
  let body = await visit(page, `https://search.google.com/search-console/settings/crawl-stats?resource_id=${id}`, 'Crawl stats');
  const crawl = [
    ['Total crawl requests', [/Total crawl requests\s*([\d,. ]+)/i, /Всего запросов[^\d]*([\d,. ]+)/i]],
    ['Average response time (ms)', [/Average response time[^\d]*([\d,. ]+)/i, /Среднее время ответа[^\d]*([\d,. ]+)/i]],
    ['301 redirects', [/(?:301)[^\d]*([\d,. ]+)/i]], ['302 redirects', [/(?:302)[^\d]*([\d,. ]+)/i]],
    ['304 not modified', [/(?:304)[^\d]*([\d,. ]+)/i]], ['404 not found', [/(?:404)[^\d]*([\d,. ]+)/i]],
    ['4xx responses', [/(?:4xx)[^\d]*([\d,. ]+)/i]], ['5xx responses', [/(?:5xx|500)[^\d]*([\d,. ]+)/i]],
    ['Page could not be reached', [/Page could not be reached[^\d]*([\d,. ]+)/i]], ['Timeout', [/Timeout[^\d]*([\d,. ]+)/i]]
  ];
  for (const [label, patterns] of crawl) add('Crawl stats', label, findValue(body, patterns));
  body = await visit(page, `https://search.google.com/search-console/settings/crawl-stats/host-status?resource_id=${id}`, 'Host status');
  add('Crawl stats', 'Server connectivity problems · last month', findValue(body, [/Server connectivity[^\d]*([\d,. ]+)/i, /Подключение к серверу[^\d]*([\d,. ]+)/i]));
  const connectivity = [...body.matchAll(/(?:Server connectivity|Подключение к серверу)[^\n]*\n?[^\d]*(\d+)/gi)].map(match => match[1]);
  if (connectivity[1]) add('Crawl stats', 'Server connectivity problems · two months ago', connectivity[1]);
  body = await visit(page, `https://search.google.com/search-console/performance/insights?resource_id=${id}`, 'Search performance insights');
  add('Performance insights · 28 days', 'Clicks', findValue(body, [/Clicks\s*([\d,. ]+)/i, /Клики\s*([\d,. ]+)/i]));
  add('Performance insights · 28 days', 'Impressions', findValue(body, [/Impressions\s*([\d,. ]+)/i, /Показы\s*([\d,. ]+)/i]));
  add('Performance insights · 28 days', 'Image search clicks', findValue(body, [/(?:Image search|Поиск по изображениям)[^\d]*([\d,. ]+)/i]));
  add('Performance insights · 28 days', 'Branded traffic', findValue(body, [/Branded\s*(\d+(?:[.,]\d+)?%)/i, /Брендов[^\d]*(\d+(?:[.,]\d+)?%)/i]));
  for (const row of await tableRows(page, 100)) {
    if (/^[A-Za-zА-Яа-я .'-]{2,}$/.test(row[0]) && /\d/.test(row.slice(1).join(' '))) add('Performance insights · country', row[0], row.slice(1).join(' · '));
  }
  body = await visit(page, `https://search.google.com/search-console/performance/search-analytics?resource_id=${id}`, 'Search results performance');
  for (const [label, patterns] of [['Total clicks', [/Total clicks\s*([\d,. ]+)/i, /Всего кликов\s*([\d,. ]+)/i]], ['Total impressions', [/Total impressions\s*([\d,. ]+)/i, /Всего показов\s*([\d,. ]+)/i]], ['Average CTR', [/Average CTR\s*([\d., ]+%)/i, /Средний CTR\s*([\d., ]+%)/i]], ['Average position', [/Average position\s*([\d., ]+)/i, /Средняя позиция\s*([\d., ]+)/i]]]) add('Search analytics · 28 days', label, findValue(body, patterns));
  body = await visit(page, `https://search.google.com/search-console/performance/search-analytics/ai?resource_id=${id}`, 'AI search performance');
  add('AI search · 28 days', 'Impressions', findValue(body, [/Impressions\s*([\d,. ]+)/i, /Показы\s*([\d,. ]+)/i]));
  let rows = await tableRows(page, 100);
  for (const row of rows) { if (/^https?:\/\//i.test(row[0])) add('AI search · page', row[0], row.slice(1).join(' · ')); }
  // Switch tabs by text when Google has rendered the controls in this locale.
  for (const [tab, group, limit] of [['Countries', 'AI search · country', 10], ['Страны', 'AI search · country', 10], ['Devices', 'AI search · device', 3], ['Устройства', 'AI search · device', 3]]) {
    const control = page.getByText(tab, { exact: true }).first();
    if (await control.isVisible().catch(() => false)) { await control.click().catch(() => {}); await page.waitForTimeout(900); rows = await tableRows(page, limit); for (const row of rows) add(group, row[0], row.slice(1).join(' · ')); }
  }
  const report = { target, fetchedAt: new Date().toISOString(), metrics };
  await writeFile(output, JSON.stringify(report, null, 2)); await state('Search Console property reports imported');
} catch (error) { await state(error instanceof Error ? error.message : String(error)); console.error(error); process.exitCode = 1; }
finally { await page?.close().catch(() => {}); await browser?.close().catch(() => {}); }

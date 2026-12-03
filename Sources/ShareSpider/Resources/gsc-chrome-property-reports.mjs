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
// GSC abbreviates large values (for example, "1.61K" and "408 тыс.").
// Keep their real magnitude rather than saving the display mantissa only.
function number(value) {
  const raw = String(value || '').replace(/[\u00a0\u202f]/g, ' ').trim();
  const suffix = raw.match(/(k|thousand|тыс\.?|m|million|млн\.?)\s*$/i)?.[1]?.toLowerCase();
  const multiplier = /^(k|thousand|тыс)/i.test(suffix || '') ? 1_000 : /^(m|million|млн)/i.test(suffix || '') ? 1_000_000 : 1;
  let source = raw.replace(/[^0-9.,\s]/g, '').replace(/\s/g, '');
  if (!source) return '';
  // A separator followed by exactly three digits is normally a thousands
  // separator in GSC. Otherwise retain it as the decimal separator.
  if (source.includes(',') && source.includes('.')) {
    const decimal = Math.max(source.lastIndexOf(','), source.lastIndexOf('.'));
    source = source.split('').filter((char, index) => char !== ',' && char !== '.' || index === decimal).join('').replace(',', '.');
  } else if (/[,.]\d{3}$/.test(source)) {
    source = source.replace(/[,.]/g, '');
  } else {
    source = source.replace(',', '.');
  }
  const parsed = Number.parseFloat(source);
  if (!Number.isFinite(parsed)) return '';
  const result = parsed * multiplier;
  return String(Number.isInteger(result) ? result : result);
}
function findValue(text, patterns) {
  for (const pattern of patterns) {
    const found = text.match(pattern);
    if (found?.[1]) return number(found[1]) || found[1].trim();
  }
  return '';
}
function add(group, label, value) { if (value !== '' && value !== undefined && value !== null) metrics.push({ group, label, value: String(value) }); }
function firstURL(value) {
  const match = String(value || '').match(/https?:\/\/[^\s<>"'|]+/i);
  if (!match) return '';
  try { return new URL(match[0].replace(/[),.;]+$/, '')).toString(); } catch { return ''; }
}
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
async function activateTab(page, labels) {
  const tabs = page.locator('[role="tab"]');
  const count = await tabs.count().catch(() => 0);
  for (let index = 0; index < count; index++) {
    const tab = tabs.nth(index);
    const text = (await tab.innerText().catch(() => '')).trim().toLowerCase();
    if (labels.some(label => text === label || text.includes(label))) {
      await tab.click().catch(() => {});
      await page.waitForTimeout(900);
      return true;
    }
  }
  return false;
}
function crawlMetricLabel(text) {
  const value = String(text || '').toLowerCase();
  if (/not found|не найдено|\b404\b/.test(value)) return '404 not found';
  if (/moved permanently|перемещено навсегда|\b301\b/.test(value)) return '301 redirects';
  if (/found \(302\)|временно перемещено|\b302\b/.test(value)) return '302 redirects';
  if (/not modified|не изменено|\b304\b/.test(value)) return '304 not modified';
  if (/page could not be reached|страница недоступна/.test(value)) return 'Page could not be reached';
  if (/timeout|тайм-?аут|превышено время/.test(value)) return 'Timeout';
  if (/\b5xx\b|\b500\b|ошибка сервера/.test(value)) return '5xx responses';
  if (/\b4xx\b|ошибка клиента/.test(value)) return '4xx responses';
  return '';
}
async function crawlDetailLinks(page) {
  return await page.locator('a[href*="/settings/crawl-stats/drilldown"]').evaluateAll(anchors => anchors.map(anchor => {
    const container = anchor.closest('[role="row"], li, article, section, div');
    return { href: anchor.href, context: (container?.innerText || anchor.innerText || '').trim() };
  }).filter(item => item.href)).catch(() => []);
}
async function importCrawlDrilldowns(page, id) {
  const links = await crawlDetailLinks(page);
  // The 404 drilldown has a stable response selector. Keep it as a fallback
  // because it is the most important count and some GSC layouts hide its link
  // until the response chart is expanded.
  links.push({
    href: `https://search.google.com/search-console/settings/crawl-stats/drilldown?resource_id=${id}&response=2`,
    context: 'Not found (404)'
  });
  const visited = new Set();
  for (const link of links) {
    if (visited.has(link.href)) continue;
    visited.add(link.href);
    const detail = await visit(page, link.href, 'Crawl stats detail');
    const label = crawlMetricLabel(`${link.context}\n${detail}`);
    if (!label) continue;
    const value = findValue(detail, [
      /Total crawl requests\s*([\d,.\s]+(?:\s*(?:K|thousand|тыс\.?|M|million|млн\.?))?)/i,
      /Всего запросов[^\d]*([\d,.\s]+(?:\s*(?:тыс\.?|млн\.?|K|M))?)/i
    ]);
    if (value) add('Crawl stats', label, value);
  }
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
    ['Total crawl requests', [/Total crawl requests\s*([\d,.\s]+(?:\s*(?:K|thousand|тыс\.?|M|million|млн\.?))?)/i, /Всего запросов[^\d]*([\d,.\s]+(?:\s*(?:тыс\.?|млн\.?|K|M))?)/i]],
    ['Average response time (ms)', [/Average response time[^\d]*([\d,.\s]+)/i, /Среднее время ответа[^\d]*([\d,.\s]+)/i]]
  ];
  for (const [label, patterns] of crawl) add('Crawl stats', label, findValue(body, patterns));
  await importCrawlDrilldowns(page, id);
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
  for (const row of rows) {
    const url = firstURL(row[0]);
    if (url) add('AI search · page', url, row.slice(1).join(' · '));
  }
  // Use actual tab controls, not a generic text match: a page URL can contain
  // the same word and previously caused the page table to be saved as countries.
  if (await activateTab(page, ['countries', 'страны'])) {
    rows = await tableRows(page, 10);
    for (const row of rows) {
      if (!/https?:\/\//i.test(row[0]) && row[0].trim().length > 1) add('AI search · country', row[0], row.slice(1).join(' · '));
    }
  }
  if (await activateTab(page, ['devices', 'устройства'])) {
    rows = await tableRows(page, 3);
    for (const row of rows) {
      if (/desktop|mobile|tablet|компьютер|мобиль|планшет/i.test(row[0])) add('AI search · device', row[0], row.slice(1).join(' · '));
    }
  }
  const report = { target, fetchedAt: new Date().toISOString(), parserVersion: 3, metrics };
  await writeFile(output, JSON.stringify(report, null, 2)); await state('Search Console property reports imported');
} catch (error) { await state(error instanceof Error ? error.message : String(error)); console.error(error); process.exitCode = 1; }
finally { await page?.close().catch(() => {}); await browser?.close().catch(() => {}); }

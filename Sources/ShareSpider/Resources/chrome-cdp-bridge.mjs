import readline from 'node:readline';
import { spawn } from 'node:child_process';
import { unlink, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';

const corePath = process.env.SHARESPIDER_PLAYWRIGHT_CORE;
if (!corePath) throw new Error('playwright-core is unavailable for the Chrome CDP bridge.');
const { chromium } = await import(corePath);

let browser;
let context;
let dedicatedChrome;
let connecting;
let shuttingDown;
let idleShutdownTimer;
const pageSlots = [];
const pageWaiters = [];
// One rendered page is enough for the fallback crawler. Multiple tabs make
// Chrome run several renderer processes at full speed and compete with the
// Swift crawl queue for CPU.
const maxConcurrentPages = 1;
// A challenged page may need the initial navigation, a short cookie-setting
// pause and one retry. Keep the outer deadline long enough for that sequence.
const inspectionTimeoutMilliseconds = 45_000;
const idleShutdownMilliseconds = 5_000;

function cancelIdleShutdown() {
  if (idleShutdownTimer) clearTimeout(idleShutdownTimer);
  idleShutdownTimer = undefined;
}

async function shutdownBrowser() {
  cancelIdleShutdown();
  if (shuttingDown) return await shuttingDown;
  if (!browser) return;
  shuttingDown = (async () => {
    const activeBrowser = browser;
    // `close()` on a CDP attachment may only disconnect Playwright. Send the
    // Chromium browser command first so the dedicated Chrome process and all
    // of its helpers really exit. This profile is crawler-only (port 9223).
    try {
      const session = await activeBrowser.newBrowserCDPSession();
      await session.send('Browser.close');
    } catch {
      try { await activeBrowser.close(); } catch {}
    }
    if (dedicatedChrome?.exitCode === null) dedicatedChrome.kill('SIGTERM');
    browser = undefined;
    context = undefined;
    pageSlots.length = 0;
    dedicatedChrome = undefined;
  })();
  try { await shuttingDown; } finally { shuttingDown = undefined; }
}

function scheduleIdleShutdown() {
  cancelIdleShutdown();
  idleShutdownTimer = setTimeout(() => {
    if (!pageSlots.some(slot => slot.busy) && pageWaiters.length === 0) {
      void shutdownBrowser();
    }
  }, idleShutdownMilliseconds);
}

async function debuggerEndpoint(port) {
  const response = await fetch(`http://127.0.0.1:${port}/json/version`, { signal: AbortSignal.timeout(3_000) });
  const version = await response.json();
  if (!version.webSocketDebuggerUrl) throw new Error('Local Chrome did not provide a CDP WebSocket endpoint.');
  return version.webSocketDebuggerUrl;
}

async function connectPort(port, timeout = 12_000) {
  const endpoint = await debuggerEndpoint(port);
  return await chromium.connectOverCDP(endpoint, { timeout });
}

async function startDedicatedChrome() {
  if (!dedicatedChrome || dedicatedChrome.exitCode !== null) {
    const executable = process.env.SHARESPIDER_CHROME_EXECUTABLE;
    if (!executable) throw new Error('Google Chrome was not found. Install Google Chrome, then try again.');
    const profile = path.join(os.homedir(), 'Library', 'Application Support', 'ShareSpider', 'ChromeCrawlerProfile');
    dedicatedChrome = spawn(executable, [
      '--remote-debugging-port=9223',
      `--user-data-dir=${profile}`,
      // Keep the crawler browser out of the user's workspace. It is a real
      // local Chrome process with a persistent profile, but has no visible UI.
      '--headless=new', '--no-first-run', '--no-default-browser-check', '--disable-background-networking'
    ], { stdio: 'ignore' });
  }
  let lastError;
  for (let attempt = 0; attempt < 20; attempt += 1) {
    try { return await connectPort(9223, 15_000); }
    catch (error) { lastError = error; await new Promise(resolve => setTimeout(resolve, 500)); }
  }
  throw lastError ?? new Error('Dedicated local Chrome did not start.');
}

async function connect() {
  if (shuttingDown) await shuttingDown;
  if (browser?.isConnected()) return;
  if (connecting) return await connecting;
  connecting = (async () => {
    // Never attach the crawler to the interactive GSC browser. The crawler
    // owns a separate headless Chrome profile so its tabs, workers and cookies
    // cannot interfere with a user-driven Search Console export.
    try { browser = await connectPort(9223); }
    catch { browser = await startDedicatedChrome(); }
    context = browser.contexts()[0] ?? await browser.newContext();
    // Chrome intentionally survives app restarts to preserve challenge
    // cookies. CDP tabs do too, and without cleanup every run used to leave
    // more loaded pages, iframes and timers behind until later inspections
    // timed out. This profile belongs exclusively to the crawler (port 9223),
    // so closing its stale pages cannot touch the user's normal or GSC Chrome.
    const stalePages = context.pages();
    await Promise.allSettled(stalePages.map(page => page.close({ runBeforeUnload: false })));
    browser.on('disconnected', () => {
      browser = undefined; context = undefined; pageSlots.length = 0;
    });
  })();
  try { await connecting; } finally { connecting = undefined; }
}

async function acquirePage() {
  cancelIdleShutdown();
  await connect();
  while (true) {
    const idle = pageSlots.find(slot => !slot.busy);
    if (idle) { idle.busy = true; return idle; }
    if (pageSlots.length < maxConcurrentPages) {
      const slot = { page: undefined, busy: true, auditToken: '', auditHost: '', auditSubdomains: false };
      pageSlots.push(slot);
      try {
        slot.page = await context.newPage();
        // The crawler needs the document, scripts, styles and API requests to
        // pass JS/WAF challenges and discover rendered links. Pixels and font
        // files do not affect that result, but can dominate CPU, memory and
        // bandwidth on image-heavy sites.
        await slot.page.route('**/*', route => {
          const request = route.request();
          const resourceType = request.resourceType();
          if (resourceType === 'image' || resourceType === 'media' || resourceType === 'font') {
            return route.abort();
          }
          const headers = { ...request.headers() };
          delete headers['x-bd-audit'];
          let requestHost = '';
          try { requestHost = new URL(request.url()).hostname.toLowerCase(); } catch {}
          const normalizedRequestHost = requestHost.startsWith('www.') ? requestHost.slice(4) : requestHost;
          const normalizedAuditHost = slot.auditHost.startsWith('www.') ? slot.auditHost.slice(4) : slot.auditHost;
          const authorized = normalizedRequestHost === normalizedAuditHost ||
            (slot.auditSubdomains && normalizedRequestHost.endsWith(`.${normalizedAuditHost}`));
          if (slot.auditToken && normalizedAuditHost && authorized) headers['X-BD-Audit'] = slot.auditToken;
          return route.continue({ headers });
        });
        return slot;
      }
      catch (error) { pageSlots.splice(pageSlots.indexOf(slot), 1); throw error; }
    }
    // A signal rather than a slot lets a discarded page be replaced cleanly.
    await new Promise(resolve => pageWaiters.push(resolve));
  }
}

async function releasePage(slot) {
  // Do not leave the last inspected site's timers, animations and workers
  // running after the crawl is stopped. The browser context keeps challenge
  // cookies, while an empty tab drops the site's ongoing CPU workload.
  try { await slot.page.goto('about:blank', { waitUntil: 'commit', timeout: 2_000 }); } catch {}
  slot.auditToken = '';
  slot.auditHost = '';
  slot.auditSubdomains = false;
  slot.busy = false;
  const waiter = pageWaiters.shift();
  if (waiter) waiter();
  else scheduleIdleShutdown();
}

async function discardPage(slot) {
  const index = pageSlots.indexOf(slot);
  if (index >= 0) pageSlots.splice(index, 1);
  try { await slot.page?.close({ runBeforeUnload: false }); } catch {}
  // Wake one waiting request so it can create a clean replacement tab.
  const waiter = pageWaiters.shift();
  if (waiter) waiter();
  else scheduleIdleShutdown();
}

async function withDeadline(work, milliseconds) {
  let timer;
  try {
    return await Promise.race([
      work(),
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('ShareSpider CDP inspection timed out.')), milliseconds);
      })
    ]);
  } finally {
    clearTimeout(timer);
  }
}

async function inspect(request) {
  let slot;
  let discardSlot = false;
  try {
    slot = await acquirePage();
    const auditToken = typeof request.xBDAuditToken === 'string' ? request.xBDAuditToken.trim() : '';
    slot.auditToken = auditToken;
    slot.auditHost = typeof request.auditHost === 'string' ? request.auditHost.toLowerCase() : '';
    slot.auditSubdomains = request.auditSubdomains === 'true';
    const { response, html } = await withDeadline(async () => {
      let latestDocumentResponse;
      const observeDocument = candidate => {
        if (candidate.frame() === slot.page.mainFrame() && candidate.request().resourceType() === 'document') {
          latestDocumentResponse = candidate;
        }
      };
      slot.page.on('response', observeDocument);
      try {
        let response = await slot.page.goto(request.url, { waitUntil: 'domcontentloaded', timeout: 20_000 });
        if ((response?.status() ?? 0) >= 400) {
          // JS/WAF challenge pages commonly install a cookie and reload a few
          // seconds later. Keep the tab alive, then make one explicit retry if
          // the automatic navigation did not reach a successful document.
          await slot.page.waitForTimeout(3_500);
          response = latestDocumentResponse ?? response;
          if ((response?.status() ?? 0) >= 400) {
            response = await slot.page.goto(request.url, { waitUntil: 'domcontentloaded', timeout: 20_000 });
            await slot.page.waitForTimeout(750);
            response = latestDocumentResponse ?? response;
          }
        }
        return { response, html: await slot.page.content() };
      } finally {
        slot.page.off('response', observeDocument);
      }
    }, inspectionTimeoutMilliseconds);
    // Keep the IPC response bounded. Status verification remains useful even
    // when a rare HTML document is too large to send back for parsing.
    const bodyIsAvailable = Buffer.byteLength(html) <= 4 * 1024 * 1024;
    const htmlPath = bodyIsAvailable
      ? path.join(os.tmpdir(), `sharespider-cdp-${request.id}.html`)
      : '';
    if (htmlPath) {
      await writeFile(htmlPath, html, 'utf8');
      // Swift normally removes the file immediately after reading it. Keep a
      // fallback cleanup for an app crash or an actor-level timeout.
      const cleanup = setTimeout(() => { void unlink(htmlPath).catch(() => {}); }, 120_000);
      cleanup.unref();
    }
    process.stdout.write(JSON.stringify({
      id: request.id,
      status: response?.status() ?? null,
      url: slot.page.url(),
      contentLength: Buffer.byteLength(html),
      contentType: await response?.headerValue('content-type') ?? '',
      htmlPath,
      error: bodyIsAvailable ? '' : 'Chrome page is larger than the local parsing limit.'
    }) + '\n');
  } catch (error) {
    discardSlot = String(error?.message ?? error).includes('timed out');
    process.stdout.write(JSON.stringify({ id: request.id, status: null, url: '', contentLength: 0, contentType: '', error: String(error?.message ?? error) }) + '\n');
  } finally {
    if (slot) {
      if (discardSlot) await discardPage(slot);
      else await releasePage(slot);
    }
  }
}

const input = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
for await (const line of input) {
  try {
    const request = JSON.parse(line);
    // A fixed one-tab pool keeps CDP bounded while preserving one profile and
    // its cookies for the complete crawl.
    void inspect(request);
  } catch (error) {
    process.stdout.write(JSON.stringify({ id: '', status: null, url: '', contentLength: 0, error: String(error?.message ?? error) }) + '\n');
  }
}
await shutdownBrowser();

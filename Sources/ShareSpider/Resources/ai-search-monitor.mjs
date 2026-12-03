import { readFile, writeFile, mkdir, appendFile, access, lstat, readlink, rm, cp } from 'node:fs/promises';
import { spawn } from 'node:child_process';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';

const corePath = process.env.SHARESPIDER_PLAYWRIGHT_CORE;
if (!corePath) throw new Error('playwright-core is unavailable for AI Search.');
const { chromium } = await import(corePath);

const [inputPath, outputPath] = process.argv.slice(2);
if (!inputPath || !outputPath) throw new Error('Usage: ai-search-monitor.mjs input.json output.json');
const { project, queries, proxy, progressPath } = JSON.parse(await readFile(inputPath, 'utf8'));
// AI monitoring uses a dedicated, visible ShareSpider profile. It never opens
// or copies the user's everyday Chrome profile: that keeps sign-ins private,
// works on every colleague's Mac, and remains compatible with Chrome's CDP
// restrictions for the default browser profile.
const profileDirectory = process.env.SHARESPIDER_AI_CHROME_PROFILE || 'Default';
const aiChromeRoot = process.env.SHARESPIDER_AI_CHROME_ROOT || path.join(os.homedir(), 'Library', 'Application Support', 'ShareSpider', 'AIChromeProfile');
const screenshotsDirectory = path.join(os.homedir(), 'Library', 'Application Support', 'ShareSpider', 'AISearchScreenshots');
const chromeCDPPort = 9235;
const chromeCDPStartupTimeoutMilliseconds = 60_000;
let screenshotSequence = 0;

// Swift's default Codable Date representation is seconds since
// 2001-01-01, not an ISO string. Keeping this numeric form lets the complete
// result (including links) decode instead of discarding the whole report.
function swiftReferenceDateSeconds() {
  return Date.now() / 1_000 - 978_307_200;
}

async function log(message, result = null) {
  if (!progressPath) return;
  await appendFile(progressPath, `${JSON.stringify({ message, result })}\n`).catch(() => {});
}

async function pathExists(item) {
  try { await access(item); return true; } catch { return false; }
}

// Chrome's SingletonLock is often a symbolic link to a socket/host which is
// deliberately not a regular local file. `access()` follows that link and may
// report ENOENT even while Chrome owns the profile. `lstat()` checks the lock
// entry itself, so we never start a second non-debuggable Chrome window.
async function entryExists(item) {
  try { await lstat(item); return true; } catch { return false; }
}

await mkdir(screenshotsDirectory, { recursive: true });

function parameters(raw) {
  const params = new URLSearchParams();
  for (const piece of String(raw ?? '').split('&')) {
    const [key, ...rest] = piece.split('=');
    if (key?.trim()) params.set(key.trim(), rest.join('='));
  }
  return params;
}

function destination(engine, phrase) {
  const extra = parameters(project.extraGETParameters);
  if (engine === 'Google Search' || engine === 'Google AI Mode') {
    const url = new URL('https://www.google.com/search');
    url.searchParams.set('q', phrase);
    url.searchParams.set('hl', project.language || 'ru');
    url.searchParams.set('gl', project.country || 'RU');
    if (project.uule?.trim()) url.searchParams.set('uule', project.uule.trim());
    // Google currently uses the AI Mode route in compatible accounts.  The
    // final rendered page is still parsed defensively if Google changes it.
    if (engine === 'Google AI Mode') url.searchParams.set('udm', '50');
    for (const [key, value] of extra) url.searchParams.set(key, value);
    return url;
  }
  if (engine === 'Yandex Search' || engine === 'Yandex Alice') {
    const url = new URL('https://yandex.ru/search/');
    url.searchParams.set('text', phrase);
    url.searchParams.set('lr', project.country || 'RU');
    url.searchParams.set('lang', project.language || 'ru');
    for (const [key, value] of extra) url.searchParams.set(key, value);
    return url;
  }
  // Chat services use their own signed-in sessions in the dedicated Chrome
  // profile. Their prompts are entered after the page has loaded rather than
  // guessed from non-standard URL formats.
  const chatURLs = {
    'ChatGPT': 'https://chatgpt.com/',
    'Perplexity': 'https://www.perplexity.ai/',
    'Alice AI (GPT)': 'https://alice.yandex.ru/',
    'DeepSeek': 'https://chat.deepseek.com/',
    'Claude': 'https://claude.ai/new',
    'Grok': 'https://grok.com/',
    'GigaChat': 'https://giga.chat/',
    'Qwen': 'https://chat.qwen.ai/',
    'Gemini': 'https://gemini.google.com/app'
  };
  return new URL(chatURLs[engine] ?? 'https://chatgpt.com/');
}

function isChatBot(engine) {
  return !['Google Search', 'Google AI Mode', 'Yandex Search', 'Yandex Alice'].includes(engine);
}

async function sendPrompt(page, phrase, engine = '') {
  const initialBody = await page.locator('body').innerText({ timeout: 3_000 }).catch(() => '');
  // Gemini renders a fully branded landing page for a signed-out session. It
  // has no chat composer, so treating it as a broken Send button hid the
  // actionable cause from the analyst.
  if (engine === 'Gemini' && /start (a )?chat with gemini|начать чат с gemini/i.test(initialBody)) {
    return { sent: false, baseline: '', signInRequired: true, method: 'Gemini sign-in required' };
  }
  const composers = page.locator('textarea, [contenteditable="true"], [role="textbox"]');
  const composerCount = await composers.count().catch(() => 0);
  let composer = null;
  for (let index = 0; index < composerCount; index += 1) {
    const candidate = composers.nth(index);
    if (await candidate.isVisible().catch(() => false) && await candidate.isEditable().catch(() => false)) { composer = candidate; break; }
  }
  if (!composer) {
    return { sent: false, baseline: '' };
  }
  const baseline = await chatAnswerText(page);
  await composer.fill(phrase, { timeout: 10_000 });
  await page.waitForTimeout(500);
  const composerStillContainsPrompt = async () => composer.evaluate((node, expected) => {
    const current = (node instanceof HTMLTextAreaElement ? node.value : node.textContent) ?? '';
    return current.trim().includes(String(expected).trim());
  }, phrase).catch(() => false);
  // ChatGPT's current button is `data-testid=send-button`. Prefer an
  // explicit click, then use Enter only when a supported service has no
  // clickable submit control.
  const sendButtons = page.locator([
    'button[data-testid="send-button"]',
    'button[aria-label="Send prompt"]',
    'button[aria-label="Send"]',
    'button[aria-label="Отправить сообщение"]',
    'button[type="submit"]'
  ].join(', '));
  const buttonCount = await sendButtons.count().catch(() => 0);
  let sendButton = null;
  for (let index = 0; index < buttonCount; index += 1) {
    const candidate = sendButtons.nth(index);
    if (await candidate.isVisible().catch(() => false) && await candidate.isEnabled().catch(() => false)) { sendButton = candidate; break; }
  }
  let accepted = false;
  let method = '';
  if (sendButton) {
    await sendButton.click({ timeout: 5_000 });
    await page.waitForTimeout(1_000);
    accepted = await isGenerating(page) || !await composerStillContainsPrompt();
    method = 'CSS Send button';
  }
  if (!accepted) {
    await composer.press('Enter');
    await page.waitForTimeout(1_000);
    accepted = await isGenerating(page) || !await composerStillContainsPrompt();
    method = 'Enter';
  }
  // A freshly opened page can finish enabling its composer just after the
  // first click/Enter check. Retry once only when the original text is still
  // visibly present, so a completed submission is never duplicated.
  if (!accepted && await composerStillContainsPrompt()) {
    await page.waitForTimeout(1_500);
    await composer.press('Enter').catch(() => {});
    await page.waitForTimeout(1_000);
    accepted = await isGenerating(page) || !await composerStillContainsPrompt();
    method = 'retry Enter';
  }
  return { sent: accepted, baseline, method };
}

function aliases() {
  return [project.name, ...(project.brandAliases ?? []), project.siteURL]
    .map(value => String(value ?? '').trim().toLowerCase())
    .filter(Boolean);
}

function hostMatches(value) {
  try {
    const host = new URL(value).hostname.replace(/^www\./, '').toLowerCase();
    const monitored = new URL(project.siteURL).hostname.replace(/^www\./, '').toLowerCase();
    return host === monitored || host.endsWith(`.${monitored}`);
  } catch { return false; }
}

async function visibleText(page, selector) {
  try { return (await page.locator(selector).allInnerTexts()).join('\n').replace(/\s+/g, ' ').trim(); } catch { return ''; }
}

function isCaptchaText(text) {
  return /captcha|unusual traffic|проверка безопасности|подтвердите, что вы не робот/i.test(text);
}

async function pageHasCaptcha(page) {
  const body = await page.locator('body').innerText({ timeout: 2_000 }).catch(() => '');
  return isCaptchaText(body);
}

function readableNetworkError(error, engine) {
  const message = String(error?.message ?? error);
  if (/ERR_TUNNEL_CONNECTION_FAILED/i.test(message)) {
    return `${engine}: the configured Decodo proxy rejected the tunnel to this service. The page was not opened; select Direct or a proxy route that permits this service. The app did not silently fall back to a direct connection.`;
  }
  if (proxy && /ERR_HTTP_RESPONSE_CODE_FAILURE|Proxy Authentication Required|\b407\b/i.test(message)) {
    return `${engine}: Decodo rejected this Google request with proxy authentication HTTP 407. The configured proxy can be reached, but it is not currently authorised for Google. Select Direct for this project or check Google access in Decodo; the app did not switch IPs silently.`;
  }
  return message;
}

async function navigateWithRetry(page, url, engine) {
  let lastError;
  for (let attempt = 1; attempt <= 3; attempt += 1) {
    try {
      return await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 30_000 });
    } catch (error) {
      lastError = error;
      const message = String(error?.message ?? error);
      const transient = /ERR_NETWORK_CHANGED|ERR_INTERNET_DISCONNECTED|ERR_CONNECTION_RESET/i.test(message);
      if (!transient || attempt === 3) throw error;
      await log(`${engine}: network changed while opening the page; retrying (${attempt}/3).`);
      await page.waitForTimeout(3_000);
    }
  }
  throw lastError;
}

async function waitForManualCaptchaResolution(page) {
  // A CAPTCHA is a website access control. Keep the same visible Chrome tab
  // open so its user can solve it themselves, rather than sending a challenge
  // to a third-party solving service. The current query resumes only after it
  // clears, and the run records an error after the explicit 10-minute limit.
  if (!await pageHasCaptcha(page)) return true;
  await log('CAPTCHA detected. Waiting in the current Chrome tab for manual completion.');
  const deadline = Date.now() + 10 * 60_000;
  while (Date.now() < deadline) {
    await page.waitForTimeout(1_000);
    if (!await pageHasCaptcha(page)) { await log('CAPTCHA was completed; continuing the same query.'); return true; }
  }
  return false;
}

async function waitForSearchResults(page, engine) {
  // Google may reload more than once after a completed CAPTCHA. Do not treat a
  // blank transition page as a report and close the browser underneath the
  // user; wait until real search content is visible, or keep waiting through
  // another manually completed challenge.
  const deadline = Date.now() + 90_000;
  let announced = false;
  while (Date.now() < deadline) {
    if (await pageHasCaptcha(page)) {
      const cleared = await waitForManualCaptchaResolution(page);
      if (!cleared) return false;
      announced = false;
      continue;
    }
    const searchText = await visibleText(page, '#search, main, [role="main"]');
    const hasResultCards = await page.locator('#search a[href], #search .MjjYud, main a[href]').count().catch(() => 0) > 2;
    if (hasResultCards && searchText.length > 120) {
      // Let Google AI Overview finish its first visible render before parsing.
      await page.waitForTimeout(engine === 'Google AI Mode' ? 3_000 : 1_000);
      if (!await pageHasCaptcha(page)) return true;
      continue;
    }
    if (!announced) {
      await log(`${engine}: waiting for search results after navigation or CAPTCHA.`);
      announced = true;
    }
    await page.waitForTimeout(1_000);
  }
  return false;
}

async function chatAnswerText(page) {
  // These selectors deliberately cover the current public markup of the
  // supported chat services. We use only visible, rendered text and choose
  // the newest assistant block, never the prompt field or sidebar history.
  const selectors = [
    // ChatGPT currently changes this markup frequently. Keep both the old
    // author-role marker and the current conversation-turn/test-id variants.
    '[data-testid^="conversation-turn-"] [data-message-author-role="assistant"]',
    '[data-testid^="conversation-turn-"] .markdown',
    '[data-testid^="conversation-turn-"] [class*="prose"]',
    '[data-testid^="conversation-turn-"]',
    '[data-testid*="conversation-turn"] .markdown',
    '[data-message-author-role="assistant"]',
    'main .markdown', 'main [class*="prose"]',
    '[data-testid="answer"]',                 // Perplexity
    '.model-response-text', 'message-content', // Gemini
    '.ds-markdown', '.markdown',               // DeepSeek / common chat UIs
    '[data-testid*="assistant"]',
    'main article',
    // The unauthenticated mobile-web ChatGPT UI currently exposes neither
    // assistant roles nor conversation-turn attributes: its visible turn is
    // rendered directly inside one <main>. The pre-send baseline prevents a
    // lone composer/prompt from being mistaken for an answer.
    'main'
  ];
  for (const selector of selectors) {
    try {
      const texts = (await page.locator(selector).allInnerTexts())
        .map(text => text.replace(/\s+/g, ' ').trim())
        .filter(text => text.length > 30);
      if (texts.length) return texts.at(-1);
    } catch { /* try the next service-specific selector */ }
  }
  return '';
}

async function isGenerating(page) {
  try {
    return await page.locator('button[aria-label*="stop" i], button[data-testid*="stop" i], button:has-text("Stop generating"), button:has-text("Stop")').count() > 0;
  } catch { return false; }
}

async function dismissOptionalAuthModal(page) {
  // A guest ChatGPT session can show its sign-in sheet after an answer is
  // complete. It must not cover the evidence screenshot or the next prompt.
  // Only explicit close/not-now controls are touched; we never press Log in.
  const closeSelector = [
    '[role="dialog"] button[aria-label*="close" i]',
    '[role="dialog"] button[data-testid*="close" i]',
    '[role="dialog"] button:has-text("Not now")',
    '[role="dialog"] button:has-text("Не сейчас")',
    '[role="dialog"] button:has-text("Закрыть")'
  ].join(', ');
  const close = page.locator(closeSelector).first();
  if (await close.count().catch(() => 0)) {
    await close.click({ timeout: 1_500 }).catch(() => {});
    await page.waitForTimeout(200);
    return true;
  }
  return false;
}

function hasSubstantiveNewAnswer(candidate, baseline, prompt) {
  const normalize = value => String(value || '').replace(/\s+/g, ' ').trim();
  const current = normalize(candidate);
  const before = normalize(baseline);
  const submittedPrompt = normalize(prompt);
  if (!current || current === before) return false;
  // The unauthenticated ChatGPT renderer exposes the user prompt and its
  // answer together inside <main>. Remove what was already present and the
  // submitted prompt before deciding that a response has appeared.
  let added = current;
  if (before && added.includes(before)) added = added.replace(before, ' ');
  if (submittedPrompt) added = added.replace(submittedPrompt, ' ');
  added = added
    .replace(/\b(?:log in|sign up|войти|зарегистрироваться|chatgpt can make mistakes)\b/gi, ' ')
    .replace(/\s+/g, ' ').trim();
  // A real answer needs more than the echoed question and a few UI labels.
  return added.length >= 80;
}

async function waitForChatAnswer(page, baseline, prompt) {
  // A response can stream for longer than a fixed delay. Once it has stopped,
  // two half-second stable checks are enough; the old three one-second checks
  // visibly delayed every completed answer.
  // If a service never exposes a completion control, stable visible text is
  // still a reliable signal to preserve the answer rather than closing Chrome.
  const deadline = Date.now() + 150_000;
  let answer = '';
  let unchangedChecks = 0;
  let answerStarted = false;
  while (Date.now() < deadline) {
    if (await pageHasCaptcha(page)) {
      const cleared = await waitForManualCaptchaResolution(page);
      if (!cleared) return { answer, complete: false };
      // The service may replace the page after a solved challenge; start the
      // stability check again against the currently visible response.
      unchangedChecks = 0;
    }
    const candidate = await chatAnswerText(page);
    const generating = await isGenerating(page);
    if (hasSubstantiveNewAnswer(candidate, baseline, prompt)) {
      if (!answerStarted) { answerStarted = true; await log('Assistant response detected; waiting until it finishes.'); }
      if (candidate === answer && !generating) unchangedChecks += 1;
      else unchangedChecks = 0;
      answer = candidate;
      if (answer.length > 80 && unchangedChecks >= 5) {
        const closedModal = await dismissOptionalAuthModal(page);
        await log(closedModal ? 'Assistant response captured; optional sign-in window closed.' : 'Assistant response captured.');
        return { answer, complete: true };
      }
    }
    await page.waitForTimeout(500);
  }
  const closedModal = await dismissOptionalAuthModal(page);
  if (closedModal) await log('Optional sign-in window closed.');
  await log(answer ? 'Response is still generating after 150 seconds; saving the available text.' : 'No assistant response appeared within 150 seconds.');
  return { answer, complete: false };
}

function positionFromAnswerText(answerText) {
  const lower = answerText.toLowerCase();
  const positions = aliases()
    .map(alias => lower.indexOf(alias))
    .filter(index => index >= 0);
  if (!positions.length) return null;
  const firstBrandIndex = Math.min(...positions);
  // Chat answers commonly use “2. Brand” or “2) Brand”. If that structure
  // exists, it is a more meaningful position than the raw DOM link order.
  const numbers = [...answerText.slice(0, firstBrandIndex + 1).matchAll(/(?:^|\s)(\d{1,2})[.)]\s/g)];
  const lastNumber = numbers.at(-1)?.[1];
  const position = Number.parseInt(lastNumber ?? '', 10);
  return Number.isInteger(position) && position > 0 ? position : null;
}

async function authorizationStatus(page, engine, body, captcha, hasCapturedAnswer = false) {
  if (captcha) return 'CAPTCHA';
  if (!isChatBot(engine)) return 'Ready';
  // Guest ChatGPT keeps a persistent “Log in” panel below a perfectly valid
  // answer. A captured assistant response therefore proves the service was
  // usable for this query and must win over generic sign-in text in the UI.
  if (hasCapturedAnswer) return 'Ready';
  if (/sign in|log in|войти|авториз|создать аккаунт|create account|start (a )?chat with gemini|начать чат с gemini/i.test(body)) return 'Sign-in required';
  const composer = page.locator('textarea, [contenteditable="true"], [role="textbox"]').first();
  return await composer.count().catch(() => 0) > 0 ? 'Signed in' : 'Unknown';
}

function safeFilePart(value) {
  return String(value ?? '').replace(/[^a-z0-9а-яё]+/gi, '-').replace(/^-+|-+$/g, '').slice(0, 42) || 'result';
}

async function captureScreenshot(page, engine, query) {
  const file = `${new Date().toISOString().replace(/[:.]/g, '-')}-${++screenshotSequence}-${safeFilePart(engine)}-${safeFilePart(query.phrase)}.png`;
  const target = path.join(screenshotsDirectory, file);
  try {
    await page.screenshot({ path: target, fullPage: true, timeout: 15_000 });
    return target;
  } catch { return ''; }
}

function parseLooseJSON(value) {
  if (!value) return null;
  if (typeof value === 'object') return value;
  try { return JSON.parse(value); } catch { return null; }
}

function hostOf(value) {
  try { return new URL(value).hostname.replace(/^www\./, '').toLowerCase(); } catch { return ''; }
}

function sanitizePrepareBody(raw) {
  const value = parseLooseJSON(raw);
  const scrub = item => {
    if (Array.isArray(item)) return item.map(scrub);
    if (!item || typeof item !== 'object') return item;
    return Object.fromEntries(Object.entries(item).map(([key, child]) => [key, /token|secret|cookie|authorization|credential/i.test(key) ? '[redacted]' : scrub(child)]));
  };
  try { return JSON.stringify(scrub(value ?? raw), null, 2).slice(0, 24_000); } catch { return String(raw).slice(0, 24_000); }
}

// Runs in the ChatGPT document at document-start. This mirrors the proven
// GEO Inspector approach: wrap page fetch(), clone only SSE responses and
// parse their `data:` blocks without consuming ChatGPT's own response body.
function installChatGPTSSEHook() {
  const key = '__shareSpiderChatGPTSSEv1';
  if (window[key]) return;
  const state = { sessions: [] };
  window[key] = state;
  const parse = value => { try { return JSON.parse(value); } catch { return null; } };
  const consumeBlock = (session, block) => {
    const lines = block.split(/\r?\n/).filter(line => line.startsWith('data:'));
    if (!lines.length) return;
    const data = lines.map(line => line.slice(5).trimStart()).join('\n');
    if (data === '[DONE]') return;
    const event = parse(data);
    if (event && session.events.length < 5_000) session.events.push(event);
  };
  const consume = async (response, session) => {
    if (!response.body) { session.complete = true; return; }
    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let pending = '';
    try {
      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        pending += decoder.decode(value, { stream: true });
        let match;
        while ((match = /\r?\n\r?\n/.exec(pending))) {
          consumeBlock(session, pending.slice(0, match.index));
          pending = pending.slice(match.index + match[0].length);
        }
      }
      pending += decoder.decode();
      if (pending) consumeBlock(session, pending);
    } catch { /* ChatGPT may abort a superseded stream. */ }
    finally { session.complete = true; try { reader.releaseLock(); } catch {} }
  };
  const nativeFetch = window.fetch;
  window.fetch = function (...args) {
    const input = args[0];
    const url = typeof input === 'string' || input instanceof URL ? String(input) : input?.url || '';
    const result = Reflect.apply(nativeFetch, this, args);
    return Promise.resolve(result).then(response => {
      const contentType = response.headers?.get('content-type') || '';
      // Match the supplied GEO Inspector: the browser may use a different
      // internal SSE endpoint for a turn, so content type is the reliable
      // discriminator, not a guessed URL path.
      if (response.ok && /text\/event-stream/i.test(contentType)) {
        const session = { endpoint: url, events: [], complete: false };
        state.sessions.push(session);
        if (state.sessions.length > 8) state.sessions.shift();
        void consume(response.clone(), session);
      }
      return response;
    });
  };
  // The guest mobile-web renderer can deliver the same conversation stream
  // through XMLHttpRequest (`/unauth-mweb/conversation/updates`) rather than
  // fetch. This is the XHR branch used by the supplied GEO Inspector.
  if (window.XMLHttpRequest && !window.XMLHttpRequest.prototype.open.__shareSpiderGEOHook) {
    const nativeOpen = window.XMLHttpRequest.prototype.open;
    const nativeSend = window.XMLHttpRequest.prototype.send;
    const hookedOpen = function (method, url, ...rest) {
      this.__shareSpiderGEORequest = { method: String(method || 'GET').toUpperCase(), url: String(url || '') };
      return nativeOpen.call(this, method, url, ...rest);
    };
    hookedOpen.__shareSpiderGEOHook = true;
    const hookedSend = function (...args) {
      const request = this.__shareSpiderGEORequest;
      if (request) this.addEventListener('loadend', () => {
        try {
          const type = this.getResponseHeader('content-type') || '';
          if (!/event-stream/i.test(type) || typeof this.responseText !== 'string') return;
          const session = { endpoint: request.url, events: [], complete: true };
          this.responseText.split(/\r?\n\r?\n/).forEach(block => consumeBlock(session, block));
          state.sessions.push(session);
          if (state.sessions.length > 8) state.sessions.shift();
        } catch { /* A protected XHR response cannot be read. */ }
      }, { once: true });
      return nativeSend.apply(this, args);
    };
    try {
      window.XMLHttpRequest.prototype.open = hookedOpen;
      window.XMLHttpRequest.prototype.send = hookedSend;
    } catch { /* Keep fetch capture available if the prototype is locked. */ }
  }
}

async function createTransportCapture(page, engine) {
  const capture = { prepareRequests: [], payloads: [], postEndpoints: [] };
  const pendingReads = new Set();
  if (engine === 'ChatGPT') await page.addInitScript(installChatGPTSSEHook);
  const pushPayload = payload => {
    if (typeof payload !== 'string' || !payload.trim()) return;
    if (capture.payloads.length < 80) capture.payloads.push(payload.slice(0, 80_000));
  };
  const onRequest = request => {
    if (engine !== 'ChatGPT' || request.method() !== 'POST') return;
    let endpoint = '';
    try { endpoint = new URL(request.url()).pathname; } catch { endpoint = request.url(); }
    if (!capture.postEndpoints.includes(endpoint)) {
      capture.postEndpoints.push(endpoint);
      void log(`ChatGPT: POST ${endpoint}`);
    }
    // The endpoint differs between authenticated, guest and mobile-web
    // renderers. Its stable part is the conversation/prepare suffix.
    if (/\/conversation\/prepare(?:[/?]|$)/.test(endpoint)) {
      capture.prepareRequests.push(sanitizePrepareBody(request.postData() || ''));
      void log(`ChatGPT: received conversation/prepare POST #${capture.prepareRequests.length}; body saved locally in sanitised form.`);
    }
  };
  const onResponse = response => {
    if (engine !== 'ChatGPT') return;
    const url = response.url();
    // Guest mobile ChatGPT can omit `/backend-api` entirely, but its streamed
    // answer still belongs to a conversation route.
    if (!url.includes('/conversation')) return;
    // Playwright emits `response` when headers arrive. Keep the body read in a
    // tracked promise, otherwise parsing the visible page can race ahead of
    // an SSE/JSON transport body which carries Fan-Out and rewrite metadata.
    const read = response.text().then(pushPayload).catch(() => {}).finally(() => pendingReads.delete(read));
    pendingReads.add(read);
  };
  const onWebSocket = socket => {
    if (engine !== 'Yandex Alice') return;
    socket.on('framereceived', event => pushPayload(typeof event.payload === 'string' ? event.payload : ''));
  };
  page.on('request', onRequest); page.on('response', onResponse); page.on('websocket', onWebSocket);
  const harvestInjectedSSE = async () => {
    if (engine !== 'ChatGPT') return;
    await page.waitForFunction(() => {
      const sessions = window.__shareSpiderChatGPTSSEv1?.sessions || [];
      return sessions.length === 0 || sessions.at(-1)?.complete === true;
    }, { timeout: 8_000 }).catch(() => {});
    const sessions = await page.evaluate(() => (window.__shareSpiderChatGPTSSEv1?.sessions || []).map(session => ({
      endpoint: session.endpoint,
      events: session.events
    }))).catch(() => []);
    for (const session of sessions) {
      let endpoint = '';
      try { endpoint = new URL(session.endpoint).pathname; } catch { endpoint = session.endpoint || ''; }
      if (endpoint && !capture.postEndpoints.includes(endpoint)) capture.postEndpoints.push(endpoint);
      for (const event of session.events || []) pushPayload(JSON.stringify(event));
    }
    if (sessions.length) await log(`ChatGPT: captured ${sessions.reduce((total, session) => total + (session.events?.length || 0), 0)} SSE event(s) from page fetch.`);
  };
  return {
    capture,
    flush: async () => { await Promise.allSettled([...pendingReads]); await harvestInjectedSSE(); },
    dispose: () => { page.off('request', onRequest); page.off('response', onResponse); page.off('websocket', onWebSocket); }
  };
}

function hiddenMetrics(engine, capture, answerText, originalPrompt) {
  const queries = new Set(), rewrites = new Set(), maps = new Set(), models = new Set(), retrieved = new Set(), cited = new Set(), linked = new Set();
  const searchReferenceDomains = new Map();
  let transportAnswer = '';
  const seen = new Set();
  const visit = value => {
    if (!value || typeof value !== 'object' || seen.has(value)) return;
    seen.add(value);
    const fanOut = value.search_model_queries?.queries;
    if (Array.isArray(fanOut)) fanOut.filter(x => typeof x === 'string').forEach(x => queries.add(x));
    for (const key of ['rewritten_query', 'rewritten_queries', 'query_rewrite', 'query_rewrites']) {
      const source = value[key];
      const collect = item => {
        if (typeof item === 'string' && item.trim()) rewrites.add(item.trim());
        else if (Array.isArray(item)) item.forEach(collect);
        else if (item && typeof item === 'object') ['query', 'Query', 'text'].forEach(name => collect(item[name]));
      };
      collect(source);
    }
    const rephrases = parseLooseJSON(value.json_rephrase_items);
    if (Array.isArray(rephrases)) rephrases.map(x => x?.Query).filter(Boolean).forEach(x => queries.add(x));
    const map = value.map_search_model_queries;
    (Array.isArray(map) ? map : [map]).filter(x => typeof x === 'string').forEach(x => maps.add(x));
    if (value.model_slug) models.add(String(value.model_slug));
    if (value.resolved_model_slug) models.add(String(value.resolved_model_slug));
    const groups = value.search_result_groups;
    if (Array.isArray(groups)) for (const group of groups) for (const entry of group?.entries || []) if (entry?.url) retrieved.add(entry.url);
    const source = parseLooseJSON(value.json_source_data);
    if (Array.isArray(source)) for (const entry of source) {
      if (entry?.FullUrl) retrieved.add(entry.FullUrl);
      if (Number(entry?.UsedAsFootnoteCount || 0) > 0 && entry?.FullUrl) cited.add(hostOf(entry.FullUrl));
    }
    const ref = value?.ref_id;
    if (ref?.ref_type === 'search' && ref.turn_index !== undefined && ref.ref_index !== undefined && value?.url) {
      searchReferenceDomains.set(`turn${ref.turn_index}search${ref.ref_index}`, hostOf(value.url));
    }
    const message = value?.v?.message;
    if (message?.author?.role === 'assistant' && message?.channel === 'final') {
      transportAnswer += (message.content?.parts || []).filter(part => typeof part === 'string').join('');
    }
    if (Array.isArray(value?.v)) {
      for (const patch of value.v) {
        if (patch?.p === '/message/content/parts/0' && typeof patch.v === 'string') {
          transportAnswer = patch.o === 'append' ? transportAnswer + patch.v : patch.v;
        }
      }
    }
    const aliceSettings = value?.directive?.payload?.response?.alice_2_effective_settings?.effective_settings;
    if (aliceSettings?.preset) models.add(`preset:${aliceSettings.preset}`);
    if (aliceSettings?.mode) models.add(`mode:${aliceSettings.mode}`);
    for (const child of Object.values(value)) visit(child);
  };
  for (const raw of capture.payloads) {
    for (const line of raw.split(/\r?\n/)) {
      const candidate = line.startsWith('data: ') ? line.slice(6) : line;
      const parsed = parseLooseJSON(candidate); if (parsed) visit(parsed);
    }
  }
  const finalAnswer = `${transportAnswer}\n${String(answerText || '')}`;
  for (const match of finalAnswer.matchAll(/(?:<Link\b[^>]*\burl=["']|\]\(|https?:\/\/)(https?:\/\/[^\s<>")']+)/g)) {
    const domain = hostOf(match[1]); if (domain) linked.add(domain);
  }
  for (const match of finalAnswer.matchAll(/turn\d+search\d+/g)) {
    const domain = searchReferenceDomains.get(match[0]); if (domain) cited.add(domain);
  }
  const fanOut = [...queries];
  const normalize = value => String(value || '').trim().toLowerCase().replace(/\s+/g, ' ');
  const rewritten = [...rewrites][0] || fanOut[0] || '';
  const changed = rewritten && normalize(rewritten) !== normalize(originalPrompt);
  return {
    retrievedURLs: [...retrieved],
    retrievedDomains: [...new Set([...retrieved].map(hostOf).filter(Boolean))],
    linkedDomains: [...linked], citedDomains: [...cited].filter(Boolean),
    rewrittenQuery: !rewritten ? '' : changed ? `Да: ${rewritten}` : 'Нет',
    queryFanOut: fanOut, modelSlugs: [...models], mapSearchQueries: [...maps],
    prepareRequests: capture.prepareRequests
  };
}

async function parse(page, engine, query, chatResponse = null, capture = null) {
  const body = (await page.locator('body').innerText({ timeout: 5_000 }).catch(() => '')).replace(/\s+/g, ' ').trim();
  const captcha = isCaptchaText(body);
  // A timeout or an answer still streaming is not evidence. In particular,
  // ChatGPT may retain a previous conversation turn in the DOM, which used to
  // produce a false brand mention/link/position for the new prompt. Do not
  // inspect page text, links or rank in this state.
  const unusableChatResponse = isChatBot(engine) && chatResponse && (!chatResponse.complete || chatResponse.sent === false);
  if (unusableChatResponse) {
    const screenshotPath = await captureScreenshot(page, engine, query);
    const detail = chatResponse.sent === false
      ? 'The prompt could not be sent.'
      : chatResponse.answer
        ? 'The AI answer did not finish before the timeout.'
        : 'The AI answer did not appear before the timeout.';
    const metrics = (engine === 'ChatGPT' || engine === 'Yandex Alice')
      ? hiddenMetrics(engine, capture ?? { prepareRequests: [], payloads: [] }, '', query.phrase)
      : { retrievedURLs: [], retrievedDomains: [], linkedDomains: [], citedDomains: [], rewrittenQuery: '', queryFanOut: [], modelSlugs: [], mapSearchQueries: [], prepareRequests: [] };
    return {
      queryID: query.id,
      query: query.phrase,
      engine,
      requestURL: page.url(),
      brandMention: false,
      brandLink: false,
      positionInAnswer: null,
      rightSideSources: [],
      answerText: '',
      resultURLs: [],
      captchaDetected: captcha,
      authorizationStatus: await authorizationStatus(page, engine, body, captcha, false),
      proxyCountryCode: project.proxyCountryCode || 'DIRECT',
      screenshotPath,
      capturedAt: swiftReferenceDateSeconds(),
      error: `Ответ не получен: ${detail}`,
      hiddenMetrics: metrics
    };
  }
  const links = await page.locator('a[href]').evaluateAll(nodes => nodes.map(node => node.href).filter(Boolean).slice(0, 200)).catch(() => []);
  let answerText = chatResponse?.answer || body;
  let rightSideSources = [];
  if (engine === 'Google Search' || engine === 'Google AI Mode') {
    // Keep Google answer/organic content and the right-side source panel apart.
    answerText = await visibleText(page, '#search, main, [role="main"]') || body;
    const rhsText = await visibleText(page, '#rhs, [data-attrid], [aria-label*="Sources" i]');
    rightSideSources = rhsText ? rhsText.split(/\n| · /).map(x => x.trim()).filter(Boolean).slice(0, 40) : [];
  }
  // Preserve the DOM order of links belonging to the actual answer.  This
  // produces a useful one-based rank without treating browser navigation or
  // the Google right-side panel as part of the answer.
  const answerLinkSelector = (engine === 'Google Search' || engine === 'Google AI Mode')
    ? '#search a[href], main a[href], [role="main"] a[href]'
    : '[data-message-author-role="assistant"] a[href], [data-testid*="conversation-turn"] a[href], main a[href]';
  const answerLinks = await page.locator(answerLinkSelector)
    .evaluateAll(nodes => nodes.map(node => node.href).filter(Boolean))
    .catch(() => []);
  const rankedAnswerURLs = [...new Set(answerLinks.filter(url => /^https?:/i.test(url)))];
  const positionIndex = rankedAnswerURLs.findIndex(hostMatches);
  // Prefer an explicit numbered item from an AI answer (e.g. “2. Brand”).
  // Otherwise use the one-based order of the project link in the answer.
  const positionInAnswer = positionFromAnswerText(answerText) ?? (positionIndex >= 0 ? positionIndex + 1 : null);
  const brandNames = aliases();
  const mentioned = brandNames.some(name => answerText.toLowerCase().includes(name));
  const brandLink = links.some(hostMatches);
  const authStatus = await authorizationStatus(page, engine, body, captcha, isChatBot(engine) && answerText.length > 60);
  const screenshotPath = await captureScreenshot(page, engine, query);
  const error = captcha
    ? 'CAPTCHA or anti-bot page detected. Complete it in the visible Chrome window, then run this query again.'
    : authStatus === 'Sign-in required'
      ? 'Sign in to this service in the visible AI Search Chrome window, then run this query again.'
      : isChatBot(engine) && chatResponse?.sent === false
        ? 'The prompt field was not found. Sign in to this service, then run this query again.'
        : isChatBot(engine) && chatResponse && !chatResponse.complete
          ? (chatResponse.answer ? 'Response was still generating after 90 seconds; the captured text may be incomplete.' : 'No assistant response appeared within 90 seconds.')
          : '';
  const metrics = (engine === 'ChatGPT' || engine === 'Yandex Alice')
    ? hiddenMetrics(engine, capture ?? { prepareRequests: [], payloads: [] }, answerText, query.phrase)
    : { retrievedURLs: [], retrievedDomains: [], linkedDomains: [], citedDomains: [], rewrittenQuery: '', queryFanOut: [], modelSlugs: [], mapSearchQueries: [], prepareRequests: [] };
  if (engine === 'ChatGPT') {
    const fanOut = metrics.queryFanOut.length ? metrics.queryFanOut.join(' | ') : 'none';
    const rewrite = metrics.rewrittenQuery || 'none';
    const endpoints = capture?.postEndpoints?.length ? capture.postEndpoints.join(' | ') : 'none';
    await log(`ChatGPT: hidden data — endpoints: ${endpoints}; prepare POST: ${metrics.prepareRequests.length}; Fan-Out: ${metrics.queryFanOut.length} (${fanOut}); Rewrite: ${rewrite}.`);
    for (const phrase of metrics.queryFanOut) await log(`ChatGPT: Fan-Out phrase — ${phrase}`);
    if (metrics.rewrittenQuery.startsWith('Да: ')) await log(`ChatGPT: rewritten query — ${metrics.rewrittenQuery.slice(4)}`);
  }
  return {
    queryID: query.id,
    query: query.phrase,
    engine,
    requestURL: page.url(),
    brandMention: mentioned,
    brandLink,
    positionInAnswer,
    rightSideSources,
    answerText: answerText.slice(0, 30_000),
    resultURLs: [...new Set(links.filter(url => /^https?:/i.test(url)))].slice(0, 100),
    captchaDetected: captcha,
    authorizationStatus: authStatus,
    proxyCountryCode: project.proxyCountryCode || 'DIRECT',
    screenshotPath,
    capturedAt: swiftReferenceDateSeconds(),
    error,
    hiddenMetrics: metrics
  };
}

function isGoogleEngine(engine) {
  return engine === 'Google Search' || engine === 'Google AI Mode';
}

async function cdpEndpoint() {
  // The orchestration Node process runs with --jitless to avoid V8 CodeRange
  // allocation failures on memory-constrained Macs. Node's `fetch` (undici)
  // lazily uses WebAssembly and therefore fails in that mode even while Chrome
  // is already listening. `node:http` keeps the CDP probe local, tiny and free
  // of WebAssembly/JIT dependencies.
  return await new Promise((resolve, reject) => {
    const request = http.get({ hostname: '127.0.0.1', port: chromeCDPPort, path: '/json/version', timeout: 2_000 }, response => {
      let body = '';
      response.setEncoding('utf8');
      response.on('data', chunk => { body += chunk; });
      response.on('end', () => {
        if ((response.statusCode ?? 0) < 200 || (response.statusCode ?? 0) >= 300) {
          reject(new Error(`Chrome CDP returned HTTP ${response.statusCode ?? 0}.`)); return;
        }
        try {
          const version = JSON.parse(body);
          if (!version.webSocketDebuggerUrl) throw new Error('ShareSpider AI Chrome did not expose a CDP endpoint.');
          resolve(version.webSocketDebuggerUrl);
        } catch (error) { reject(error); }
      });
    });
    request.on('timeout', () => request.destroy(new Error('Chrome CDP request timed out.')));
    request.on('error', reject);
  });
}

async function clearStaleChromeProfileLock(profileRoot) {
  const lock = path.join(profileRoot, 'SingletonLock');
  if (!await entryExists(lock)) return false;
  // Chromium stores the owner PID at the tail of the SingletonLock symlink.
  // Only remove it if that PID is no longer alive.  This avoids damaging a
  // profile that is genuinely open in another Chrome instance.
  let ownerPID = null;
  try {
    const target = await readlink(lock);
    const match = target.match(/-(\d+)$/);
    ownerPID = match ? Number(match[1]) : null;
  } catch { /* non-symlink locks are treated as live and left untouched */ }
  if (ownerPID) {
    try { process.kill(ownerPID, 0); return false; }
    catch (error) { if (error?.code !== 'ESRCH') return false; }
  } else {
    return false;
  }
  await Promise.all(['SingletonLock', 'SingletonCookie', 'SingletonSocket'].map(item =>
    rm(path.join(profileRoot, item), { force: true }).catch(() => {})
  ));
  await log('Removed stale Chrome profile lock left by a closed browser.');
  return true;
}

async function startGoogleCDPChrome() {
  try { return await cdpEndpoint(); } catch { /* start the dedicated browser below */ }
  if (await entryExists(path.join(aiChromeRoot, 'SingletonLock'))) {
    const staleLockRemoved = await clearStaleChromeProfileLock(aiChromeRoot);
    if (!staleLockRemoved) {
      throw new Error('The dedicated ShareSpider AI Chrome profile is already open but does not expose CDP. Close that Chrome window completely, then run Start AI again.');
    }
  }
  const dedicatedProfile = path.join(aiChromeRoot, profileDirectory);
  if (!await pathExists(dedicatedProfile)) {
    await mkdir(aiChromeRoot, { recursive: true });
    await log('Creating a clean ShareSpider AI Chrome Profile. Sign in to the required AI services in the visible Chrome window once.');
  }
  const executable = process.env.SHARESPIDER_CHROME_EXECUTABLE || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  if (!await pathExists(executable)) throw new Error('Google Chrome was not found.');
  const args = [
    `--remote-debugging-port=${chromeCDPPort}`,
    `--user-data-dir=${aiChromeRoot}`,
    `--profile-directory=${profileDirectory}`,
    '--new-window', '--no-first-run', '--no-default-browser-check'
  ];
  if (proxy?.server) args.push(`--proxy-server=${proxy.server}`);
  // This is a regular visible Chrome process. It is not started by
  // Playwright and deliberately does not receive --enable-automation.
  await log('Starting the ShareSpider AI Chrome window and waiting for its automation connection (this can take up to 60 seconds after a Chrome update).');
  const chrome = spawn(executable, args, { detached: true, stdio: 'ignore' });
  chrome.unref();
  const attempts = chromeCDPStartupTimeoutMilliseconds / 500;
  for (let attempt = 0; attempt < attempts; attempt += 1) {
    try { return await cdpEndpoint(); }
    catch {
      if (attempt > 0 && attempt % 20 === 0) {
        await log(`Chrome is still starting; waiting for the CDP connection (${Math.round(attempt / 2)} seconds).`);
      }
      await new Promise(resolve => setTimeout(resolve, 500));
    }
  }
  throw new Error('The ShareSpider AI Chrome window opened, but its automation connection was not ready within 60 seconds. The window was left open. Quit Google Chrome completely with ⌘Q, wait a few seconds, then run Start AI again.');
}

async function connectGoogleCDP() {
  const endpoint = await startGoogleCDPChrome();
  try {
    return await chromium.connectOverCDP(endpoint, { timeout: 30_000 });
  } catch (error) {
    throw new Error(`ShareSpider reached Chrome, but could not connect to it yet: ${error?.message ?? error}. Chrome was not restarted; wait a few seconds and run Start AI again. If it repeats, quit Google Chrome completely with ⌘Q first.`);
  }
}

async function enableCDPProxyAuthentication(page) {
  if (!proxy) return null;
  const session = await page.context().newCDPSession(page);
  await session.send('Fetch.enable', { handleAuthRequests: true });
  // Fetch.enable also pauses ordinary requests in some Chrome versions. They
  // are not part of proxy authentication and must be released immediately;
  // otherwise the visible Google tab appears to load forever.
  session.on('Fetch.requestPaused', async event => {
    await session.send('Fetch.continueRequest', { requestId: event.requestId }).catch(() => {});
  });
  session.on('Fetch.authRequired', async event => {
    const response = event.authChallenge?.source === 'Proxy'
      ? { response: 'ProvideCredentials', username: proxy.username, password: proxy.password }
      : { response: 'Default' };
    await session.send('Fetch.continueWithAuth', { requestId: event.requestId, authChallengeResponse: response }).catch(() => {});
  });
  return session;
}

// The selected proxy country is an instruction to the gateway, not evidence
// that Chrome actually reached the requested country. Resolve the egress IP
// through the very same CDP page and proxy-authentication session that will
// open ChatGPT. We deliberately do this only for a configured proxy: a direct
// run must not persist the operator's home/public IP in a local AI log.
async function logProxyEgress(page) {
  if (!proxy?.server) return;
  try {
    const response = await page.goto('https://ipinfo.io/json', { waitUntil: 'domcontentloaded', timeout: 20_000 });
    const details = response ? await response.json().catch(() => null) : null;
    const ip = typeof details?.ip === 'string' ? details.ip.trim() : '';
    const country = typeof details?.country === 'string' ? details.country.trim().toUpperCase() : '';
    if (ip) {
      await log(`Proxy egress verified for this Chrome run: ${ip}${country ? ` (${country})` : ''}.`);
    } else {
      await log('Proxy is configured, but Chrome egress IP could not be determined.');
    }
  } catch (error) {
    await log(`Proxy is configured, but Chrome egress IP could not be determined: ${String(error?.message ?? error).slice(0, 220)}`);
  }
}

const viewport = project.device === 'Mobile'
  ? { viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true }
  : { viewport: { width: 1440, height: 1000 } };
const selectedEngines = project.engines ?? [];
const needsCDPBrowser = selectedEngines.length > 0;
let page;
let googleBrowser;
let googleProxySession;
const results = [];
let topError = '';

try {
  // Keep the initial browser connection in the same error boundary as query
  // processing. A cold Chrome start must become a readable report error, not
  // an uncaught Node stack trace in the macOS interface.
  if (needsCDPBrowser) {
    await log('Opening the dedicated ShareSpider AI Chrome profile and connecting via CDP.');
    googleBrowser = await connectGoogleCDP();
    const googleContext = googleBrowser.contexts()[0] ?? await googleBrowser.newContext();
    page = await googleContext.newPage();
    await page.setViewportSize(viewport.viewport).catch(() => {});
    googleProxySession = await enableCDPProxyAuthentication(page);
    await logProxyEgress(page);
    await log('Connected to the dedicated ShareSpider AI Chrome profile; saved service sessions are available.');
  }
  // Deliberately rotate systems for every prompt: AI-1 → AI-2 → …, then the
  // next prompt. This avoids a suspicious long burst against one service.
  for (const query of queries) {
    for (const engine of selectedEngines) {
      const target = destination(engine, query.phrase);
      const activePage = page;
      const transport = await createTransportCapture(activePage, engine);
      try {
        await log(`${engine}: opening query “${query.phrase}”.`);
        await navigateWithRetry(activePage, target.toString(), engine);
        await activePage.waitForTimeout(1_500);
        await log(`${engine}: page loaded.`);
        const captchaCleared = await waitForManualCaptchaResolution(activePage);
        if (!captchaCleared) throw new Error('CAPTCHA was not completed within 10 minutes.');
        let chatResponse = null;
        if (isChatBot(engine)) {
          const sent = await sendPrompt(activePage, query.phrase, engine);
          await log(sent.sent ? `${engine}: prompt sent via ${sent.method ?? 'the composer'}.` : sent.signInRequired ? `${engine}: sign-in is required in the ShareSpider AI Chrome profile.` : `${engine}: the prompt was left in the composer; Send could not be confirmed.`);
          chatResponse = sent.sent ? { ...sent, ...(await waitForChatAnswer(activePage, sent.baseline, query.phrase)) } : sent;
        } else {
          const resultsReady = await waitForSearchResults(activePage, engine);
          if (!resultsReady) throw new Error(`${engine}: search results did not appear within 90 seconds after CAPTCHA/navigation. The browser was kept open while waiting.`);
        }
        await transport.flush();
        const parsed = await parse(activePage, engine, query, chatResponse, transport.capture);
        results.push(parsed);
        await log(`${engine}: result, links and screenshot saved.`, parsed);
      } catch (error) {
        const body = await activePage?.locator('body').innerText({ timeout: 2_000 }).catch(() => '') ?? '';
        const captcha = isCaptchaText(body);
        const readableError = readableNetworkError(error, engine);
        const failed = { queryID: query.id, query: query.phrase, engine, requestURL: target.toString(), brandMention: false, brandLink: false, positionInAnswer: null, rightSideSources: [], answerText: '', resultURLs: [], captchaDetected: captcha, authorizationStatus: activePage ? await authorizationStatus(activePage, engine, body, captcha) : 'Unknown', proxyCountryCode: project.proxyCountryCode || 'DIRECT', screenshotPath: activePage ? await captureScreenshot(activePage, engine, query) : '', capturedAt: swiftReferenceDateSeconds(), error: readableError, hiddenMetrics: (engine === 'ChatGPT' || engine === 'Yandex Alice') ? hiddenMetrics(engine, transport.capture, '', query.phrase) : { retrievedURLs: [], retrievedDomains: [], linkedDomains: [], citedDomains: [], rewrittenQuery: '', queryFanOut: [], modelSlugs: [], mapSearchQueries: [], prepareRequests: [] } };
        results.push(failed);
        await log(`${engine}: error — ${readableError}`, failed);
      } finally {
        transport.dispose();
      }
    }
  }
} catch (error) { topError = String(error?.message ?? error); }
finally {
  await googleProxySession?.detach().catch(() => {});
  // CDP close disconnects the helper; the visible Chrome remains open for the
  // user and retains its real profile/session.
  await googleBrowser?.close().catch(() => {});
}
await writeFile(outputPath, JSON.stringify({ results, error: topError }));

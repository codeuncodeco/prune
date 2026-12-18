// Regenerates the website's derived files from the pages themselves:
//   site/img/meadow*.png     still meadows shown before JS runs (and without it)
//   site/og/<page>.png       1200×630 share images, via headless Chrome
//   site/sitemap.xml         for search engines
//   site/sitemap/index.html  the list of pages for people, between the pages:start/end markers
//   site/_headers            security headers, with hashes of every inline script
// Usage: node scripts/site/build.mjs [--no-cards]
import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import zlib from 'node:zlib';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../..');
const site = path.join(root, 'site');
const origin = 'https://prune.codeuncode.com';

// The text on each page's share card. Each page's og:image:alt must contain the same words.
const cards = {
  '/': { slug: 'home', title: 'Make images smaller on your Mac, privately.', sub: 'Free and open source' },
  '/privacy/': { slug: 'privacy', title: 'Privacy', sub: 'Prune and this website' },
  '/sitemap/': { slug: 'sitemap', title: 'Sitemap', sub: 'Every page on prune.codeuncode.com' }
};

// --- The meadow, through the same script the page uses ---------------------------------

const sandbox = { window: {}, Math, Uint8ClampedArray, ImageData: class { constructor(d, w, h) { Object.assign(this, { data: d, width: w, height: h }); } } };
vm.runInNewContext(fs.readFileSync(path.join(site, 'js/meadow.js'), 'utf8'), sandbox);
function meadowPixels(width, height, state) {
  let out;
  sandbox.window.PruneMeadow.draw({ putImageData: (image) => { out = image.data; } }, width, height, state);
  return out;
}

function png(width, height, rgba) {
  const crcTable = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
  const crc = (buf) => { let c = 0xFFFFFFFF; for (const b of buf) c = crcTable[(c ^ b) & 255] ^ (c >>> 8); return (c ^ 0xFFFFFFFF) >>> 0; };
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
    const sum = Buffer.alloc(4); sum.writeUInt32BE(crc(body));
    return Buffer.concat([len, body, sum]);
  };
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0); header.writeUInt32BE(height, 4);
  header[8] = 8; header[9] = 2; // 8-bit RGB
  const raw = Buffer.alloc((width * 3 + 1) * height);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const i = (y * width + x) * 4, o = y * (width * 3 + 1) + 1 + x * 3;
      raw[o] = rgba[i]; raw[o + 1] = rgba[i + 1]; raw[o + 2] = rgba[i + 2];
    }
  }
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', header), chunk('IDAT', zlib.deflateSync(raw, { level: 9 })), chunk('IEND', Buffer.alloc(0))]);
}

// Same state as the first frame js/app.js draws, at the sizes the page usually shows:
// the hero on a laptop-width screen and on a phone, and the grass strip under Download.
const firstFrame = { time: 0, growth: 0.45, hover: 0, bloom: 5 };
for (const [name, w, h] of [['meadow-wide', 256, 203], ['meadow-narrow', 130, 94], ['meadow-strip', 426, 60]]) {
  fs.writeFileSync(path.join(site, `img/${name}.png`), png(w, h, meadowPixels(w, h, firstFrame)));
  console.log(`img/${name}.png`);
}

// --- Page inventory ----------------------------------------------------------------------

function htmlFiles(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) return htmlFiles(full);
    return entry.name === 'index.html' ? [full] : [];
  });
}
const text = (html) => html.replace(/<[^>]+>/g, '').replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/\s+/g, ' ').trim();
const attr = (html, re) => (html.match(re) || [])[1];

const pages = htmlFiles(site).map((file) => {
  const html = fs.readFileSync(file, 'utf8');
  const route = '/' + path.relative(site, path.dirname(file)).split(path.sep).filter(Boolean).map((p) => p + '/').join('');
  return {
    file, route, html,
    title: text(attr(html, /<title>([\s\S]*?)<\/title>/)),
    description: attr(html, /<meta name="description" content="([^"]*)"/),
    canonical: attr(html, /<link rel="canonical" href="([^"]*)"/),
    noindex: /<meta name="robots" content="[^"]*noindex/.test(html)
  };
}).filter((p) => !p.noindex && p.canonical)
  .sort((a, b) => (a.route === '/' ? -1 : b.route === '/' ? 1 : a.route.localeCompare(b.route)));

for (const p of pages) {
  if (p.canonical !== origin + p.route) throw new Error(`${p.route}: canonical is ${p.canonical}`);
  const og = attr(p.html, /<meta property="og:url" content="([^"]*)"/);
  if (og && og !== p.canonical) throw new Error(`${p.route}: og:url ${og} differs from canonical`);
}

// Last real change to a page, from git. Left out when unknown: never the build date.
function lastChanged(file) {
  try {
    const day = execFileSync('git', ['log', '-1', '--format=%cs', '--', file], { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    return /^\d{4}-\d{2}-\d{2}$/.test(day) ? day : null;
  } catch { return null; }
}

const xml = ['<?xml version="1.0" encoding="UTF-8"?>', '<?xml-stylesheet type="text/css" href="/sitemap.css"?>', '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'];
for (const p of pages) {
  const day = lastChanged(p.file);
  xml.push('  <url>', `    <loc>${p.canonical}</loc>`, ...(day ? [`    <lastmod>${day}</lastmod>`] : []), '  </url>');
}
xml.push('</urlset>', '');
fs.writeFileSync(path.join(site, 'sitemap.xml'), xml.join('\n'));
console.log(`sitemap.xml (${pages.length} pages)`);

// The sitemap page: each page with its description; the home page's sections under it.
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const unesc = (s) => s.replace(/&quot;/g, '"').replace(/&gt;/g, '>').replace(/&lt;/g, '<').replace(/&amp;/g, '&');
const items = pages.map((p) => {
  const name = p.route === '/' ? 'Home' : p.title.split(' · ')[0];
  let item = `        <li>\n          <a class="link font-semibold" href="${p.route}">${esc(name)}</a>\n          <p class="!mt-1">${esc(unesc(p.description))}</p>`;
  if (p.route === '/') {
    const sections = [...p.html.matchAll(/<section id="([^"]+)"[^>]*>\s*<h2[^>]*>([\s\S]*?)<\/h2>/g)];
    item += '\n          <ul class="!mt-2">\n' + sections.map(([, id, h]) => `            <li><a class="link" href="/#${id}">${esc(text(h))}</a></li>`).join('\n') + '\n          </ul>';
  }
  return item + '\n        </li>';
});
const sitemapFile = path.join(site, 'sitemap/index.html');
const sitemapHtml = fs.readFileSync(sitemapFile, 'utf8').replace(/<!-- pages:start -->[\s\S]*<!-- pages:end -->/,
  `<!-- pages:start -->\n      <ul class="!pl-0 !list-none space-y-6">\n${items.join('\n')}\n      </ul>\n      <!-- pages:end -->`);
fs.writeFileSync(sitemapFile, sitemapHtml);
console.log('sitemap/index.html');

// --- Share cards -------------------------------------------------------------------------

const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
if (!process.argv.includes('--no-cards')) {
  if (!fs.existsSync(chrome)) throw new Error('Share cards need Google Chrome; pass --no-cards to skip them.');
  fs.mkdirSync(path.join(site, 'og'), { recursive: true });
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'prune-card-'));
  for (const p of pages) {
    const card = cards[p.route];
    if (!card) throw new Error(`${p.route}: no share card text in build.mjs`);
    const alt = attr(p.html, /<meta property="og:image:alt" content="([^"]*)"/) || '';
    if (!alt.includes(card.title.replace(/\.$/, '')) || !alt.includes(card.sub)) throw new Error(`${p.route}: og:image:alt doesn't mention the card's text`);
    const out = path.join(site, 'og', card.slug + '.png');
    const url = 'file://' + path.join(root, 'scripts/site/card.html') + '?' + new URLSearchParams({ title: card.title, sub: card.sub });
    execFileSync(chrome, ['--headless=new', '--disable-gpu', '--hide-scrollbars', '--force-device-scale-factor=1', '--allow-file-access-from-files',
      `--user-data-dir=${profile}`, '--window-size=1200,630', '--virtual-time-budget=3000', `--screenshot=${out}`, url], { stdio: 'ignore' });
    console.log(`og/${card.slug}.png`);
  }
  fs.rmSync(profile, { recursive: true, force: true });
}

// --- Headers -----------------------------------------------------------------------------

const hashes = new Set();
for (const file of [...htmlFiles(site), path.join(site, '404.html')]) {
  const html = fs.readFileSync(file, 'utf8');
  for (const [, attrs, body] of html.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/g)) {
    if (/\bsrc=/.test(attrs) || /application\/ld\+json/.test(attrs)) continue;
    hashes.add(`'sha256-${crypto.createHash('sha256').update(body).digest('base64')}'`);
  }
}
const csp = [
  "default-src 'none'",
  `script-src 'self' https://cdn.tailwindcss.com https://cdn.jsdelivr.net ${[...hashes].join(' ')}`,
  "style-src 'self' 'unsafe-inline'", // the Tailwind Play CDN writes a <style> element at runtime
  "img-src 'self' data:",
  "media-src 'self'",
  "manifest-src 'self'",
  "base-uri 'none'",
  "form-action 'none'",
  "frame-ancestors 'none'",
  'upgrade-insecure-requests'
].join('; ');
fs.writeFileSync(path.join(site, '_headers'), `# Cloudflare Pages (and Netlify) read this file. Written by scripts/site/build.mjs: edit it there.
/*
  Content-Security-Policy: ${csp}
  X-Content-Type-Options: nosniff
  Referrer-Policy: strict-origin-when-cross-origin
  Permissions-Policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()
  X-Frame-Options: DENY
  Cross-Origin-Opener-Policy: same-origin

/sitemap.xml
  Content-Type: application/xml; charset=utf-8

/img/*
  Cache-Control: public, max-age=604800

/icons/*
  Cache-Control: public, max-age=604800

/og/*
  Cache-Control: public, max-age=86400

/media/*
  Cache-Control: public, max-age=604800
`);
console.log(`_headers (${hashes.size} inline script hash${hashes.size === 1 ? '' : 'es'})`);

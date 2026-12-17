// Writes eight sample "photos" for demo recordings: meadow scenes from site/js/meadow.js,
// scaled up with film grain so they compress like real photos. Usage: node samples.mjs <folder>
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';

const out = process.argv[2];
if (!out) throw new Error('usage: node samples.mjs <folder>');
fs.mkdirSync(out, { recursive: true });
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../..');
const sandbox = { window: {}, Math, Uint8ClampedArray, ImageData: class { constructor(d) { this.data = d; } } };
vm.runInNewContext(fs.readFileSync(path.join(root, 'site/js/meadow.js'), 'utf8'), sandbox);

const scenes = [['dawn-pool', 0.4, 0.5, 6], ['fern-hollow', 2.1, 0.9, 14], ['pollen-drift', 5.3, 0.2, 3], ['late-sun', 8.8, 0.7, 10],
  ['overgrown', 11.2, 1, 22], ['quiet-corner', 14.6, 0.35, 7], ['blossom-path', 19.9, 0.6, 12], ['dusk-glow', 23.3, 0.8, 17]];
let seed = 7;
const grain = () => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return (seed / 0x7fffffff - 0.5) * 18; };

for (const [name, time, growth, bloom] of scenes) {
  const W = 480, H = 320, S = 6, w = W * S, h = H * S, row = w * 3;
  let px;
  sandbox.window.PruneMeadow.draw({ putImageData: (i) => { px = i.data; } }, W, H, { time, growth, hover: 0, bloom });
  const bmp = Buffer.alloc(54 + row * h);
  bmp.write('BM'); bmp.writeUInt32LE(54 + row * h, 2); bmp.writeUInt32LE(54, 10); bmp.writeUInt32LE(40, 14);
  bmp.writeInt32LE(w, 18); bmp.writeInt32LE(h, 22); bmp.writeUInt16LE(1, 26); bmp.writeUInt16LE(24, 28); bmp.writeUInt32LE(row * h, 34);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (Math.floor(y / S) * W + Math.floor(x / S)) * 4, o = 54 + (h - 1 - y) * row + x * 3, g = grain();
      for (let c = 0; c < 3; c++) bmp[o + c] = Math.max(0, Math.min(255, px[i + 2 - c] + g));
    }
  }
  const tmp = path.join(out, name + '.bmp');
  fs.writeFileSync(tmp, bmp);
  const png = name === 'late-sun';
  execFileSync('sips', ['-s', 'format', png ? 'png' : 'jpeg', ...(png ? [] : ['-s', 'formatOptions', '95']), tmp, '--out', path.join(out, name + (png ? '.png' : '.jpg'))], { stdio: 'ignore' });
  fs.rmSync(tmp);
}
console.log(`8 samples in ${out}`);

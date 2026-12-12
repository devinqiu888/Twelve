// Each pair is light, dark, in sRGB. Native resource qualifiers follow system appearance.
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const shared = JSON.parse(readFileSync(resolve(root, 'Docs/Design/album-colors.json')));
const entries = Object.entries(shared);
const check = process.argv.includes('--check');
function output(path, data) {
  const file = resolve(root, path);
  if (check) {
    if (readFileSync(file, 'utf8') !== data) throw Error('Theme resource out of date: ' + path);
  } else {
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, data);
  }
}
function json(path, value) { output(path, JSON.stringify(value, null, 2) + '\n'); }
for (const [name, pair] of entries) {
  if (pair.length !== 2 || pair.some(hex => !/^#[A-F0-9]{6}$/.test(hex))) throw Error('Invalid color: ' + name);
}
for (const [name, pair] of entries) {
  const colors = pair.map((hex, i) => ({
    idiom: 'universal',
    ...(i === 1 ? { appearances: [{ appearance: 'luminosity', value: 'dark' }] } : {}),
    color: { 'color-space': 'srgb', components: {
      red: '0x' + hex.slice(1, 3), green: '0x' + hex.slice(3, 5), blue: '0x' + hex.slice(5), alpha: '1.000'
    } }
  }));
  json('Client/iOS/App/Assets.xcassets/album_' + name + '.colorset/Contents.json',
    { colors, info: { author: 'xcode', version: 1 } });
}
for (const i of [0, 1]) {
  const xml = entries.map(([name, pair]) => '    <color name="album_' + name + '">' + pair[i] + '</color>');
  output('Client/Android/Launcher/src/main/res/' + ['values', 'values-night'][i] + '/album_colors.xml',
    ['<?xml version="1.0" encoding="utf-8"?>', '<resources>', ...xml, '</resources>', ''].join('\n'));
  json('Client/Harmony/entry/src/main/resources/' + ['base', 'dark'][i] + '/element/color.json',
    { color: entries.map(([name, pair]) => ({ name, value: pair[i] })) });
}

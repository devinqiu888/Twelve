import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const resources=new URL('../Client/Harmony/entry/src/main/resources/',import.meta.url);
test('native color resources match their platform palettes', () => {
  execFileSync(process.execPath, [fileURLToPath(new URL('../Scripts/native-theme.mjs', import.meta.url)), '--check']);
});
function luminance(hex) {
  const rgb=hex.slice(1).match(/../g).map(pair=>parseInt(pair,16)/255)
    .map(c=>c<=0.04045?c/12.92:((c+0.055)/1.055)**2.4);
  return rgb[0]*0.2126+rgb[1]*0.7152+rgb[2]*0.0722;
}
function checkContrast(colors) {
  const pairs = ['welcome','paper','panel','surface_low','surface_high'].flatMap(bg =>
    ['ink','muted','accent','error'].map(fg => [bg,fg]));
  pairs.push(['accent','on_accent'], ['tonal','on_tonal'], ['error','on_error'],
    ['error_panel','error'], ['panel','download'], ['tonal','download']);
  for (const [bg,fg] of pairs) {
    const a = luminance(colors[bg]), b = luminance(colors[fg]);
    assert((Math.max(a,b)+0.05)/(Math.min(a,b)+0.05)>=4.5,fg+' on '+bg);
  }
}

for (const [index, theme] of ['base','dark'].entries()) {
  test('shared text stays legible in '+theme, () => {
    const {color} = JSON.parse(readFileSync(new URL(theme+'/element/color.json',resources)));
    checkContrast(Object.fromEntries(color.map(({name,value}) => [name,value])));
  });

  test('Android scan button stays legible in '+theme, () => {
    const dir = ['values', 'values-night'][index];
    const file = new URL('../Client/Android/Launcher/src/main/res/'+dir+'/album_expressive_colors.xml', import.meta.url);
    const colors = Object.fromEntries([...readFileSync(file, 'utf8').matchAll(/<color name="album_(\w+)">(#[0-9A-F]+)<\/color>/g)]
      .map(([, role, hex]) => [role, luminance(hex)]));
    const a = colors.secondary_container, b = colors.on_secondary_container;
    assert((Math.max(a,b)+0.05)/(Math.min(a,b)+0.05)>=4.5);
  });
}

import assert from 'node:assert/strict';
import { readFileSync, readdirSync, realpathSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const client = fileURLToPath(new URL('../Client/', import.meta.url));
function files(root, folder = root) {
  return readdirSync(folder, { withFileTypes: true }).flatMap(entry => {
    if (['.gradle', '.hvigor', '.idea', '.kotlin', 'build', 'oh_modules'].includes(entry.name)) return [];
    const path = join(folder, entry.name);
    return entry.isDirectory() ? files(root, path) : [relative(root, path)];
  });
}
const platforms = [['Android', '.kt'], ['Harmony', '.ets']];
const ios = join(client, 'iOS/App');
const read = path => readFileSync(join(client, path), 'utf8');

test('all native business sources have the same relative path as their iPhone implementation', () => {
  const implementations = platforms.map(([platform, ext]) => {
    const project = join(client, platform);
    const app = realpathSync(join(project, 'App'));
    const list = files(app).filter(p => p.endsWith(ext)).map(p => p.slice(0, -ext.length)).sort();
    assert(list.includes('TwelveApp') && list.includes('Media/MediaDetailView'));
    for (const path of list) assert(readFileSync(join(ios, path + '.swift')).length > 0, path);
    for (const other of files(project).filter(p => p.endsWith(ext))) {
      assert(realpathSync(join(project, other)).startsWith(app + '/'), 'Unmapped source: ' + other);
    }
    return list;
  });
  const androidOnly = ["Albums/Administration/AlbumDestructiveAction", "Albums/BatchSave/AlbumBatchSave", "CloudStorage/AlbumDeviceIdentity", "CloudStorage/AlbumEventSocket", "Invitations/InviteCodeField", "Media/LivePhoto/LivePhotoPressView", "Media/LivePhoto/NativeLivePhoto", "Servers/AlbumConnectionScanner", "Servers/OfficialSignInButtons"];
  const harmonyOnly = ["Media/MediaFiles", "Samples/TwelveSample", "Servers/NASPasswordView", "Servers/OfficialAppAttest"];
  assert.deepEqual(implementations[0].filter(path => !implementations[1].includes(path)), androidOnly);
  assert.deepEqual(implementations[1].filter(path => !implementations[0].includes(path)), harmonyOnly);
  for (const paths of implementations) assert(paths.includes("Servers/DeviceAdmissionView"));
});

test('Harmony postcards match iPhone originals; Android ships no sample media', () => {
  const originals = files(ios).filter(p => /^Samples\/.*\.(jpg|mp4)$/.test(p)).sort();
  assert.equal(originals.length, 4);
  for (const path of originals) {
    const original = readFileSync(join(ios, path));
    assert.deepEqual(readFileSync(join(client, 'Harmony/App', path)), original);
  }
  const android = files(join(client, 'Android'));
  assert(!android.some(p => /\.(jpg|mp4)$/i.test(p) && /(?:harbor|sunset|ridge)/.test(p)), 'Bundled sample media on Android');
});

test('registered native launch paths resolve to the mirrored source tree', () => {
  assert.match(read('Android/Launcher/src/main/AndroidManifest.xml'), /android:name="\.TwelveApp"/);
  const mod = JSON.parse(read('Harmony/entry/src/main/module.json5')).module;
  const main = mod.abilities.find(ability => ability.name === mod.mainElement);
  assert(main?.skills.some(skill => skill.entities.includes('entity.system.home')));
  const root = 'Harmony/entry/src/main/';
  const src = read(root + main.srcEntry);
  for (const page of JSON.parse(read(root + 'resources/base/profile/main_pages.json')).src) {
    assert(src.includes("loadContent('" + page + "')"));
    assert(read(root + 'ets/' + page + '.ets').includes('@Entry'));
  }
});

test('all native launchers bundle matching default, classic and holiday icons', () => {
  const asset = name => readFileSync(join(ios, 'Assets.xcassets', name+'.appiconset', 'Twelve.png'));
  const cat = asset('AppIcon'), classic = asset('Classic');
  assert(!cat.equals(classic));
  const harmony = JSON.parse(read('Harmony/AppScope/app.json5')).app;
  const harmonyImage = resource => readFileSync(join(client, 'Harmony/AppScope/resources/base/media',
    resource.replace(/^\$media:/, '')+'.png'));
  assert.deepEqual(harmonyImage(harmony.icon), cat);
  assert.deepEqual(harmonyImage(harmony.alternateIcons.find(icon => icon.name === 'classic').icon), classic);

  const holidays = ['newyear', 'springfestival', 'valentine', 'qingming', 'labourday', 'dragonboat', 'qixi', 'nationalday', 'wintersolstice', 'christmas', 'birthday', 'redbull'];
  const holidayAliases = holidays.map(id => {
    const bytes = asset(id);
    assert.deepEqual(harmonyImage(harmony.alternateIcons.find(icon => icon.name === id).icon), bytes);
    return [id[0].toUpperCase()+id.slice(1)+'Launcher', 'false', 'twelve_'+id, bytes];
  });
  const manifest = read('Android/Launcher/src/main/AndroidManifest.xml');
  for (const [name, enabled, resource, bytes] of [
    ['CatLauncher', 'true', 'twelve_icon', cat], ['ClassicLauncher', 'false', 'twelve_classic', classic], ...holidayAliases
  ]) {
    const alias = manifest.match(new RegExp('<activity-alias[^>]*android:name="\\.'+name+'"[^>]*>[\\s\\S]*?</activity-alias>'))?.[0];
    assert(alias?.includes('android:enabled="'+enabled+'"') && alias.includes('android.intent.category.LAUNCHER'));
    assert(alias.includes('android:icon="@drawable/'+resource+'"'));
    assert.deepEqual(readFileSync(join(client, 'Android/Launcher/src/main/res/drawable-nodpi', resource+'.png')), bytes);
  }
});

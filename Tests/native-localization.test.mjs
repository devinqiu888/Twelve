import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import test from 'node:test';

const clients = new URL('../Client/', import.meta.url);
const read = path => readFileSync(new URL(path, clients), 'utf8');
const swiftStrings = path => new Map(read(path).trimEnd().split('\n').map(line => {
    const [, key, value] = line.match(/^("(?:\\.|[^"\\])*") = ("(?:\\.|[^"\\])*");$/);
    return [JSON.parse(key), JSON.parse(value)];
}));
function androidStrings(directory) {
    const result = new Map();
    for (const name of readdirSync(new URL(directory, clients)).filter(file => file.endsWith('.xml'))) {
        for (const [,key,value] of read(directory + name).matchAll(/<string name="(\w+)">([\s\S]*?)<\/string>/g))
            result.set(key, value.replace(/^"|"$/g, ''));
    }
    return result;
}
const harmonyStrings = file => new Map(JSON.parse(read(file)).string.map(({name,value}) => [name,value]));

function verifyPair(chinese, english) {
    assert.deepEqual([...english.keys()].sort(), [...chinese.keys()].sort());
    const placeholders = text => [...text.matchAll(/%\d+\$[@ds]/g)].map(match => match[0]).sort();
    for (const [key, value] of english) {
        assert(!/\p{Script=Han}/u.test(value), key);
        assert.deepEqual(placeholders(value), placeholders(chinese.get(key)), key);
    }
}

test('native English resources cover the Chinese catalog and preserve format arguments', () => {
    for (const file of ['Localizable.strings', 'InfoPlist.strings', 'Settings.bundle/LANGUAGE/Root.strings']) {
        const strings = lang => swiftStrings('iOS/App/' + (file.includes('LANGUAGE')
            ? file.replace('LANGUAGE', lang+'.lproj') : lang + '.lproj/' + file));
        verifyPair(strings('zh-Hans'), strings('en'));
    }
    const android = folder => androidStrings('Android/Launcher/src/main/res/'+folder+'/');
    verifyPair(android('values'), android('values-en'));
    const harmony = lang => harmonyStrings('Harmony/entry/src/main/resources/'+lang+'/element/interface.json');
    verifyPair(harmony('base'), harmony('en'));
});

test('launchers use Twelve in English and 拾贰 in Chinese', () => {
    for (const [locale, android, harmony, expected] of [
        ['zh-Hans', 'values', 'base', '拾贰'], ['en', 'values-en', 'en', 'Twelve']
    ]) {
        assert.equal(swiftStrings('iOS/App/'+locale+'.lproj/InfoPlist.strings').get('CFBundleDisplayName'), expected);
        assert.equal(androidStrings('Android/Launcher/src/main/res/'+android+'/').get('app_name'), expected);
        assert.equal(harmonyStrings('Harmony/AppScope/resources/'+harmony+'/element/string.json').get('app_name'), expected);
    }
});

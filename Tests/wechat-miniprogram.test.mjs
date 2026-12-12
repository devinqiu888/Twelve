import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import test from 'node:test';

const root = new URL('../Client/WeChat/', import.meta.url);
const json = name => JSON.parse(readFileSync(new URL(name, root), 'utf8'));

test('declared mini-program pages have source, templates and configuration', () => {
  const config = json('project.config.json');
  assert.equal(config.compileType, 'miniprogram');
  assert.equal(config.projectname, '拾贰');
  assert.equal(json('app.json').window.navigationBarTitleText, '拾贰');
  assert.equal(json('App/Servers/AlbumStartView.json').navigationBarTitleText, '拾贰');
  assert.equal(config.appid, 'touristappid');
  assert.equal(config.setting.urlCheck, true);
  for (const page of json('app.json').pages) {
    for (const ext of ['js', 'json', 'wxml']) assert(existsSync(new URL(page + '.' + ext, root)));
  }
});

test('offline navigation, packaged media and unavailable routes', t => {
  const routes = [];
  const writes = new Map();
  const stops = [];
  const guides = [];
  let app;
  let page;
  const globals = {
    App: definition => { app = definition; },
    getApp: () => app,
    Page: definition => {
      page = { ...definition, setData: fields => Object.assign(definition.data, fields) };
    },
    wx: {
      navigateTo: ({ url }) => routes.push(url),
      showModal: ({ title, content, showCancel }) => {
        assert.equal(title, '下载 拾贰 App');
        assert.equal(showCancel, false);
        guides.push(content);
      },
      env: { USER_DATA_PATH: '/local' },
      createVideoContext: (id, owner) => ({
        stop() {
          assert.equal(owner.data.videoId, id);
          assert.equal(owner.data.item.kind, 'video');
          stops.push(id);
        }
      }),
      getFileSystemManager: () => ({
        readFileSync: path => readFileSync(new URL(path.slice(1), root)),
        writeFileSync: (path, bytes) => writes.set(path, bytes)
      })
    }
  };
  function load(url) {
    const module = { exports: {} };
    runInNewContext(readFileSync(url, 'utf8'), {
      ...globals,
      module,
      require: name => load(new URL(name + '.js', url))
    }, { filename: url.pathname });
    return module.exports;
  }

  function openNextRoute() {
    const url = new URL(routes.shift(), 'https://local.invalid');
    load(new URL(url.pathname.slice(1) + '.js', root));
    page.onLoad?.(Object.fromEntries(url.searchParams));
  }
  const tap = id => ({ currentTarget: { dataset: { id } } });
  const touch = (clientX, clientY, identifier = 1) => ({ clientX, clientY, identifier });
  const start = () => page.startSwipe({ touches: [touch(140, 100)] });
  const end = (x, y, id) => page.endSwipe({ touches: [], changedTouches: [touch(x, y, id)] });
  const swipe = (x, y = 100) => { start(); end(x, y); };

  load(new URL('app.js', root));
  load(new URL('App/Servers/AlbumStartView.js', root));
  const startPage = page;
  page.showAppGuide();
  assert.match(guides.pop(), /自建服务/);
  page.openInvitation();
  openNextRoute();
  page.showAppGuide();
  assert.match(guides.pop(), /扫描邀请二维码或粘贴邀请链接/);
  page = startPage;
  page.openAlbums();
  openNextRoute();
  assert.equal(page.data.albums.length, 1);
  const albumList = page;
  page.openInvitation();
  openNextRoute();
  page.showAppGuide();
  assert.match(guides.pop(), /相册组织者/);
  page = albumList;
  page.openAlbum(tap('offline-sample'));

  openNextRoute();
  const album = page.data.album;
  assert.equal(album.items.length, 4);
  for (const item of album.items) {
    assert(existsSync(new URL(item.thumb.slice(1), root)));
  }
  page.onLoad({ albumId: 'unknown' });
  assert.equal(page.data.album, null);
  page.onLoad({ albumId: album.id });
  const grid = page;
  for (const [index, item] of album.items.entries()) {
    grid.openMedia(tap(item.id));
    openNextRoute();
    assert.equal(page.data.index, index);
    assert.equal(page.data.item.id, item.id);
  }
  grid.openMedia(tap('sunset'));

  openNextRoute();
  assert.equal(page.data.item.title, '日落');
  swipe(60, 200);
  swipe(125);
  start();
  page.cancelSwipe();
  end(60, 100);
  start();
  end(60, 100, 2);
  page.startSwipe({ touches: [touch(140, 100), touch(180, 100, 2)] });
  end(60, 100);
  assert.equal(page.data.index, 1);
  swipe(220);
  assert.equal(page.data.index, 0);
  swipe(220);
  page.previous();
  assert.equal(page.data.index, 0);
  swipe(60);
  assert.equal(page.data.index, 1);
  page.next();
  assert.equal(page.data.index, 2);
  swipe(60);
  assert.equal(page.data.index, 3);
  assert.equal(page.data.item.kind, 'video');
  assert.equal(page.data.videoPath, '/local/twelve-harbor-film.mp4');
  assert.equal(writes.get(page.data.videoPath).toString('ascii', 4, 8), 'ftyp');
  const oldVideoId = page.data.videoId;
  swipe(60);
  assert.equal(page.data.index, 3);
  assert.deepEqual(stops, []);
  swipe(220);
  assert.equal(page.data.index, 2);
  assert.deepEqual(stops, [oldVideoId]);
  assert.equal(page.data.videoPath, '');
  page.showVideoError(tapVideo(oldVideoId));
  assert.equal(page.data.videoError, '');
  swipe(60);
  const newVideoId = page.data.videoId;
  assert.notEqual(newVideoId, oldVideoId);
  page.showVideoError(tapVideo(oldVideoId));
  assert.equal(page.data.videoError, '');
  page.onHide();
  assert.deepEqual(stops, [oldVideoId, newVideoId]);
  page.onUnload();
  assert.deepEqual(stops, [oldVideoId, newVideoId, newVideoId]);
  page.showVideoError(tapVideo(newVideoId));
  assert.equal(page.data.videoError, '');
  assert.equal(grid.data.album.id, album.id);

  grid.openMedia(tap(album.items[3].id));
  openNextRoute();
  const errorVideoId = page.data.videoId;
  const stopCount = stops.length;
  page.showVideoError(tapVideo(errorVideoId));
  assert.deepEqual(stops.slice(stopCount), [errorVideoId]);
  assert.equal(page.data.videoError, '暂时无法播放示例短片。');
  page.showVideoError(tapVideo(errorVideoId));
  page.onUnload();
  assert.equal(stops.length, stopCount + 1);

  grid.openMedia(tap(album.items[2].id));
  openNextRoute();
  t.mock.method(globals.wx, 'getFileSystemManager', () => { throw new Error('file unavailable'); });
  page.next();
  assert.equal(page.data.videoPath, '');
  assert.equal(page.data.videoError, '暂时无法播放示例短片。');
  load(new URL('App/Media/MediaDetailView.js', root));
  page.onLoad({ albumId: album.id, mediaId: 'unknown' });
  assert.equal(page.data.item, undefined);

  page.setData({ items: [album.items[0]] });
  page.select(0);
  swipe(60);
  swipe(220);
  assert.equal(page.data.item.id, album.items[0].id);
  assert.equal(page.data.index, 0);
});

function tapVideo(id) {
  return { currentTarget: { id } };
}

test('official admission, album list and pending album invitation share only the admitted session', async () => {
  const calls = [];
  const invitation = '11111111-2222-3333-4444-555555555555';
  let sequence = 0;
  let clipboard;
  const responses = [];
  const wx = {
    login: ({success}) => success({code: 'code' + ++sequence}),
    setClipboardData(options) { clipboard = options.data; options.success(); },
    request(options) {
      calls.push(options);
      const next = responses.shift();
      assert.ok(next);
      options.success(next);
    }
  };
  let app, page, route;
  function load(path) {
    const module = {exports: {}};
    runInNewContext(readFileSync(path, 'utf8'), {
      module, require: name => load(new URL(name + '.js', path)), getApp: () => app, wx,
      Page: definition => { page = {...definition, setData(fields) { Object.assign(this.data, fields); }}; }
    });
    return module.exports;
  }
  const {createService, validCode, normalizeCode} = load(new URL('App/Servers/AlbumAccountService.js', root));
  for (const value of ['A2IL0', 'ABCDEF', 'ＡＢＣＤＥ', 'ABC', 'AB C2']) assert.equal(validCode(normalizeCode(value)), false);
  await assert.rejects(createService(wx, false).enter('ABCD2'), /尚未配置/);
  app = {official: createService(wx, true), openPage(path, params) { route = {path, params}; }};
  load(new URL('App/Servers/AlbumStartView.js', root));
  page.onLoad({invitation});
  page.editCode({detail: {value: ' abcd2 '}});
  assert.equal(page.data.valid, true);
  const discovery = {statusCode: 200, data: {wechatAdmissionCode: 'short-v2'}};
  responses.push(discovery, {statusCode: 403, data: {code:'ADMISSION_REQUIRED', message: '需要邀请码'}});
  await page.enterOfficial();
  assert.equal(page.data.needsCode, true);
  responses.push(discovery, {statusCode: 403, data: {message: '邀请码无效'}});
  await page.enterOfficial();
  assert.equal(route, undefined);
  assert.equal(page.data.code, 'ABCD2');
  responses.push(discovery, {statusCode: 200, data: {admitted: true}});
  await page.enterOfficial();
  assert.equal(route.path, '/App/Albums/AlbumHomeView');
  assert.equal(calls.at(-1).url, 'https://twelve.example.com/friend-albums/admission/wechat');
  assert.equal(JSON.stringify(calls.at(-1).data), '{"code":"ABCD2"}');
  assert.equal(calls.at(-1).header.Authorization, 'Bearer wx1.code3');
  load(new URL(route.path.slice(1) + '.js', root));
  page.onLoad(route.params);
  responses.push({statusCode: 200, data: []});
  await page.onShow();
  assert.equal(page.data.albums.length, 0);
  assert.equal(page.data.error, '');
  assert.equal(calls.at(-1).header.Authorization, 'Bearer wx1.code4');
  page.openOfficialInvitation();
  load(new URL(route.path.slice(1) + '.js', root));
  page.onLoad(route.params);
  assert.equal(page.data.input, invitation);
  page.copyInvitation();
  assert.equal(clipboard, 'https://twelve.example.com/a/' + invitation);
  page.editInvitation({detail: {value: clipboard}});
  page.continueOfficial();
  assert.equal(route.path, '/App/Servers/AlbumStartView');
  assert.equal(route.params.invitation, invitation);
  assert.equal(calls.at(-1).url, 'https://twelve.example.com/friend-albums/wechat/albums');
});

test('official requests renew login once, honor rate limits and recover a lost redemption response', async () => {
  const module = {exports: {}};
  runInNewContext(readFileSync(new URL('App/Servers/AlbumAccountService.js', root), 'utf8'), {module});
  const {createService} = module.exports;
  let logins = 0;
  const responses = [];
  const service = createService({
    login: ({success}) => success({code: 'fresh' + ++logins}),
    request(options) {
      const response = responses.shift();
      if (response === null) options.fail();
      else options.success(response);
    }
  }, true);
  responses.push({statusCode: 200, data: {wechatAdmissionCode: 'short-v2'}}, null,
    {statusCode: 401, data: {code: 'LOGIN_REQUIRED'}}, {statusCode: 200, data: []});
  await service.enter('ABCD2');
  assert.equal(service.ready(), true);
  assert.equal(logins, 3);
  responses.push({statusCode: 503, data: {}});
  await assert.rejects(service.albums(), /稍后重试/);
  responses.push({statusCode: 429, header: {'Retry-After': '12'}});
  await assert.rejects(service.albums(), /12 秒/);
  await assert.rejects(service.albums(), /12 秒/);
  assert.equal(logins, 5);
});

const origin = 'https://twelve.example.com';
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function normalizeCode(input) {
  return input.replace(/^[ \t\r\n\v\f]+|[ \t\r\n\v\f]+$/g, '').replace(/[a-z]/g, c => c.toUpperCase());
}
function validCode(code) {
  return /^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{5}$/.test(code);
}
function invitationToken(input) {
  const prefix = origin + '/a/';
  const token = input.startsWith(prefix) ? input.slice(prefix.length) : input;
  return uuid.test(token) ? token : '';
}

function createService(platform, enabled) {
  let admitted = false;
  let retryAt = 0;
  function login() {
    return new Promise((resolve, reject) => platform.login({
      success: result => result.code ? resolve(result.code) : reject(new Error('微信登录失败，请重试。')),
      fail: () => reject(new Error('微信登录失败，请重试。'))
    }));
  }
  async function request(path, method, data, authenticated = false, retryLogin = true) {
    if (!enabled) throw new Error('官方微信准入尚未配置。');
    if (Date.now() < retryAt) throw new Error('请求过于频繁，请在 ' + Math.ceil((retryAt - Date.now()) / 1000) + ' 秒后重试。');
    const credential = authenticated ? await login() : '';
    return new Promise((resolve, reject) => platform.request({
      url: origin + '/friend-albums' + path, method, data,
      header: authenticated ? { Authorization: 'Bearer wx1.' + credential } : {},
      success({statusCode, data: body, header = {}}) {
        if (statusCode >= 200 && statusCode < 300) return resolve(body);
        if (authenticated && retryLogin && statusCode === 401 && body?.code === 'LOGIN_REQUIRED')
          return resolve(request(path, method, data, true, false));
        if (statusCode === 429) {
          const seconds = Number(header['Retry-After'] || header['retry-after']) || 60;
          retryAt = Date.now() + seconds * 1000;
          return reject(new Error('请求过于频繁，请在 ' + seconds + ' 秒后重试。'));
        }
        const error = new Error(body?.message || '官方服务暂不可用，请稍后重试。');
        if (statusCode === 403 && body?.code === 'ADMISSION_REQUIRED') {
          admitted = false;
          error.needsCode = true;
        }
        reject(error);
      },
      fail: () => reject(Object.assign(new Error('无法连接官方服务，请检查网络后重试。'), {network: true}))
    }));
  }
  async function discover() {
    const info = await request('/server-info', 'GET');
    if (info?.wechatAdmissionCode !== 'short-v2') throw new Error('官方服务尚未开放微信五位码准入。');
  }
  async function albums() {
    const list = await request('/wechat/albums', 'GET', undefined, true);
    if (!Array.isArray(list)) throw new Error('相册列表格式无效，请重试。');
    admitted = true;
    return list;
  }
  return {
    ready: () => admitted,
    discover,
    albums,
    async enter(code) {
      if (!validCode(code)) throw new Error('请输入有效的五位邀请码。');
      await discover();
      try {
        const result = await request('/admission/wechat', 'POST', {code}, true);
        if (result?.admitted !== true) throw new Error('官方服务未确认准入，请重试。');
        admitted = true;
      } catch (error) {
        if (!error.network) throw error;
        await albums();
      }
    }
  };
}

module.exports = {createService, invitationToken, normalizeCode, validCode};

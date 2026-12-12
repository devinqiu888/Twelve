const { createService } = require('./Servers/AlbumAccountService');
module.exports = {
  onLaunch() {
    const appId = wx.getAccountInfoSync().miniProgram.appId;
    this.official = createService(wx, /^wx[a-f0-9]{16}$/.test(appId));
  },
  openPage(route, params = {}) {
    const query = Object.keys(params).map(key =>
      key + '=' + encodeURIComponent(params[key])).join('&');
    wx.navigateTo({
      url: query ? route + '?' + query : route,
      fail: () => wx.showToast({ title: '暂时无法打开页面', icon: 'none' })
    });
  }
};

const { normalizeCode, validCode, invitationToken } = require('./AlbumAccountService');
Page({
  data: { code: '', valid: false, busy: false, error: '' },
  onLoad(options = {}) {
    this.invitation = invitationToken(options.invitation || '');
  },
  editCode(event) {
    const code = normalizeCode(event.detail.value);
    this.setData({code, valid: validCode(code), error: ''});
  },
  async enterOfficial() {
    if (this.data.busy) return;
    const service = getApp().official;
    this.setData({busy: true, error: ''});
    try {
      if (!service.ready()) {
        if (this.data.needsCode) await service.enter(this.data.code);
        else {
          await service.discover();
          await service.albums();
        }
      }
      getApp().openPage('/App/Albums/AlbumHomeView', {service: 'official', invitation: this.invitation || ''});
    } catch (error) {
      this.setData({error: error.message, needsCode: this.data.needsCode || !!error.needsCode});
    } finally {
      this.setData({busy: false});
    }
  },
  onShow() {
    this.setData({connected: getApp().official.ready()});
  },
  openAlbums() {
    getApp().openPage('/App/Albums/AlbumHomeView');
  },
  openInvitation() {
    getApp().openPage('/App/Albums/Membership/AlbumInvitationView');
  },
  showAppGuide() {
    wx.showModal({
      title: '下载 拾贰 App',
      content: '未登记可用的下载地址，请向相册组织者索取安装方式。在 App 中打开连接码，连接无法登记为小程序合法域名的自建服务。',
      showCancel: false
    });
  }
});

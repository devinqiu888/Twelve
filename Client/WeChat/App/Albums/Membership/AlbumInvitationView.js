const { invitationToken } = require('../../Servers/AlbumAccountService');
Page({
  data: { input: '', name: '', busy: false, message: '' },
  onLoad(options = {}) {
    this.setData({official: options.service === 'official', input: options.invitation || ''});
  },
  continueOfficial() {
    const invitation = invitationToken(this.data.input.trim());
    if (!invitation) return this.setData({message: '请粘贴有效的官方相册邀请链接。'});
    getApp().openPage('/App/Servers/AlbumStartView', {invitation});
  },
  editInvitation(e) { this.setData({input: e.detail.value, message: ''}); },
  copyInvitation() {
    const invitation = invitationToken(this.data.input.trim());
    if (!invitation) return this.setData({message: '请填写有效的官方相册邀请链接。'});
    wx.setClipboardData({data: 'https://twelve.example.com/a/' + invitation,
      success: () => this.setData({message: '已复制，请在 拾贰 App 中通过链接加入。'}),
      fail: () => this.setData({message: '复制失败，请重试。'})
    });
  },
  showAppGuide() {
    wx.showModal({
      title: '下载 拾贰 App',
      content: '请向相册组织者索取 拾贰 App 的安装方式。安装后，在 App 中扫描邀请二维码或粘贴邀请链接。',
      showCancel: false
    });
  }
});

const { albums } = require('../Samples/TwelveSample');

Page({
  data: { albums },
  onLoad(options = {}) {
    if (options.service === 'official') {
      this.setData({official: true, albums: [], invitation: options.invitation || ''});
    }
  },
  onShow() {
    if (this.data.official) return this.loadOfficial();
  },
  async loadOfficial() {
    if (this.data.loading) return;
    this.setData({loading: true, error: ''});
    try {
      this.setData({albums: await getApp().official.albums()});
    } catch (error) {
      this.setData({error: error.message});
    } finally {
      this.setData({loading: false});
    }
  },
  openOfficialInvitation() {
    getApp().openPage('/App/Albums/Membership/AlbumInvitationView', {service: 'official', invitation: this.data.invitation});
  },
  openInvitation() {
    getApp().openPage('/App/Albums/Membership/AlbumInvitationView');
  },
  openAlbum(event) {
    getApp().openPage('/App/Albums/AlbumView', { albumId: event.currentTarget.dataset.id });
  }
});

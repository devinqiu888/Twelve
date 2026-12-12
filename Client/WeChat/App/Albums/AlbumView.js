const { findAlbum } = require('../Samples/TwelveSample');

Page({
  data: { album: null },
  onLoad({ albumId }) {
    this.setData({ album: findAlbum(albumId) || null });
  },
  openMedia(event) {
    getApp().openPage('/App/Media/MediaDetailView', {
      albumId: this.data.album.id,
      mediaId: event.currentTarget.dataset.id
    });
  }
});

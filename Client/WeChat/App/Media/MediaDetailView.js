const { findAlbum, assetRoot } = require('../Samples/TwelveSample');

Page({
  data: { items: [], index: 0, videoId: '', videoPath: '', videoError: '' },
  onLoad({ albumId, mediaId }) {
    const album = findAlbum(albumId);
    const index = album ? album.items.findIndex(item => item.id === mediaId) : -1;
    if (index < 0) return;
    this.setData({ items: album.items });
    this.select(index);
  },
  select(index) {
    const item = this.data.items[index];
    this.stopVideo();
    this.cancelSwipe();
    let videoId = '';
    let videoPath = '';
    let videoError = '';
    if (item.kind === 'video') {
      // Prepare synchronously so a clip cannot finish loading after selection changes.
      const path = wx.env.USER_DATA_PATH + '/' + item.fileName;
      try {
        const fs = wx.getFileSystemManager();
        fs.writeFileSync(path, fs.readFileSync(assetRoot + item.fileName));
        this.videoSequence = (this.videoSequence || 0) + 1;
        videoId = 'sample-video-' + this.videoSequence;
        videoPath = path;
      } catch (error) {
        videoError = '暂时无法播放示例短片。';
      }
    }
    this.setData({ index, item, videoId, videoPath, videoError });
  },
  stopVideo() {
    if (this.data.videoId && !this.data.videoError) {
      wx.createVideoContext(this.data.videoId, this).stop();
    }
  },
  onHide() {
    this.cancelSwipe();
    this.stopVideo();
  },
  onUnload() {
    this.onHide();
    this.unloaded = true;
  },
  showVideoError(event) {
    if (!this.unloaded && !this.data.videoError && event.currentTarget.id === this.data.videoId) {
      this.stopVideo();
      this.setData({ videoError: '暂时无法播放示例短片。' });
    }
  },
  startSwipe(event) {
    this.swipeStart = event.touches.length === 1 ? event.touches[0] : null;
  },
  cancelSwipe() {
    this.swipeStart = null;
  },
  endSwipe(event) {
    const start = this.swipeStart;
    this.cancelSwipe();
    const end = event.changedTouches[0];
    if (!start || !end || event.touches.length || start.identifier !== end.identifier) return;
    const dx = end.clientX - start.clientX;
    const dy = end.clientY - start.clientY;
    if (Math.abs(dx) < 40 || Math.abs(dx) <= Math.abs(dy)) return;
    if (dx < 0) this.next();
    else this.previous();
  },
  previous() {
    if (this.data.index > 0) this.select(this.data.index - 1);
  },
  next() {
    if (this.data.index + 1 < this.data.items.length) this.select(this.data.index + 1);
  }
});

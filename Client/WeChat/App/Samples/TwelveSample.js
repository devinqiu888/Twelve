const assetRoot = '/App/Samples/';
const harbor = 'twelve-harbor.jpg';

const albums = [{
  id: 'offline-sample',
  title: '周末山海',
  description: '从海港出发，沿着山脊走到日落。',
  cover: assetRoot + harbor,
  items: [
    { id: 'harbor', title: '海港', kind: 'photo', thumb: assetRoot + harbor },
    { id: 'sunset', title: '日落', kind: 'photo', thumb: assetRoot + 'twelve-sunset.jpg' },
    { id: 'ridge', title: '山脊', kind: 'photo', thumb: assetRoot + 'twelve-ridge.jpg' },
    { id: 'harbor-film', title: '海港短片', kind: 'video', thumb: assetRoot + harbor,
      fileName: 'twelve-harbor-film.mp4' }
  ]
}];

function findAlbum(id) {
  return albums.find(album => album.id === id);
}

module.exports = { albums, findAlbum, assetRoot };

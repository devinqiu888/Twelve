import { localized } from '../L10n';
export class Postcard {
  private titleResource: Resource;
  get title(): string { return localized(this.titleResource); }
  file: string;
  cover: Resource;
  video: boolean;
  constructor(title: Resource, file: string, cover: Resource, video: boolean = false) {
    this.titleResource = title;
    this.file = file;
    this.cover = cover;
    this.video = video;
  }
}
export const cards: Postcard[] = [
  new Postcard($r('app.string.ui_harbor'), 'twelve-harbor.jpg', $rawfile('twelve-harbor.jpg')),
  new Postcard($r('app.string.ui_sunset'), 'twelve-sunset.jpg', $rawfile('twelve-sunset.jpg')),
  new Postcard($r('app.string.ui_ridgeline'), 'twelve-ridge.jpg', $rawfile('twelve-ridge.jpg')),
  new Postcard($r('app.string.ui_harbor_film'), 'twelve-harbor-film.mp4', $rawfile('twelve-harbor.jpg'), true)
];

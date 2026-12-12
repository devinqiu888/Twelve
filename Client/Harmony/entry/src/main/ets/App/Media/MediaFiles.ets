import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';

import { Postcard } from '../Samples/TwelveSample';

export async function saveOriginal(context: common.UIAbilityContext, card: Postcard): Promise<void> {
  const bytes = await context.resourceManager.getRawFileContent(card.file);
  const request = photoAccessHelper.MediaAssetChangeRequest.createAssetRequest(context,
    card.video ? photoAccessHelper.PhotoType.VIDEO : photoAccessHelper.PhotoType.IMAGE, card.video ? 'mp4' : 'jpg');
  request.addResource(card.video ? photoAccessHelper.ResourceType.VIDEO_RESOURCE : photoAccessHelper.ResourceType.IMAGE_RESOURCE,
    bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
  await photoAccessHelper.getPhotoAccessHelper(context).applyChanges(request);
}

import type { MediaService } from './media.service.js';

export function runPurgeExpiredMediaJob(mediaService: MediaService): Promise<void> {
  return mediaService.purgeExpiredMedia();
}

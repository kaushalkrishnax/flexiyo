export interface ImageSafetyResult {
  safe: boolean;
  reason: string;
  title: string;
  neurons: number;
}

export interface ImageSafetyOptions {
  defaultTitle?: string;
  maxTokens?: number;
  promptVariant?: 'general' | 'sticker';
}

export interface AiModerationPort {
  isConfigured(): boolean;
  checkImageSafety(
    bytes: Uint8Array,
    mimeType: 'image/png' | 'image/webp',
    contextLabel: string,
    options?: ImageSafetyOptions,
  ): Promise<ImageSafetyResult>;
}

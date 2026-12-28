export interface StoragePutOptions {
  httpMetadata?: {
    contentType?: string;
    cacheControl?: string;
  };
  customMetadata?: Record<string, string>;
}

export interface StorageGetOptions {
  onlyIf?: {
    etagDoesNotMatch?: string;
  };
}

export interface StorageGetResult {
  body: ReadableStream<Uint8Array> | null;
  size: number;
  etag?: string;
  httpMetadata?: {
    contentType?: string;
    cacheControl?: string;
  };
  arrayBuffer(): Promise<ArrayBuffer>;
}

export interface StorageHeadResult {
  size: number;
  etag?: string;
  httpMetadata?: {
    contentType?: string;
    cacheControl?: string;
  };
}

export interface StoragePort {
  put(
    key: string,
    value: ReadableStream<Uint8Array> | ArrayBuffer | ArrayBufferView | string | Blob,
    options?: StoragePutOptions,
  ): Promise<void>;
  get(key: string, options?: StorageGetOptions): Promise<StorageGetResult | null>;
  head(key: string): Promise<StorageHeadResult | null>;
  delete(key: string): Promise<void>;
}

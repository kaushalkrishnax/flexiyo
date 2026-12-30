export interface StoragePutOptions {
  httpMetadata?: {
    contentType?: string;
    contentDisposition?: string;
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
    contentDisposition?: string;
    cacheControl?: string;
  };
  arrayBuffer(): Promise<ArrayBuffer>;
}

export interface StorageHeadResult {
  size: number;
  etag?: string;
  httpMetadata?: {
    contentType?: string;
    contentDisposition?: string;
    cacheControl?: string;
  };
}

export interface StorageUploadedPart {
  partNumber: number;
  etag: string;
}

export interface StorageMultipartUpload {
  readonly uploadId: string;
  uploadPart(partNumber: number, value: Uint8Array | ArrayBuffer): Promise<StorageUploadedPart>;
  abort(): Promise<void>;
  complete(parts: StorageUploadedPart[]): Promise<void>;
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
  createMultipartUpload?(key: string, options?: StoragePutOptions): Promise<StorageMultipartUpload>;
  resumeMultipartUpload?(key: string, uploadId: string): StorageMultipartUpload;
}

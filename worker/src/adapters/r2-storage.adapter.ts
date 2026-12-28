import type {
  StorageGetOptions,
  StorageGetResult,
  StorageHeadResult,
  StoragePort,
  StoragePutOptions,
} from '../ports/storage.port.js';

export class R2StorageAdapter implements StoragePort {
  constructor(private readonly bucket: R2Bucket) {}

  async put(
    key: string,
    value: ReadableStream<Uint8Array> | ArrayBuffer | ArrayBufferView | string | Blob,
    options?: StoragePutOptions,
  ): Promise<void> {
    await this.bucket.put(key, value, options);
  }

  async get(key: string, options?: StorageGetOptions): Promise<StorageGetResult | null> {
    const obj = await this.bucket.get(key, options);
    if (!obj) return null;
    const hasBody = 'body' in obj && obj.body != null;
    return {
      body: hasBody ? (obj as R2ObjectBody).body : null,
      size: obj.size,
      etag: obj.httpEtag,
      httpMetadata: obj.httpMetadata,
      arrayBuffer: () =>
        hasBody ? (obj as R2ObjectBody).arrayBuffer() : Promise.resolve(new ArrayBuffer(0)),
    };
  }

  async head(key: string): Promise<StorageHeadResult | null> {
    const obj = await this.bucket.head(key);
    if (!obj) return null;
    return {
      size: obj.size,
      etag: obj.httpEtag,
      httpMetadata: obj.httpMetadata,
    };
  }

  async delete(key: string): Promise<void> {
    await this.bucket.delete(key);
  }
}

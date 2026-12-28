import type {
  StorageGetOptions,
  StorageGetResult,
  StorageHeadResult,
  StorageMultipartUpload,
  StoragePort,
  StoragePutOptions,
  StorageUploadedPart,
} from '../ports/storage.port.js';

function wrapMultipartUpload(upload: R2MultipartUpload): StorageMultipartUpload {
  return {
    uploadId: upload.uploadId,
    async uploadPart(partNumber: number, value: Uint8Array | ArrayBuffer): Promise<StorageUploadedPart> {
      const part = await upload.uploadPart(partNumber, value);
      return { partNumber: part.partNumber, etag: part.etag };
    },
    async abort(): Promise<void> {
      await upload.abort();
    },
    async complete(parts: StorageUploadedPart[]): Promise<void> {
      await upload.complete(parts);
    },
  };
}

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

  async createMultipartUpload(
    key: string,
    options?: StoragePutOptions,
  ): Promise<StorageMultipartUpload> {
    const upload = await this.bucket.createMultipartUpload(key, options);
    return wrapMultipartUpload(upload);
  }

  resumeMultipartUpload(key: string, uploadId: string): StorageMultipartUpload {
    return wrapMultipartUpload(this.bucket.resumeMultipartUpload(key, uploadId));
  }
}

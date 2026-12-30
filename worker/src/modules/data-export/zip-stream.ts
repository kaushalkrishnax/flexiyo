import type { StoragePort, StorageUploadedPart } from '../../ports/storage.port.js';

export const ZIP_PART_SIZE_BYTES = 5 * 1024 * 1024;
const LOCAL_FILE_HEADER_SIG = 0x04034b50;
const DATA_DESCRIPTOR_SIG = 0x08074b50;
const CENTRAL_DIR_HEADER_SIG = 0x02014b50;
const END_OF_CENTRAL_DIR_SIG = 0x06054b50;
const ZIP_VERSION_NEEDED = 20;
const ZIP_FLAGS_UTF8_DATA_DESCRIPTOR = 0x0800 | 0x0008;

const CRC32_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i += 1) {
    let c = i;
    for (let j = 0; j < 8; j += 1) {
      c = (c & 1) !== 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[i] = c >>> 0;
  }
  return table;
})();

export function crc32Update(crc: number, chunk: Uint8Array): number {
  let current = (crc ^ 0xffffffff) >>> 0;
  for (let i = 0; i < chunk.length; i += 1) {
    current = (CRC32_TABLE[(current ^ chunk[i]!) & 0xff]! ^ (current >>> 8)) >>> 0;
  }
  return (current ^ 0xffffffff) >>> 0;
}

export function crc32Bytes(data: Uint8Array): number {
  return crc32Update(0, data);
}

export function validateZipPath(entryPath: string): string {
  if (!entryPath || entryPath.length > 1024) {
    throw new Error('Invalid zip entry path length');
  }
  if (entryPath.includes('\0') || entryPath.includes('\\') || entryPath.startsWith('/')) {
    throw new Error(`Unsafe zip entry path: ${entryPath}`);
  }
  const parts = entryPath.split('/');
  for (const part of parts) {
    if (part === '' || part === '.' || part === '..') {
      throw new Error(`Unsafe zip entry path segment: ${entryPath}`);
    }
  }
  return entryPath;
}

export interface ZipCentralDirEntry {
  name: string;
  crc32: number;
  size: number;
  localHeaderOffset: number;
}

export interface ZipCheckpointState {
  multipartUploadId: string | null;
  nextPartNumber: number;
  parts: StorageUploadedPart[];
  totalBytesWritten: number;
  entries: ZipCentralDirEntry[];
  tailScratchKey: string;
  cdScratchKey: string;
}

function buildLocalFileHeader(nameBytes: Uint8Array): Uint8Array {
  const header = new Uint8Array(30 + nameBytes.length);
  const view = new DataView(header.buffer);
  view.setUint32(0, LOCAL_FILE_HEADER_SIG, true);
  view.setUint16(4, ZIP_VERSION_NEEDED, true);
  view.setUint16(6, ZIP_FLAGS_UTF8_DATA_DESCRIPTOR, true);
  view.setUint16(8, 0, true);
  view.setUint16(10, 0, true);
  view.setUint16(12, 0x5421, true);
  view.setUint32(14, 0, true);
  view.setUint32(18, 0, true);
  view.setUint32(22, 0, true);
  view.setUint16(26, nameBytes.length, true);
  view.setUint16(28, 0, true);
  header.set(nameBytes, 30);
  return header;
}

function buildDataDescriptor(crc: number, size: number): Uint8Array {
  const desc = new Uint8Array(16);
  const view = new DataView(desc.buffer);
  view.setUint32(0, DATA_DESCRIPTOR_SIG, true);
  view.setUint32(4, crc >>> 0, true);
  view.setUint32(8, size >>> 0, true);
  view.setUint32(12, size >>> 0, true);
  return desc;
}

function buildCentralDirectoryHeader(entry: ZipCentralDirEntry, encoder: TextEncoder): Uint8Array {
  const nameBytes = encoder.encode(entry.name);
  const header = new Uint8Array(46 + nameBytes.length);
  const view = new DataView(header.buffer);
  view.setUint32(0, CENTRAL_DIR_HEADER_SIG, true);
  view.setUint16(4, 20, true);
  view.setUint16(6, ZIP_VERSION_NEEDED, true);
  view.setUint16(8, ZIP_FLAGS_UTF8_DATA_DESCRIPTOR, true);
  view.setUint16(10, 0, true);
  view.setUint16(12, 0, true);
  view.setUint16(14, 0x5421, true);
  view.setUint32(16, entry.crc32 >>> 0, true);
  view.setUint32(20, entry.size >>> 0, true);
  view.setUint32(24, entry.size >>> 0, true);
  view.setUint16(28, nameBytes.length, true);
  view.setUint16(30, 0, true);
  view.setUint16(32, 0, true);
  view.setUint16(34, 0, true);
  view.setUint16(36, 0, true);
  view.setUint32(38, 0, true);
  view.setUint32(42, entry.localHeaderOffset >>> 0, true);
  header.set(nameBytes, 46);
  return header;
}

function buildEndOfCentralDirectory(
  entryCount: number,
  centralDirSize: number,
  centralDirOffset: number,
): Uint8Array {
  const eocd = new Uint8Array(22);
  const view = new DataView(eocd.buffer);
  view.setUint32(0, END_OF_CENTRAL_DIR_SIG, true);
  view.setUint16(4, 0, true);
  view.setUint16(6, 0, true);
  view.setUint16(8, entryCount, true);
  view.setUint16(10, entryCount, true);
  view.setUint32(12, centralDirSize >>> 0, true);
  view.setUint32(16, centralDirOffset >>> 0, true);
  view.setUint16(20, 0, true);
  return eocd;
}

function concatChunks(chunks: Uint8Array[], totalLength: number): Uint8Array {
  const out = new Uint8Array(totalLength);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return out;
}

// Streams STORE ZIP entries into R2 using fixed 5 MiB multipart parts or single put under 5 MiB.
export class ResumableR2ZipWriter {
  private readonly encoder = new TextEncoder();
  private readonly pendingChunks: Uint8Array[] = [];
  private pendingLength = 0;
  private multipartUploadId: string | null;
  private nextPartNumber: number;
  private readonly parts: StorageUploadedPart[];
  private totalBytesWritten: number;
  private readonly entries: ZipCentralDirEntry[];
  private readonly partSize: number;

  constructor(
    private readonly storage: StoragePort,
    private readonly objectKey: string,
    private readonly contentDisposition: string,
    private readonly cdScratchKey: string,
    private readonly tailScratchKey: string,
    checkpoint?: Partial<ZipCheckpointState> | null,
    partSize = ZIP_PART_SIZE_BYTES,
  ) {
    this.multipartUploadId = checkpoint?.multipartUploadId ?? null;
    this.nextPartNumber = checkpoint?.nextPartNumber ?? 1;
    this.parts = checkpoint?.parts ? [...checkpoint.parts] : [];
    this.totalBytesWritten = checkpoint?.totalBytesWritten ?? 0;
    this.entries = checkpoint?.entries ? [...checkpoint.entries] : [];
    this.partSize = partSize;
  }

  get uploadId(): string | null {
    return this.multipartUploadId;
  }

  async hydrateTail(): Promise<void> {
    if (this.totalBytesWritten === 0) return;
    const tailObj = await this.storage.get(this.tailScratchKey);
    if (!tailObj) return;
    const buf = new Uint8Array(await tailObj.arrayBuffer());
    if (buf.byteLength > 0) {
      this.pendingChunks.push(buf);
      this.pendingLength = buf.byteLength;
    }
  }

  private async ensureMultipartUpload() {
    if (this.multipartUploadId) {
      if (!this.storage.resumeMultipartUpload) {
        throw new Error('Storage adapter does not support multipart uploads');
      }
      return this.storage.resumeMultipartUpload(this.objectKey, this.multipartUploadId);
    }
    if (!this.storage.createMultipartUpload) {
      throw new Error('Storage adapter does not support multipart uploads');
    }
    const upload = await this.storage.createMultipartUpload(this.objectKey, {
      httpMetadata: {
        contentType: 'application/zip',
        contentDisposition: this.contentDisposition,
      },
    });
    this.multipartUploadId = upload.uploadId;
    return upload;
  }

  private async appendBytes(chunk: Uint8Array): Promise<void> {
    if (chunk.byteLength === 0) return;
    this.pendingChunks.push(chunk);
    this.pendingLength += chunk.byteLength;
    this.totalBytesWritten += chunk.byteLength;

    while (this.pendingLength >= this.partSize) {
      const merged = concatChunks(this.pendingChunks, this.pendingLength);
      const partBytes = merged.slice(0, this.partSize);
      const remainder = merged.slice(this.partSize);
      this.pendingChunks.length = 0;
      this.pendingLength = 0;
      if (remainder.byteLength > 0) {
        this.pendingChunks.push(remainder);
        this.pendingLength = remainder.byteLength;
      }

      const upload = await this.ensureMultipartUpload();
      const part = await upload.uploadPart(this.nextPartNumber, partBytes);
      this.parts.push(part);
      this.nextPartNumber += 1;
    }
  }

  async addFile(entryPath: string, data: Uint8Array): Promise<void> {
    const safePath = validateZipPath(entryPath);
    const nameBytes = this.encoder.encode(safePath);
    const localHeaderOffset = this.totalBytesWritten;
    const crc = crc32Bytes(data);

    await this.appendBytes(buildLocalFileHeader(nameBytes));
    await this.appendBytes(data);
    await this.appendBytes(buildDataDescriptor(crc, data.byteLength));

    this.entries.push({
      name: safePath,
      crc32: crc,
      size: data.byteLength,
      localHeaderOffset,
    });
  }

  async addJsonFile(entryPath: string, value: unknown): Promise<void> {
    const bytes = this.encoder.encode(JSON.stringify(value));
    await this.addFile(entryPath, bytes);
  }

  async addStreamFile(entryPath: string, stream: ReadableStream<Uint8Array>): Promise<number> {
    const safePath = validateZipPath(entryPath);
    const nameBytes = this.encoder.encode(safePath);
    const localHeaderOffset = this.totalBytesWritten;
    await this.appendBytes(buildLocalFileHeader(nameBytes));

    let crc = 0;
    let size = 0;
    const reader = stream.getReader();
    try {
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        if (value && value.byteLength > 0) {
          crc = crc32Update(crc, value);
          size += value.byteLength;
          await this.appendBytes(value);
        }
      }
    } finally {
      reader.releaseLock();
    }

    await this.appendBytes(buildDataDescriptor(crc, size));
    this.entries.push({
      name: safePath,
      crc32: crc,
      size,
      localHeaderOffset,
    });
    return size;
  }

  async checkpoint(): Promise<ZipCheckpointState> {
    const state: ZipCheckpointState = {
      multipartUploadId: this.multipartUploadId,
      nextPartNumber: this.nextPartNumber,
      parts: [...this.parts],
      totalBytesWritten: this.totalBytesWritten,
      entries: [...this.entries],
      tailScratchKey: this.tailScratchKey,
      cdScratchKey: this.cdScratchKey,
    };
    await this.storage.put(this.cdScratchKey, JSON.stringify(state), {
      httpMetadata: { contentType: 'application/json' },
    });
    if (this.pendingLength > 0) {
      const tail = concatChunks(this.pendingChunks, this.pendingLength);
      await this.storage.put(this.tailScratchKey, tail, {
        httpMetadata: { contentType: 'application/octet-stream' },
      });
    } else {
      await this.storage.delete(this.tailScratchKey).catch(() => {});
    }
    return state;
  }

  async finish(): Promise<{ sizeBytes: number; entryCount: number }> {
    const centralDirOffset = this.totalBytesWritten;
    let centralDirSize = 0;

    for (const entry of this.entries) {
      const cdHeader = buildCentralDirectoryHeader(entry, this.encoder);
      centralDirSize += cdHeader.byteLength;
      await this.appendBytes(cdHeader);
    }

    const eocd = buildEndOfCentralDirectory(
      this.entries.length,
      centralDirSize,
      centralDirOffset,
    );
    await this.appendBytes(eocd);

    if (!this.multipartUploadId) {
      const whole = concatChunks(this.pendingChunks, this.pendingLength);
      this.pendingChunks.length = 0;
      this.pendingLength = 0;
      await this.storage.put(this.objectKey, whole, {
        httpMetadata: {
          contentType: 'application/zip',
          contentDisposition: this.contentDisposition,
        },
      });
    } else {
      const upload = await this.ensureMultipartUpload();
      if (this.pendingLength > 0) {
        const finalPart = concatChunks(this.pendingChunks, this.pendingLength);
        this.pendingChunks.length = 0;
        this.pendingLength = 0;
        const part = await upload.uploadPart(this.nextPartNumber, finalPart);
        this.parts.push(part);
        this.nextPartNumber += 1;
      }
      await upload.complete(this.parts);
    }

    await this.storage.delete(this.cdScratchKey).catch(() => {});
    await this.storage.delete(this.tailScratchKey).catch(() => {});

    return {
      sizeBytes: this.totalBytesWritten,
      entryCount: this.entries.length,
    };
  }
}

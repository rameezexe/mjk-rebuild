import { Injectable, NotFoundException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { createHmac, timingSafeEqual } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { mkdir, rm, writeFile } from 'node:fs/promises';
import { dirname, join, resolve, sep } from 'node:path';
import { Readable } from 'node:stream';
import { StorageService } from './storage.service';

/**
 * Dev/self-hosted driver. Files live under STORAGE_DIR and are served by
 * FilesController using an HMAC signature + expiry, mirroring how S3 presigning
 * behaves in production so the frontend code is identical in both environments.
 */
@Injectable()
export class LocalDiskStorage extends StorageService {
  private readonly root: string;
  private readonly secret: string;
  private readonly publicUrl: string;

  constructor(config: ConfigService) {
    super();
    this.root = resolve(config.get('STORAGE_DIR', './storage'));
    this.secret = config.getOrThrow<string>('JWT_SECRET');
    this.publicUrl = config
      .get('PUBLIC_URL', 'http://localhost:3000')
      .replace(/\/$/, '');
  }

  /** Guards against traversal: the resolved path must stay inside root. */
  private safePath(key: string): string {
    const full = resolve(join(this.root, key));
    if (full !== this.root && !full.startsWith(this.root + sep)) {
      throw new NotFoundException('Invalid file key');
    }
    return full;
  }

  async put(key: string, body: Buffer): Promise<void> {
    const path = this.safePath(key);
    await mkdir(dirname(path), { recursive: true });
    await writeFile(path, body);
  }

  sign(key: string, expires: number): string {
    return createHmac('sha256', this.secret)
      .update(`${key}:${expires}`)
      .digest('hex');
  }

  verify(key: string, expires: number, signature: string): boolean {
    if (!Number.isFinite(expires) || expires * 1000 < Date.now()) return false;
    const expected = Buffer.from(this.sign(key, expires));
    const given = Buffer.from(signature ?? '');
    return expected.length === given.length && timingSafeEqual(expected, given);
  }

  getSignedUrl(key: string, expiresInSeconds = 900): Promise<string> {
    const expires = Math.floor(Date.now() / 1000) + expiresInSeconds;
    const sig = this.sign(key, expires);
    const url = `${this.publicUrl}/api/files/${key}?expires=${expires}&signature=${sig}`;
    return Promise.resolve(url);
  }

  getStream(key: string): Promise<Readable> {
    return Promise.resolve(createReadStream(this.safePath(key)));
  }

  async delete(key: string): Promise<void> {
    await rm(this.safePath(key), { force: true });
  }
}

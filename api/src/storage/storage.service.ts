import { Readable } from 'node:stream';

/**
 * Patient documents are private health records. Implementations must never expose
 * a permanently public URL — access is always via short-lived signed URLs.
 */
export abstract class StorageService {
  abstract put(
    key: string,
    body: Buffer,
    contentType: string,
  ): Promise<void>;

  /** Short-lived URL a browser can fetch without an Authorization header. */
  abstract getSignedUrl(key: string, expiresInSeconds?: number): Promise<string>;

  abstract getStream(key: string): Promise<Readable>;

  abstract delete(key: string): Promise<void>;
}

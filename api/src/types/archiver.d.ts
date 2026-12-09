/**
 * The slice of archiver 5 that the monthly ZIP uses. archiver comes in with
 * exceljs; it is typed here rather than by adding @types/archiver.
 */
declare module 'archiver' {
  import type { EventEmitter } from 'node:events';
  import type { Readable, Writable } from 'node:stream';

  interface Archiver extends EventEmitter {
    pipe<T extends Writable>(destination: T): T;
    append(source: Readable | Buffer | string, data: { name: string }): this;
    finalize(): Promise<void>;
    abort(): this;
    on(event: 'warning' | 'error', listener: (error: Error) => void): this;
    on(event: string, listener: (...args: unknown[]) => void): this;
  }

  function archiver(
    format: 'zip',
    options?: { store?: boolean; zlib?: { level?: number } },
  ): Archiver;

  export default archiver;
}

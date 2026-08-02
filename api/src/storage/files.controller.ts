import {
  Controller,
  Get,
  NotFoundException,
  Param,
  Query,
  Res,
  UnauthorizedException,
} from '@nestjs/common';
import type { Response } from 'express';
import { LocalDiskStorage } from './local-disk.storage';

/**
 * Serves locally-stored files for the LocalDiskStorage driver. Deliberately has
 * no JwtAuthGuard: the HMAC signature + expiry in the query string IS the
 * credential, so <img>/<audio> tags work without an Authorization header.
 * In production the S3 driver presigns directly and this route is unused.
 */
@Controller('files')
export class FilesController {
  constructor(private readonly storage: LocalDiskStorage) {}

  @Get('*key')
  async serve(
    @Param('key') key: string | string[],
    @Query('expires') expires: string,
    @Query('signature') signature: string,
    @Res() res: Response,
  ) {
    const path = Array.isArray(key) ? key.join('/') : key;
    if (!this.storage.verify(path, Number(expires), signature)) {
      throw new UnauthorizedException('Invalid or expired file link');
    }
    try {
      const stream = await this.storage.getStream(path);
      stream.on('error', () => res.status(404).end());
      res.setHeader('Cache-Control', 'private, max-age=300');
      stream.pipe(res);
    } catch {
      throw new NotFoundException('File not found');
    }
  }
}

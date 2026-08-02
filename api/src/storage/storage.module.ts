import { Global, Module } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { FilesController } from './files.controller';
import { LocalDiskStorage } from './local-disk.storage';
import { S3Storage } from './s3.storage';
import { StorageService } from './storage.service';

/** STORAGE_DRIVER=s3 in production, local disk everywhere else. */
@Global()
@Module({
  controllers: [FilesController],
  providers: [
    LocalDiskStorage,
    {
      provide: StorageService,
      inject: [ConfigService, LocalDiskStorage],
      useFactory: (config: ConfigService, local: LocalDiskStorage) =>
        config.get('STORAGE_DRIVER') === 's3' ? new S3Storage(config) : local,
    },
  ],
  exports: [StorageService, LocalDiskStorage],
})
export class StorageModule {}

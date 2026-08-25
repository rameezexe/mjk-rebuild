import { Module } from '@nestjs/common';
import { ConfigModule } from '@nestjs/config';
import { AuthModule } from './auth/auth.module';
import { CommonModule } from './common/common.module';
import { DevModule } from './dev/dev.module';
import { FacilitiesModule } from './facilities/facilities.module';
import { PrismaModule } from './prisma/prisma.module';
import { RegionsModule } from './regions/regions.module';
import { StorageModule } from './storage/storage.module';
import { TransportModule } from './transport/transport.module';
import { UsersModule } from './users/users.module';

@Module({
  imports: [
    ConfigModule.forRoot({ isGlobal: true }),
    PrismaModule,
    CommonModule,
    AuthModule,
    UsersModule,
    RegionsModule,
    StorageModule,
    FacilitiesModule,
    TransportModule,
    DevModule,
  ],
})
export class AppModule {}

import { Global, Module } from '@nestjs/common';

/// Global home for cross-cutting helpers (the `Actor` type, pipes, date utils).
/// Nothing to provide right now, but kept so shared providers have a home.
@Global()
@Module({})
export class CommonModule {}

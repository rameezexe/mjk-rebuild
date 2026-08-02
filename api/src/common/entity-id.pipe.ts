import { BadRequestException, Injectable, PipeTransform } from '@nestjs/common';

/**
 * Entity ids are UUIDs for anything this system created, but records migrated
 * from Firestore keep their original 20-character auto-ids (e.g. "qKOQ1DNduIiD4SYlXOoZ").
 * ParseUUIDPipe rejects those, which made every migrated document and task
 * unopenable. Validate shape and length instead of assuming UUID.
 */
@Injectable()
export class EntityIdPipe implements PipeTransform<string, string> {
  transform(value: string): string {
    const id = (value ?? '').trim();
    if (!/^[A-Za-z0-9_-]{16,64}$/.test(id)) {
      throw new BadRequestException('Invalid id');
    }
    return id;
  }
}

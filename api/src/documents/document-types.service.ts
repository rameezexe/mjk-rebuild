import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';

/** Old Firestore had two parallel type lists (Types, Types2) — kept as group 1/2. */
@Injectable()
export class DocumentTypesService {
  constructor(private readonly prisma: PrismaService) {}

  findAll() {
    return this.prisma.documentType.findMany({
      orderBy: [{ group: 'asc' }, { name: 'asc' }],
      include: { _count: { select: { documents: true } } },
    });
  }

  async create(name: string, group: number) {
    const existing = await this.prisma.documentType.findUnique({
      where: { name_group: { name, group } },
    });
    if (existing) throw new ConflictException('Type already exists');
    return this.prisma.documentType.create({ data: { name, group } });
  }

  async rename(id: number, name: string) {
    await this.ensureExists(id);
    return this.prisma.documentType.update({ where: { id }, data: { name } });
  }

  async remove(id: number) {
    await this.ensureExists(id);
    await this.prisma.documentType.delete({ where: { id } });
    return { deleted: true };
  }

  private async ensureExists(id: number) {
    const type = await this.prisma.documentType.findUnique({ where: { id } });
    if (!type) throw new NotFoundException('Document type not found');
  }
}

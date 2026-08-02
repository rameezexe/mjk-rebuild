import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { toUtcDateOnly } from '../common/date.util';
import { PrismaService } from '../prisma/prisma.service';
import type { Actor } from '../documents/documents.service';
import type { Prisma } from '../../generated/prisma/client';
import type { CreateTaskDto, TaskQueryDto, UpdateTaskDto } from './dto/task.dto';

const TASK_INCLUDE = {
  user: { select: { id: true, name: true, email: true } },
} satisfies Prisma.TaskInclude;

@Injectable()
export class TasksService {
  constructor(private readonly prisma: PrismaService) {}

  async list(q: TaskQueryDto, actor: Actor) {
    const where: Prisma.TaskWhereInput = {};

    // Staff only ever see tasks assigned to them.
    if (actor.role === 'ADMIN') {
      if (q.userId) where.userId = q.userId;
    } else {
      where.userId = actor.id;
    }
    if (q.isDone !== undefined) where.isDone = q.isDone;

    return this.prisma.task.findMany({
      where,
      orderBy: [{ isDone: 'asc' }, { dueDate: 'asc' }, { createdAt: 'desc' }],
      include: TASK_INCLUDE,
    });
  }

  async create(dto: CreateTaskDto, actorId: string) {
    const user = await this.prisma.user.findUnique({
      where: { id: dto.userId },
    });
    if (!user) throw new BadRequestException('Assignee not found');

    const task = await this.prisma.task.create({
      data: {
        userId: dto.userId,
        name: dto.name,
        description: dto.description,
        dueDate: toUtcDateOnly(dto.dueDate),
      },
      include: TASK_INCLUDE,
    });
    await this.audit(actorId, 'task.create', task.id, { userId: dto.userId });
    return task;
  }

  async update(id: string, dto: UpdateTaskDto, actor: Actor) {
    const task = await this.prisma.task.findUnique({ where: { id } });
    if (!task) throw new NotFoundException('Task not found');

    // Assignees may tick their own task off; only admins may re-word or reassign it.
    // Check for *defined* values rather than key count: with ES2022+ class fields,
    // every declared DTO property exists as an own key (set to undefined).
    const { isDone, ...otherFields } = dto;
    const onlyToggling =
      isDone !== undefined &&
      Object.values(otherFields).every((v) => v === undefined);
    if (actor.role !== 'ADMIN' && !(task.userId === actor.id && onlyToggling)) {
      throw new ForbiddenException(
        'You may only mark your own tasks done or not done',
      );
    }

    const { dueDate, ...fields } = dto;
    const updated = await this.prisma.task.update({
      where: { id },
      data: { ...fields, ...(dueDate ? { dueDate: toUtcDateOnly(dueDate) } : {}) },
      include: TASK_INCLUDE,
    });
    await this.audit(actor.id, 'task.update', id, { ...dto });
    return updated;
  }

  async remove(id: string, actorId: string) {
    const task = await this.prisma.task.findUnique({ where: { id } });
    if (!task) throw new NotFoundException('Task not found');
    await this.prisma.task.delete({ where: { id } });
    await this.audit(actorId, 'task.delete', id);
    return { deleted: true };
  }

  private audit(
    actorId: string,
    action: string,
    entityId: string,
    detail?: object,
  ) {
    return this.prisma.auditLog.create({
      data: { actorId, action, entity: 'task', entityId, detail },
    });
  }
}

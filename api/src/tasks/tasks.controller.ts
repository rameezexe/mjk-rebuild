import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Patch,
  Post,
  Query,
  Req,
  UseGuards,
} from '@nestjs/common';
import { EntityIdPipe } from '../common/entity-id.pipe';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import type { Actor } from '../documents/documents.service';
import { CreateTaskDto, TaskQueryDto, UpdateTaskDto } from './dto/task.dto';
import { TasksService } from './tasks.service';

interface AuthedRequest {
  user: Actor;
}

@Controller('tasks')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF') // couriers use the Transport app only — no patient access
export class TasksController {
  constructor(private readonly tasks: TasksService) {}

  @Get()
  list(@Query() query: TaskQueryDto, @Req() req: AuthedRequest) {
    return this.tasks.list(query, req.user);
  }

  @Post()
  @Roles('ADMIN')
  create(@Body() dto: CreateTaskDto, @Req() req: AuthedRequest) {
    return this.tasks.create(dto, req.user.id);
  }

  @Patch(':id')
  update(
    @Param('id', EntityIdPipe) id: string,
    @Body() dto: UpdateTaskDto,
    @Req() req: AuthedRequest,
  ) {
    return this.tasks.update(id, dto, req.user);
  }

  @Delete(':id')
  @Roles('ADMIN')
  remove(@Param('id', EntityIdPipe) id: string, @Req() req: AuthedRequest) {
    return this.tasks.remove(id, req.user.id);
  }
}

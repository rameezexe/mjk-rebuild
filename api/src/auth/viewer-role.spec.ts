import { RequestMethod } from '@nestjs/common';
import { METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { ROLES_KEY } from './guards';
import { DevController } from '../dev/dev.controller';
import { FacilitiesController } from '../facilities/facilities.controller';
import { RegionsController } from '../regions/regions.controller';
import { GeographyController } from '../transport/geography.controller';
import { MastersController } from '../transport/masters.controller';
import { TransportController } from '../transport/transport.controller';
import { UsersController } from '../users/users.controller';

// Only the route decorators are read; the generated Prisma client does not load
// under jest, and nothing here touches the database.
jest.mock('../prisma/prisma.service', () => ({ PrismaService: class {} }));

/**
 * VIEWER is the read-only partner account (Share India). It must reach exactly
 * these routes and nothing else -- above all, never a write. A new route that
 * opens to VIEWER, on purpose or by a careless class-level @Roles, fails here.
 *
 * Every role-guarded controller is listed. auth and files are left out: auth
 * has no role guard (login, /me), and files is authorised by its signature.
 */
const VIEWER_ROUTES = [
  'GET transport/samples',
  'GET transport/samples/by-qr/:qrCode',
  'GET transport/samples/:id',
  'GET transport/photo-url',
  'GET transport/dashboard',
].sort();

const CONTROLLERS = [
  DevController,
  FacilitiesController,
  RegionsController,
  GeographyController,
  MastersController,
  TransportController,
  UsersController,
];

function routesFor(role: string): string[] {
  const out: string[] = [];
  for (const ctrl of CONTROLLERS) {
    const base = Reflect.getMetadata(PATH_METADATA, ctrl) as string;
    const classRoles = Reflect.getMetadata(ROLES_KEY, ctrl) as
      string[] | undefined;
    const proto = ctrl.prototype as unknown as Record<string, unknown>;
    for (const name of Object.getOwnPropertyNames(proto)) {
      const handler = proto[name];
      if (name === 'constructor' || typeof handler !== 'function') continue;
      const path = Reflect.getMetadata(PATH_METADATA, handler) as
        string | undefined;
      if (path === undefined) continue;
      const method = Reflect.getMetadata(
        METHOD_METADATA,
        handler,
      ) as RequestMethod;
      const roles =
        (Reflect.getMetadata(ROLES_KEY, handler) as string[] | undefined) ??
        classRoles;
      // No roles on a guarded controller means "any signed-in user" -- which
      // would include VIEWER, so that must never happen silently.
      if (!roles?.length || roles.includes(role)) {
        const full = [base, path].filter((p) => p && p !== '/').join('/');
        out.push(`${RequestMethod[method]} ${full}`);
      }
    }
  }
  return out.sort();
}

describe('VIEWER role', () => {
  it('reaches only the read routes it is meant to', () => {
    expect(routesFor('VIEWER')).toEqual(VIEWER_ROUTES);
  });

  it('reaches no write route', () => {
    expect(routesFor('VIEWER').filter((r) => !r.startsWith('GET '))).toEqual(
      [],
    );
  });
});

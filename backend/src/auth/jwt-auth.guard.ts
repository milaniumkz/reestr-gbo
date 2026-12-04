import {IDENTITY_SETTING,isInspectorSubject,identityEnabledFor,hasInspectorMembership,inspectorCreationRequest} from '../identity/identity-policy';
import {accountContext} from '../observability/account-context';
import { CanActivate, ExecutionContext, Injectable, InternalServerErrorException, UnauthorizedException, ForbiddenException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { Reflector } from '@nestjs/core';
import { JwtService } from '@nestjs/jwt';
import { RequestUser } from '../common/current-user';
import { IS_PUBLIC_KEY } from '../common/public.decorator';
import { PrismaService } from '../prisma/prisma.service';

@Injectable()
export class JwtAuthGuard implements CanActivate {
  constructor(
    private readonly jwt: JwtService,
    private readonly config: ConfigService,
    private readonly reflector: Reflector,
    private readonly prisma: PrismaService,
  ) {}

  async canActivate(context: ExecutionContext) {
    const isPublic = this.reflector.getAllAndOverride<boolean>(IS_PUBLIC_KEY, [
      context.getHandler(),
      context.getClass(),
    ]);
    if (isPublic) return true;

    const request = context.switchToHttp().getRequest<{ headers: Record<string, string>; originalUrl?:string; url?:string; method?:string; params?:Record<string,string>; user?: RequestUser }>();
    const header = request.headers.authorization ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : '';
    if (!token) throw new UnauthorizedException();
    const user = await this.verifyToken(token);
    if (!user.sid || user.scope !== 'session') throw new UnauthorizedException();
    const session = await this.prisma.session.findUnique({
      where: { id: user.sid },
      select: { identityVerifiedAt:true, expiresAt: true, revokedAt: true, user: {select:{id:true,phone:true,isBlocked:true,mustChangePassword:true,passwordVersion:true,memberships:{select:{role:true}},roles:{select:{role:true}}}} },
    });
    if(session&&session.user.id===user.sub){accountContext({actorId:user.sub,sessionId:user.sid,verified:false,reasonCode:session.revokedAt?'session_revoked':session.expiresAt<=new Date()?'session_expired':session.user.isBlocked?'account_blocked':session.user.mustChangePassword?'password_change_required':session.user.passwordVersion!==user.pv?'session_version_changed':undefined});}
    if (!session || session.revokedAt || session.expiresAt <= new Date() || session.user.id !== user.sub || session.user.isBlocked || session.user.mustChangePassword || session.user.passwordVersion !== user.pv) {
      throw new UnauthorizedException();
    }
    accountContext({actorId:user.sub,sessionId:user.sid,verified:true});
    const path=(request.originalUrl??request.url??'').split('?')[0].replace(/\/+$/,'').toLowerCase();
    const identityAllowed=path.startsWith('/api/v1/auth/identity/')||['/api/v1/auth/me','/api/v1/auth/logout','/api/v1/auth/password/update'].includes(path);
    const inspectorCapable=hasInspectorMembership(session.user);
    let inspectorAction=inspectorCapable&&(request.headers['x-inspection-workspace']==='inspector'||inspectorCreationRequest(request.method??'',path));
    // Shared photo/data endpoints remain available to quality reviewers. A
    // inspector editing any organization draft must verify even with mixed roles.
    const edit=path.match(/^\/api\/v1\/inspections\/([^/]+)\/(?:photos(?:\/[^/]+\/rotate)?|data|status|location\/resolve)$/);
    if(!identityAllowed&&!session.identityVerifiedAt&&inspectorCapable&&edit&&['POST','PATCH'].includes(request.method??'')) {
      const editId=request.params?.id??edit[1];
      const inspection=/^[a-f0-9-]{36}$/i.test(editId) ? await this.prisma.inspection.findUnique({where:{id:editId},select:{createdById:true,status:true}}) : null;
      if(inspection&&['draft','rejected'].includes(inspection.status))inspectorAction=true;
    }
    if(!identityAllowed&&!session.identityVerifiedAt&&(isInspectorSubject(session.user)||inspectorAction)) {
      const enabled=identityEnabledFor((await this.prisma.technicalSetting.findUnique({where:{key:IDENTITY_SETTING}}))?.value,user.sub);
      if(enabled)throw new ForbiddenException({code:'INSPECTOR_IDENTITY_REQUIRED',message:'Пройдите видеоидентификацию перед работой с инспекциями'});
    }
    request.user = {...user,phone:session.user.phone,roles:session.user.roles.map(item=>item.role)};
    return true;
  }

  private jwtSecret() {
    const value = this.config.get<string>('JWT_ACCESS_SECRET');
    if (!value || value.startsWith('replace_') || value.startsWith('dev_')) {
      throw new InternalServerErrorException('JWT_ACCESS_SECRET is not configured');
    }
    return value;
  }

  private async verifyToken(token: string) {
    try {
      return await this.jwt.verifyAsync<RequestUser>(token, {
        secret: this.jwtSecret(),
      });
    } catch (error) {
      if (error instanceof InternalServerErrorException) throw error;
      throw new UnauthorizedException();
    }
  }
}

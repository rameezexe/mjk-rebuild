import {
  Body,
  Controller,
  Get,
  Param,
  Post,
  Req,
  UseGuards,
} from '@nestjs/common';
import { AuthService } from './auth.service';
import {
  ForgotPasswordDto,
  LoginDto,
  RegisterDto,
  ResendOtpDto,
  ResetPasswordDto,
  SetPasswordDto,
  VerifyEmailDto,
} from './dto/auth.dto';
import { JwtAuthGuard } from './guards';
import { PasswordService } from './password.service';

@Controller('auth')
export class AuthController {
  constructor(
    private readonly auth: AuthService,
    private readonly passwords: PasswordService,
  ) {}

  @Post('register')
  register(@Body() dto: RegisterDto) {
    return this.auth.register(dto);
  }

  @Post('login')
  login(@Body() dto: LoginDto) {
    return this.auth.login(dto);
  }

  /** Confirms the 6-digit registration code. */
  @Post('verify-email')
  verifyEmail(@Body() dto: VerifyEmailDto) {
    return this.auth.verifyEmail(dto.email, dto.code);
  }

  /** Re-sends a verification or reset code. */
  @Post('resend-otp')
  resendOtp(@Body() dto: ResendOtpDto) {
    return this.auth.resendOtp(dto.email, dto.purpose);
  }

  /** App forgot-password: emails a reset code. */
  @Post('forgot-password-otp')
  forgotPasswordOtp(@Body() dto: ForgotPasswordDto) {
    return this.auth.requestResetOtp(dto.email);
  }

  /** App forgot-password: verifies the code and sets a new password. */
  @Post('reset-password')
  resetPassword(@Body() dto: ResetPasswordDto) {
    return this.auth.resetPassword(dto.email, dto.code, dto.password);
  }

  /** Web admin link-based reset (kept for the admin panel). */
  @Post('forgot-password')
  forgotPassword(@Body() dto: ForgotPasswordDto) {
    return this.passwords.requestReset(dto.email);
  }

  /** Lets the set-password page name the account before the user commits. */
  @Get('password-token/:token')
  inspectToken(@Param('token') token: string) {
    return this.passwords.inspect(token);
  }

  @Post('set-password')
  setPassword(@Body() dto: SetPasswordDto) {
    return this.passwords.setPassword(dto.token, dto.password);
  }

  @Get('me')
  @UseGuards(JwtAuthGuard)
  me(@Req() req: { user: { id: string } }) {
    return this.auth.me(req.user.id);
  }
}

import {
  IsEmail,
  IsIn,
  IsString,
  IsStrongPassword,
  Length,
  MinLength,
} from 'class-validator';

/** 8+ chars with an upper, a lower, a number and a symbol. */
const STRONG = {
  minLength: 8,
  minLowercase: 1,
  minUppercase: 1,
  minNumbers: 1,
  minSymbols: 1,
};
const STRONG_MESSAGE =
  'Password must be at least 8 characters and include an uppercase letter, a lowercase letter, a number and a symbol.';

export class RegisterDto {
  @IsString()
  @MinLength(2)
  name: string;

  @IsEmail()
  email: string;

  @IsStrongPassword(STRONG, { message: STRONG_MESSAGE })
  password: string;
}

export class LoginDto {
  @IsEmail()
  email: string;

  @IsString()
  password: string;
}

export class ForgotPasswordDto {
  @IsEmail()
  email: string;
}

export class SetPasswordDto {
  @IsString()
  token: string;

  @IsStrongPassword(STRONG, { message: STRONG_MESSAGE })
  password: string;
}

/** A 6-digit email code. */
export class VerifyEmailDto {
  @IsEmail()
  email: string;

  @IsString()
  @Length(6, 6)
  code: string;
}

export class ResendOtpDto {
  @IsEmail()
  email: string;

  @IsIn(['VERIFY_EMAIL', 'RESET'])
  purpose: 'VERIFY_EMAIL' | 'RESET';
}

/** OTP-based password reset from the mobile app. */
export class ResetPasswordDto {
  @IsEmail()
  email: string;

  @IsString()
  @Length(6, 6)
  code: string;

  @IsStrongPassword(STRONG, { message: STRONG_MESSAGE })
  password: string;
}

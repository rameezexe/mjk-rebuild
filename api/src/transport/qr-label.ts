import { randomInt } from 'node:crypto';

/**
 * The sample label format: `MJK-XXXXXXXX-C`.
 *
 * Two things the NGO asked for, and one they cannot have.
 *
 * **Meaningless to strangers.** The code carries no patient name, no Nikshay
 * id, no URL — nothing that leaks or opens. Anyone scanning a sticker with a
 * phone camera sees `MJK-7QF3K9XB-M` and learns nothing. The patient behind it
 * is only reachable through this API, which needs a login.
 *
 * **Refuses foreign codes.** The last character is a checksum over the other
 * eight, so a random QR — a food packet, a UPI code, a courier's own parcel —
 * fails the check offline, with no database lookup and no signal. The app can
 * tell a courier "this is not an MJK label" instantly.
 *
 * **What is impossible:** a QR that only our app can read. A QR code is text
 * drawn as squares; every camera app decodes it. There is no key to withhold.
 * Opacity is the achievable half of that wish, and it is the half that matters
 * — the point was never that nobody can read the sticker, it is that reading it
 * tells them nothing about a TB patient.
 */

/**
 * Crockford base32: no I, L, O or U. The first three are unreadable next to 1
 * and 0 on a smudged thermal label, and dropping U keeps accidental words out
 * of the codes.
 */
const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const BODY_LENGTH = 8;

/** `MJK-` + 8 body characters + `-` + 1 check character. */
export const LABEL_PATTERN = /^MJK-[0-9A-HJKMNP-TV-Z]{8}-[0-9A-HJKMNP-TV-Z]$/;

const checkChar = (body: string): string => {
  let sum = 0;
  for (const c of body) sum += ALPHABET.indexOf(c);
  return ALPHABET[sum % ALPHABET.length];
};

/**
 * True when this string is one of our labels.
 *
 * Case-insensitive on the way in — some scanners upper-case, and a courier
 * typing a code by hand should not have to care.
 */
export const isMjkLabel = (code: string): boolean => {
  const v = code.trim().toUpperCase();
  if (!LABEL_PATTERN.test(v)) return false;
  // MJK-  =0..3, body =4..11, '-' =12, check =13
  return v[13] === checkChar(v.slice(4, 12));
};

/** Normalised form to store and compare against. */
export const normaliseLabel = (code: string): string => code.trim().toUpperCase();

/**
 * A fresh label for printing.
 *
 * 32^8 is about a thousand billion combinations, so two rolls colliding is not
 * a practical concern; the unique index on `Sample.qrCode` is the backstop if
 * it ever happens.
 */
export const mintLabel = (): string => {
  let body = '';
  for (let i = 0; i < BODY_LENGTH; i++) {
    body += ALPHABET[randomInt(ALPHABET.length)];
  }
  return `MJK-${body}-${checkChar(body)}`;
};

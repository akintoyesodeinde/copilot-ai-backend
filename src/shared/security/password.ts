import crypto from 'node:crypto';

const SCRYPT_N = 16_384;
const SCRYPT_R = 8;
const SCRYPT_P = 1;
const KEY_LENGTH = 64;
const SALT_BYTES = 16;
const MAX_MEM = 64 * 1024 * 1024;

function deriveScryptKey(
  plainPassword: string,
  salt: string,
  keyLength: number,
  N: number,
  r: number,
  p: number,
): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    crypto.scrypt(plainPassword, salt, keyLength, { N, r, p, maxmem: MAX_MEM }, (err, derived) => {
      if (err) {
        reject(err);
      } else {
        resolve(derived);
      }
    });
  });
}

export async function hashPassword(plainPassword: string): Promise<string> {
  const salt = crypto.randomBytes(SALT_BYTES).toString('base64url');
  const derived = await deriveScryptKey(
    plainPassword,
    salt,
    KEY_LENGTH,
    SCRYPT_N,
    SCRYPT_R,
    SCRYPT_P,
  );
  return `$scrypt$n=${SCRYPT_N},r=${SCRYPT_R},p=${SCRYPT_P}$${salt}$${derived.toString('base64url')}`;
}

export async function verifyPassword(hash: string, plainPassword: string): Promise<boolean> {
  try {
    const parts = hash.split('$');
    if (parts.length !== 5 || parts[1] !== 'scrypt') {
      return false;
    }

    const params = new Map<string, number>();
    for (const pair of (parts[2] ?? '').split(',')) {
      const [key, value] = pair.split('=');
      if (key && value) {
        const parsed = Number.parseInt(value, 10);
        if (Number.isFinite(parsed) && parsed > 0) {
          params.set(key, parsed);
        }
      }
    }

    const N = params.get('n') ?? SCRYPT_N;
    const r = params.get('r') ?? SCRYPT_R;
    const p = params.get('p') ?? SCRYPT_P;
    const salt = parts[3] ?? '';
    const stored = Buffer.from(parts[4] ?? '', 'base64url');

    if (!salt || stored.length === 0) {
      return false;
    }

    const derived = await deriveScryptKey(plainPassword, salt, stored.length, N, r, p);
    return derived.length === stored.length && crypto.timingSafeEqual(derived, stored);
  } catch {
    return false;
  }
}

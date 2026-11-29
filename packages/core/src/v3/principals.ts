import { createHash, createPublicKey, generateKeyPairSync, sign, verify, type KeyObject } from 'node:crypto';
import { userInfo } from 'node:os';

export const WAZIR_PRINCIPAL_IDS = ['wazir-gov', 'wazir-orch', 'wazir-ver'] as const;
export type WazirPrincipalId = typeof WAZIR_PRINCIPAL_IDS[number];

/** Provision these as separate, non-root OS accounts; never share private keys. */
export interface PrincipalIdentity {
  readonly principalId: WazirPrincipalId;
  readonly osUser: WazirPrincipalId;
  readonly uid: number;
  readonly keyId: string;
  readonly publicKeyPem: string;
}

export function principalKeyId(publicKey: KeyObject): string {
  return `sha256:${createHash('sha256').update(publicKey.export({ type: 'spki', format: 'der' })).digest('hex')}`;
}

/** Private key stays in the owning process. Only identity may cross an IPC boundary. */
export class WazirPrincipal {
  readonly identity: PrincipalIdentity;
  #privateKey: KeyObject;

  constructor(principalId: WazirPrincipalId, uid: number, privateKey: KeyObject) {
    if (!WAZIR_PRINCIPAL_IDS.includes(principalId) || !Number.isSafeInteger(uid) || uid <= 0) {
      throw new Error('Principal requires a named, non-root OS user');
    }
    if (privateKey.type !== 'private' || privateKey.asymmetricKeyType !== 'ed25519') {
      throw new Error('Principal requires an Ed25519 private key');
    }
    this.#privateKey = privateKey;
    const publicKey = createPublicKey(privateKey);
    this.identity = Object.freeze({ principalId, osUser: principalId, uid,
      keyId: principalKeyId(publicKey), publicKeyPem: publicKey.export({ type: 'spki', format: 'pem' }).toString() });
  }

  sign(data: Uint8Array): string {
    return sign(null, data, this.#privateKey).toString('base64');
  }

  assertCurrentProcess(): void {
    assertPrincipalProcess(this.identity);
  }
}

/** For provisioning/tests. Production can import an owner-only PKCS8 key into the constructor. */
export function createPrincipal(principalId: WazirPrincipalId, uid: number): WazirPrincipal {
  return new WazirPrincipal(principalId, uid, generateKeyPairSync('ed25519').privateKey);
}

export function assertPrincipalProcess(identity: PrincipalIdentity): void {
  if (!process.getuid || !process.geteuid || process.getuid() !== identity.uid ||
      process.geteuid() !== identity.uid || userInfo().username !== identity.osUser) {
    throw new Error(`Process must run as OS user ${identity.osUser} (uid ${identity.uid})`);
  }
}

export function assertPrincipalSeparation(identities: readonly PrincipalIdentity[]): void {
  if (identities.length !== 3 || WAZIR_PRINCIPAL_IDS.some(id => !identities.some(p => p.principalId === id))) {
    throw new Error('All three Wazir principals are required');
  }
  for (const p of identities) {
    const key = createPublicKey(p.publicKeyPem);
    if (p.osUser !== p.principalId || !Number.isSafeInteger(p.uid) || p.uid <= 0 ||
        key.asymmetricKeyType !== 'ed25519' || p.keyId !== principalKeyId(key)) {
      throw new Error('Invalid principal identity');
    }
  }
  if (new Set(identities.map(p => p.uid)).size !== 3 || new Set(identities.map(p => p.keyId)).size !== 3) {
    throw new Error('Principals must have distinct OS users and Ed25519 keys');
  }
}

/** Reject permissive Buffer decoding, while accepting both DSSE base64 alphabets. */
export function decodeBase64(value: string): Buffer {
  if (typeof value !== 'string' || !/^[A-Za-z0-9+/_-]*={0,2}$/.test(value)) throw new Error('Invalid base64');
  const bytes = Buffer.from(value, 'base64');
  const normalized = value.replace(/-/g, '+').replace(/_/g, '/');
  if (bytes.toString('base64').replace(/=+$/, '') !== normalized.replace(/=+$/, '') ||
      (value.includes('=') && value.length % 4 !== 0)) throw new Error('Invalid base64');
  return bytes;
}

export function verifyPrincipalSignature(identity: PrincipalIdentity, data: Uint8Array, signature: string): boolean {
  try {
    const key = createPublicKey(identity.publicKeyPem);
    return key.asymmetricKeyType === 'ed25519' && identity.keyId === principalKeyId(key) &&
      verify(null, data, key, decodeBase64(signature));
  } catch { return false; }
}

/** Deterministic serialization of JSON values only; reject lossy/non-JSON inputs. */
export function v3CanonicalJson(value: unknown): string {
  if (value === null || typeof value === 'string' || typeof value === 'boolean') return JSON.stringify(value);
  if (typeof value === 'number' && Number.isFinite(value)) return JSON.stringify(value);
  if (Array.isArray(value)) {
    if (Object.keys(value).length !== value.length) throw new Error('Sparse JSON array');
    return `[${value.map(v3CanonicalJson).join(',')}]`;
  }
  if (typeof value === 'object' && value && (Object.getPrototypeOf(value) === Object.prototype || Object.getPrototypeOf(value) === null)) {
    return `{${Object.keys(value).sort().map(k => `${JSON.stringify(k)}:${v3CanonicalJson((value as Record<string, unknown>)[k])}`).join(',')}}`;
  }
  throw new Error('Expected a finite JSON value');
}

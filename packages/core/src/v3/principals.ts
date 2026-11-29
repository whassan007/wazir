import { createHash, createPublicKey, generateKeyPairSync, randomUUID, sign, timingSafeEqual, verify, type KeyObject } from 'node:crypto';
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

export function isTailscaleIpv4(ip: string): boolean {
  const parts = ip.split('.');
  if (parts.length !== 4) return false;
  const nums = parts.map(p => (/^\d+$/.test(p) ? Number(p) : -1));
  if (nums.some(n => n < 0 || n > 255)) return false;
  return nums[0] === 100 && nums[1] >= 64 && nums[1] <= 127;
}

/**
 * Only loopback (127.0.0.1 / localhost) or Tailscale CGNAT (100.64.0.0/10) bind addresses
 * are permitted for V3 daemons and Rekor. Wildcard 0.0.0.0 / :: / * are always rejected.
 */
export function assertAllowedBindHost(host: string): string {
  const trimmed = typeof host === 'string' ? host.trim() : '';
  if (!trimmed || trimmed === '0.0.0.0' || trimmed === '::' || trimmed === '*') {
    throw new Error(`Refusing to bind V3 daemon to non-loopback/non-Tailscale host: ${host}`);
  }
  if (trimmed === '127.0.0.1' || trimmed === 'localhost' || isTailscaleIpv4(trimmed)) {
    return trimmed;
  }
  throw new Error(`Refusing to bind V3 daemon to non-loopback/non-Tailscale host: ${host}`);
}

function headerValue(headers: Record<string, string | string[] | undefined>, name: string): string | undefined {
  const lower = name.toLowerCase();
  for (const [k, v] of Object.entries(headers)) {
    if (k.toLowerCase() === lower) {
      return Array.isArray(v) ? v[0] : v;
    }
  }
  return undefined;
}

function httpAuthPayload(method: string, pathWithQuery: string, timestamp: string, nonce: string, rawBody: string): Buffer {
  const bodyHash = createHash('sha256').update(rawBody, 'utf8').digest('hex');
  return Buffer.from(`WazirHttpAuth/v3\n${method.toUpperCase()}\n${pathWithQuery}\n${timestamp}\n${nonce}\n${bodyHash}`);
}

export function signPrincipalHttpRequest(
  principal: WazirPrincipal,
  method: string,
  pathWithQuery: string,
  rawBody = '',
  now = Date.now(),
  nonce = randomUUID(),
): Record<string, string> {
  const timestamp = String(now);
  const signature = principal.sign(httpAuthPayload(method, pathWithQuery, timestamp, nonce, rawBody));
  return {
    'x-wazir-principal': principal.identity.principalId,
    'x-wazir-key-id': principal.identity.keyId,
    'x-wazir-timestamp': timestamp,
    'x-wazir-nonce': nonce,
    'x-wazir-signature': signature,
  };
}

export function verifyPrincipalHttpRequest(options: {
  method: string;
  pathWithQuery: string;
  rawBody: string;
  headers: Record<string, string | string[] | undefined>;
  principals: readonly PrincipalIdentity[];
  allowedCallers?: readonly WazirPrincipalId[];
  now?: number;
  maxSkewMs?: number;
}): PrincipalIdentity {
  const principalId = headerValue(options.headers, 'x-wazir-principal') as WazirPrincipalId | undefined;
  const keyId = headerValue(options.headers, 'x-wazir-key-id');
  const timestamp = headerValue(options.headers, 'x-wazir-timestamp');
  const nonce = headerValue(options.headers, 'x-wazir-nonce');
  const signature = headerValue(options.headers, 'x-wazir-signature');
  if (!principalId || !keyId || !timestamp || !nonce || !signature) {
    throw new Error('Unauthorized principal request: missing authentication headers');
  }
  if (options.allowedCallers && !options.allowedCallers.includes(principalId)) {
    throw new Error(`Unauthorized principal request: ${principalId} is not permitted`);
  }
  const identity = options.principals.find(p => p.principalId === principalId);
  if (!identity || identity.keyId !== keyId) {
    throw new Error('Unauthorized principal request: unknown principal or keyId mismatch');
  }
  const ts = Number(timestamp);
  const now = options.now ?? Date.now();
  const maxSkewMs = options.maxSkewMs ?? 60_000;
  if (!Number.isSafeInteger(ts) || Math.abs(now - ts) > maxSkewMs) {
    throw new Error('Unauthorized principal request: stale or invalid timestamp');
  }
  const payload = httpAuthPayload(options.method, options.pathWithQuery, timestamp, nonce, options.rawBody);
  if (!verifyPrincipalSignature(identity, payload, signature)) {
    throw new Error('Unauthorized principal request: invalid Ed25519 signature');
  }
  return identity;
}

export function verifyOperatorBearerToken(
  headers: Record<string, string | string[] | undefined>,
  expectedToken: string,
): boolean {
  if (!expectedToken) return false;
  const auth = headerValue(headers, 'authorization');
  if (!auth || !auth.startsWith('Bearer ')) return false;
  const supplied = Buffer.from(auth.slice('Bearer '.length).trim(), 'utf8');
  const expected = Buffer.from(expectedToken, 'utf8');
  if (supplied.length !== expected.length) return false;
  return timingSafeEqual(supplied, expected);
}

export function authenticateDaemonRequest(options: {
  method: string;
  pathWithQuery: string;
  rawBody: string;
  headers: Record<string, string | string[] | undefined>;
  principals: readonly PrincipalIdentity[];
  allowedPrincipals?: readonly WazirPrincipalId[];
  allowOperatorToken?: boolean;
  operatorToken?: string;
}): { kind: 'principal'; identity: PrincipalIdentity } | { kind: 'operator' } {
  const hasPrincipalHeader = Boolean(headerValue(options.headers, 'x-wazir-principal'));
  if (hasPrincipalHeader && options.allowedPrincipals && options.allowedPrincipals.length > 0) {
    const identity = verifyPrincipalHttpRequest({
      method: options.method,
      pathWithQuery: options.pathWithQuery,
      rawBody: options.rawBody,
      headers: options.headers,
      principals: options.principals,
      allowedCallers: options.allowedPrincipals,
    });
    return { kind: 'principal', identity };
  }
  if (options.allowOperatorToken && options.operatorToken && verifyOperatorBearerToken(options.headers, options.operatorToken)) {
    return { kind: 'operator' };
  }
  throw new Error('Unauthorized request');
}

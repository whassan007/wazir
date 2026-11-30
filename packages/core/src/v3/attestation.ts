import { createHash, createPublicKey, randomUUID, verify, type KeyObject } from 'node:crypto';
import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { decodeBase64, v3CanonicalJson, verifyPrincipalSignature, type PrincipalIdentity, type WazirPrincipal } from './principals.js';

export const IN_TOTO_PAYLOAD_TYPE = 'application/vnd.in-toto+json';
export const IN_TOTO_STATEMENT_V1 = 'https://in-toto.io/Statement/v1';
export const WAZIR_VERIFIER_PREDICATE_V3 = 'https://wazir.dev/attestation/verifier/v3';

export interface DSSEEnvelope {
  payloadType: string;
  payload: string;
  signatures: Array<{ keyid?: string; sig: string }>;
}

export interface InTotoStatementV1 {
  _type: typeof IN_TOTO_STATEMENT_V1;
  subject: Array<{ name?: string; digest: Record<string, string> }>;
  predicateType: typeof WAZIR_VERIFIER_PREDICATE_V3;
  predicate: Record<string, unknown>;
}

/** DSSE v1 PAE uses UTF-8 byte lengths, never JavaScript string lengths. */
export function dssePAE(payloadType: string, payload: Uint8Array): Buffer {
  const type = Buffer.from(payloadType, 'utf8');
  return Buffer.concat([Buffer.from(`DSSEv1 ${type.length} `), type, Buffer.from(` ${payload.length} `), payload]);
}

export function signDSSE(payloadType: string, payload: Uint8Array, signer: WazirPrincipal): DSSEEnvelope {
  return { payloadType, payload: Buffer.from(payload).toString('base64'),
    signatures: [{ keyid: signer.identity.keyId, sig: signer.sign(dssePAE(payloadType, payload)) }] };
}

/** The trusted identity is supplied out of band, never taken from the envelope. */
export function verifyDSSE(envelope: DSSEEnvelope, trusted: PrincipalIdentity, expectedType: string): boolean {
  try {
    if (envelope.payloadType !== expectedType || !Array.isArray(envelope.signatures)) return false;
    const pae = dssePAE(envelope.payloadType, decodeBase64(envelope.payload));
    return envelope.signatures.some(s => (!s.keyid || s.keyid === trusted.keyId) && verifyPrincipalSignature(trusted, pae, s.sig));
  } catch { return false; }
}

function assertStatement(statement: InTotoStatementV1): void {
  if (statement._type !== IN_TOTO_STATEMENT_V1 || statement.predicateType !== WAZIR_VERIFIER_PREDICATE_V3 ||
      !Array.isArray(statement.subject) || !statement.subject.length ||
      !statement.predicate || typeof statement.predicate !== 'object' || Array.isArray(statement.predicate)) {
    throw new Error('Invalid Wazir in-toto Statement v1');
  }
  for (const subject of statement.subject) {
    if (!subject.digest || Array.isArray(subject.digest) || !Object.keys(subject.digest).length ||
        (subject.name !== undefined && typeof subject.name !== 'string') ||
        Object.entries(subject.digest).some(([algorithm, digest]) => !algorithm || typeof digest !== 'string' ||
          !/^(?:[a-fA-F0-9]{2})+$/.test(digest) || (algorithm === 'sha256' && digest.length !== 64))) {
      throw new Error('Statement subjects require artifact digests');
    }
  }
  v3CanonicalJson(statement);
}

export function createVerifierStatement(subject: InTotoStatementV1['subject'], predicate: Record<string, unknown>): InTotoStatementV1 {
  const statement: InTotoStatementV1 = { _type: IN_TOTO_STATEMENT_V1, subject, predicateType: WAZIR_VERIFIER_PREDICATE_V3, predicate };
  assertStatement(statement);
  return structuredClone(statement);
}

export function signVerifierStatement(statement: InTotoStatementV1, verifier: WazirPrincipal,
  options: { enforceOsUser?: boolean } = {}): DSSEEnvelope {
  if (verifier.identity.principalId !== 'wazir-ver') throw new Error('Verifier attestations require wazir-ver');
  if (options.enforceOsUser !== false) verifier.assertCurrentProcess();
  assertStatement(statement);
  return signDSSE(IN_TOTO_PAYLOAD_TYPE, Buffer.from(v3CanonicalJson(statement)), verifier);
}

export function verifyVerifierStatement(envelope: DSSEEnvelope, trusted: PrincipalIdentity): InTotoStatementV1 {
  const snapshot = structuredClone(envelope);
  if (trusted.principalId !== 'wazir-ver' || !verifyDSSE(snapshot, trusted, IN_TOTO_PAYLOAD_TYPE)) {
    throw new Error('Invalid verifier DSSE signature');
  }
  const statement = JSON.parse(decodeBase64(snapshot.payload).toString('utf8')) as InTotoStatementV1;
  assertStatement(statement);
  return statement;
}

export interface RekorInclusionProof {
  logIndex: number;
  treeSize: number;
  rootHash: string;
  hashes: string[];
  checkpoint: string;
}

export interface RekorEntry {
  body: string;
  integratedTime: number;
  logID: string;
  logIndex: number;
  verification: { inclusionProof: RekorInclusionProof; signedEntryTimestamp: string };
}

export interface RekorOnlineBundle {
  kind: 'rekor';
  envelope: DSSEEnvelope;
  /** Exact string submitted: Rekor hashes bytes, not reserialized JSON. */
  envelopeJson: string;
  entry: RekorEntry;
}

export interface RekorOfflineBundle {
  kind: 'offline';
  status: 'pending-submission';
  envelope: DSSEEnvelope;
  envelopeSha256: string;
}

export type RekorBundle = RekorOnlineBundle | RekorOfflineBundle;
const sha256 = (data: string | Uint8Array): Buffer => createHash('sha256').update(data).digest();
const hexHash = (value: string): Buffer => {
  if (!/^[a-f0-9]{64}$/i.test(value)) throw new Error('Invalid SHA-256 hash');
  return Buffer.from(value, 'hex');
};

/** RFC 6962 audit path. Root authenticity must be checked separately. */
export function verifyRekorInclusionProof(body: Uint8Array, proof: RekorInclusionProof): boolean {
  try {
    if (!Number.isSafeInteger(proof.logIndex) || !Number.isSafeInteger(proof.treeSize) ||
        proof.logIndex < 0 || proof.logIndex >= proof.treeSize || !Array.isArray(proof.hashes)) return false;
    let index = proof.logIndex;
    let last = proof.treeSize - 1;
    let hash = sha256(Buffer.concat([Buffer.from([0]), body]));
    for (const sibling of proof.hashes) {
      if (last === 0) return false;
      const neighbor = hexHash(sibling);
      if (index % 2 === 1 || index === last) {
        hash = sha256(Buffer.concat([Buffer.from([1]), neighbor, hash]));
        while (index !== 0 && index % 2 === 0) { index = Math.floor(index / 2); last = Math.floor(last / 2); }
      } else {
        hash = sha256(Buffer.concat([Buffer.from([1]), hash, neighbor]));
      }
      index = Math.floor(index / 2);
      last = Math.floor(last / 2);
    }
    return last === 0 && hash.equals(hexHash(proof.rootHash));
  } catch { return false; }
}

export interface RekorConsistencyProof {
  firstSize: number;
  firstRootHash: string;
  secondSize: number;
  secondRootHash: string;
  hashes: string[];
  firstCheckpoint?: string;
  secondCheckpoint?: string;
}

const rfcLeafHash = (leaf: Uint8Array): Buffer => sha256(Buffer.concat([Buffer.from([0]), leaf]));
const rfcNodeHash = (left: Buffer, right: Buffer): Buffer => sha256(Buffer.concat([Buffer.from([1]), left, right]));
const largestPow2LessThan = (n: number): number => 2 ** Math.floor(Math.log2(n - 1));

export function computeRekorMerkleRoot(leaves: readonly Uint8Array[]): Buffer {
  if (leaves.length === 0) throw new Error('Cannot compute Merkle root of empty tree');
  if (leaves.length === 1) return rfcLeafHash(leaves[0]);
  const k = largestPow2LessThan(leaves.length);
  return rfcNodeHash(computeRekorMerkleRoot(leaves.slice(0, k)), computeRekorMerkleRoot(leaves.slice(k)));
}

export function computeRekorInclusionProofHashes(leaves: readonly Uint8Array[], index: number): string[] {
  if (index < 0 || index >= leaves.length) throw new Error('Leaf index out of bounds');
  if (leaves.length === 1) return [];
  const k = largestPow2LessThan(leaves.length);
  if (index < k) {
    return [...computeRekorInclusionProofHashes(leaves.slice(0, k), index), computeRekorMerkleRoot(leaves.slice(k)).toString('hex')];
  }
  return [...computeRekorInclusionProofHashes(leaves.slice(k), index - k), computeRekorMerkleRoot(leaves.slice(0, k)).toString('hex')];
}

function subproof(m: number, leaves: readonly Uint8Array[], startFromM: boolean): Buffer[] {
  const n = leaves.length;
  if (m === n) {
    return startFromM ? [] : [computeRekorMerkleRoot(leaves)];
  }
  const k = largestPow2LessThan(n);
  if (m <= k) {
    return [...subproof(m, leaves.slice(0, k), startFromM), computeRekorMerkleRoot(leaves.slice(k))];
  }
  return [...subproof(m - k, leaves.slice(k), false), computeRekorMerkleRoot(leaves.slice(0, k))];
}

export function computeRekorConsistencyProofHashes(
  leaves: readonly Uint8Array[],
  firstSize: number,
  secondSize = leaves.length,
): string[] {
  if (!Number.isSafeInteger(firstSize) || !Number.isSafeInteger(secondSize) || firstSize <= 0 || firstSize > secondSize || secondSize > leaves.length) {
    throw new Error('Invalid tree sizes for consistency proof');
  }
  if (firstSize === secondSize) return [];
  return subproof(firstSize, leaves.slice(0, secondSize), true).map(b => b.toString('hex'));
}

/** RFC 6962 §2.1.2 consistency proof verification. */
export function verifyRekorConsistencyProof(proof: RekorConsistencyProof): boolean {
  try {
    const { firstSize, secondSize } = proof;
    if (!Number.isSafeInteger(firstSize) || !Number.isSafeInteger(secondSize) ||
        firstSize <= 0 || secondSize < firstSize || !Array.isArray(proof.hashes)) {
      return false;
    }
    const firstRoot = hexHash(proof.firstRootHash);
    const secondRoot = hexHash(proof.secondRootHash);
    if (firstSize === secondSize) {
      return proof.hashes.length === 0 && firstRoot.equals(secondRoot);
    }
    if (proof.hashes.length === 0) return false;
    const isExactPowerOfTwo = (firstSize & (firstSize - 1)) === 0;
    const nodes = proof.hashes.map(hexHash);
    let idx = 0;
    let fn = firstSize - 1;
    let sn = secondSize - 1;
    while (fn % 2 === 1) {
      fn = Math.floor(fn / 2);
      sn = Math.floor(sn / 2);
    }
    let fr: Buffer;
    let sr: Buffer;
    if (isExactPowerOfTwo) {
      fr = firstRoot;
      sr = firstRoot;
    } else {
      fr = nodes[idx];
      sr = nodes[idx];
      idx += 1;
    }
    while (idx < nodes.length) {
      const c = nodes[idx++];
      if (sn === 0) return false;
      if (fn % 2 === 1 || fn === sn) {
        fr = rfcNodeHash(c, fr);
        sr = rfcNodeHash(c, sr);
        while (fn !== 0 && fn % 2 === 0) {
          fn = Math.floor(fn / 2);
          sn = Math.floor(sn / 2);
        }
      } else {
        sr = rfcNodeHash(sr, c);
      }
      fn = Math.floor(fn / 2);
      sn = Math.floor(sn / 2);
    }
    return sn === 0 && fr.equals(firstRoot) && sr.equals(secondRoot);
  } catch {
    return false;
  }
}

function verifyLogSignature(key: KeyObject, data: Buffer, signature: Buffer): boolean {
  return verify(key.asymmetricKeyType === 'ed25519' ? null : 'sha256', data, key, signature);
}

/** Rekor signed-note checkpoint; the configured log key authenticates the root. */
function verifyCheckpoint(proof: RekorInclusionProof, key: KeyObject): boolean {
  const split = proof.checkpoint.indexOf('\n\n');
  if (split < 0) return false;
  const text = proof.checkpoint.slice(0, split + 1);
  const lines = text.split('\n');
  if (!lines[0] || lines[1] !== String(proof.treeSize) || !decodeBase64(lines[2]).equals(hexHash(proof.rootHash))) return false;
  return proof.checkpoint.slice(split + 2).trimEnd().split('\n').some(line => {
    const match = /^— \S+ (\S+)$/.exec(line);
    if (!match) return false;
    const signature = decodeBase64(match[1]);
    // The first four bytes are a key hint, not part of the cryptographic signature.
    return signature.length > 4 && verifyLogSignature(key, Buffer.from(text), signature.subarray(4));
  });
}

export interface RekorLogClientOptions {
  url?: string;
  /** Pinned out of band; never trust a key returned with a proof. */
  logPublicKeyPem?: string;
  offline?: boolean;
  /** Required to durably record offline bundles, also enables transport-error fallback. */
  offlineDirectory?: string;
  fetch?: typeof globalThis.fetch;
  timeoutMs?: number;
}

/** Rekor v1 /api/v1/log/entries, using the dsse 0.0.1 entry schema. */
export class RekorLogClient {
  #options: RekorLogClientOptions;
  #logKey?: KeyObject;

  constructor(options: RekorLogClientOptions) {
    this.#options = { ...options };
    if (options.logPublicKeyPem) this.#logKey = createPublicKey(options.logPublicKeyPem);
    if (options.offline) {
      if (!options.offlineDirectory) throw new Error('Offline mode requires an offlineDirectory');
    } else {
      if (!options.url || !this.#logKey) throw new Error('Online Rekor requires URL and pinned log public key');
      const url = new URL(options.url);
      if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password) throw new Error('Invalid Rekor URL');
    }
  }

  async submit(envelope: DSSEEnvelope, verifier: PrincipalIdentity): Promise<RekorBundle> {
    const snapshot = structuredClone(envelope);
    verifyVerifierStatement(snapshot, verifier);
    if (this.#options.offline) return this.recordOffline(snapshot);
    const envelopeJson = v3CanonicalJson(snapshot);
    let response: Response;
    try {
      response = await (this.#options.fetch ?? globalThis.fetch)(`${this.#options.url!.replace(/\/$/, '')}/api/v1/log/entries`, {
        method: 'POST', headers: { 'content-type': 'application/json' }, redirect: 'error',
        signal: AbortSignal.timeout(this.#options.timeoutMs ?? 10_000),
        body: JSON.stringify({ apiVersion: '0.0.1', kind: 'dsse', spec: { proposedContent: {
          envelope: envelopeJson, verifiers: [Buffer.from(verifier.publicKeyPem).toString('base64')],
        } } }),
      });
    } catch (error) {
      if (this.#options.offlineDirectory) return this.recordOffline(snapshot);
      throw error;
    }
    // Invalid server responses/proofs must never be downgraded to offline success.
    if (!response.ok) throw new Error(`Rekor submission failed: HTTP ${response.status}`);
    const entries = Object.values(await response.json() as Record<string, RekorEntry>);
    if (entries.length !== 1) throw new Error('Rekor returned an invalid entry count');
    const bundle: RekorOnlineBundle = { kind: 'rekor', envelope: snapshot, envelopeJson, entry: entries[0] };
    if (!this.verifyInclusion(bundle, verifier)) throw new Error('Invalid Rekor inclusion proof');
    return bundle;
  }

  verifyInclusion(bundle: RekorBundle, verifier: PrincipalIdentity): boolean {
    try {
      if (bundle.kind !== 'rekor' || !this.#logKey) return false;
      verifyVerifierStatement(bundle.envelope, verifier);
      if (v3CanonicalJson(JSON.parse(bundle.envelopeJson)) !== v3CanonicalJson(bundle.envelope)) return false;
      const entry = bundle.entry;
      const proof = entry.verification.inclusionProof;
      const body = decodeBase64(entry.body);
      const parsed = JSON.parse(body.toString('utf8'));
      if (parsed.kind !== 'dsse' || parsed.apiVersion !== '0.0.1' ||
          parsed.spec.envelopeHash.algorithm !== 'sha256' || parsed.spec.envelopeHash.value !== sha256(bundle.envelopeJson).toString('hex') ||
          parsed.spec.payloadHash.algorithm !== 'sha256' || parsed.spec.payloadHash.value !== sha256(decodeBase64(bundle.envelope.payload)).toString('hex')) return false;
      if (!Number.isSafeInteger(entry.integratedTime) || entry.integratedTime < 0 ||
          !Number.isSafeInteger(entry.logIndex) || entry.logIndex < 0 ||
          !Number.isSafeInteger(proof.logIndex) || proof.logIndex < 0 || proof.logIndex > entry.logIndex ||
          entry.logID !== sha256(this.#logKey.export({ type: 'spki', format: 'der' })).toString('hex')) return false;
      const setPayload = Buffer.from(v3CanonicalJson({ body: entry.body, integratedTime: entry.integratedTime, logID: entry.logID, logIndex: entry.logIndex }));
      return verifyLogSignature(this.#logKey, setPayload, decodeBase64(entry.verification.signedEntryTimestamp)) &&
        verifyCheckpoint(proof, this.#logKey) && verifyRekorInclusionProof(body, proof);
    } catch { return false; }
  }

  verifyOfflineBundle(bundle: RekorOfflineBundle, verifier: PrincipalIdentity): boolean {
    try {
      verifyVerifierStatement(bundle.envelope, verifier);
      return bundle.kind === 'offline' && bundle.status === 'pending-submission' &&
        bundle.envelopeSha256 === sha256(v3CanonicalJson(bundle.envelope)).toString('hex');
    } catch { return false; }
  }

  verifyConsistency(proof: RekorConsistencyProof): boolean {
    try {
      if (!verifyRekorConsistencyProof(proof)) return false;
      if (proof.firstCheckpoint) {
        if (!verifyCheckpoint({ logIndex: 0, treeSize: proof.firstSize, rootHash: proof.firstRootHash, hashes: [], checkpoint: proof.firstCheckpoint }, this.#logKey!)) {
          return false;
        }
      }
      if (proof.secondCheckpoint) {
        if (!verifyCheckpoint({ logIndex: 0, treeSize: proof.secondSize, rootHash: proof.secondRootHash, hashes: [], checkpoint: proof.secondCheckpoint }, this.#logKey!)) {
          return false;
        }
      }
      return true;
    } catch { return false; }
  }

  private async recordOffline(envelope: DSSEEnvelope): Promise<RekorOfflineBundle> {
    const bundle: RekorOfflineBundle = { kind: 'offline', status: 'pending-submission', envelope,
      envelopeSha256: sha256(v3CanonicalJson(envelope)).toString('hex') };
    const directory = this.#options.offlineDirectory!;
    await mkdir(directory, { recursive: true, mode: 0o700 });
    await writeFile(path.join(directory, `${randomUUID()}.json`), `${v3CanonicalJson(bundle)}\n`, { flag: 'wx', mode: 0o600, flush: true });
    return bundle;
  }
}

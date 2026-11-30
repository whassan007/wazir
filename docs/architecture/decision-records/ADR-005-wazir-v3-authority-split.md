# ADR-005: Wazir V3.0 Authority Split & Thin Fleet Presentation Boundary

- **Status**: Accepted
- **Date**: 2026-11-29
- **Supersedes**: Fleet-owned trust plane in `authority-model-v2.md` and `ADR-002` in-process authority simulation (`WazirAuthorityBridge`)
- **Repositories**: `wazir` (V3.0 Governance Kernel, Orchestrator, Verifier) & `Fleet` (Thin Presentation & Operator CLI)

## Context
In V2, `FleetCore` hosted in-process authority models (`WazirAuthorityBridge`, `DeepSeekHarnessRuntimeAdapter`) while `wazir` carried an AGPL-3.0 copy of PolyForm-NC `Fleet` (`apps/wazir-fleet`). This created both a license conflict (AGPL-3.0 vs PolyForm-NC) and a split-brain trust boundary where the UI app could locally self-certify runs.

## Decision
In **Wazir V3.0**:
1. **License Decoupling**: Remove `wazir/apps/wazir-fleet` and retire `wa fleet:sync`. Fleet (PolyForm-NC) never links AGPL-3.0 code; Wazir runs strictly out-of-process behind typed HTTP/SSE contracts.
2. **Three-Process Privilege & Key Separation**:
   - **Governance Kernel (`wazir-gov`)**: Dedicated OS user & Ed25519 key (`Ed25519-gov`). Owns `PolicyEngine`, append-only hash-chained ledger, hierarchical budgets, signed versioned project rubrics, and signed fenced capacity leases.
   - **Wazir Orchestrator (`wazir-orch`)**: Dedicated OS user & Ed25519 key (`Ed25519-orch`). Owns scheduler, checkpoints, and untrusted harness drivers (`qwen --acp` running in an isolated `wazir-harness` `bwrap --unshare-net` sandbox on DGX Spark). Must present a valid `wazir-gov`-signed lease for every stage and validate changed files from the harness diff.
   - **Wazir Verifier (`wazir-ver`)**: Dedicated OS user & Ed25519 key (`Ed25519-ver`). Checks out the claimed 40-char commit into its own fresh git worktree, re-runs kernel-owned rubric checks in `bwrap`, evaluates Rego + SWE-bench + monotone-down LLM judge, and signs DSSE/`in-toto` attestations logged to self-hosted **Rekor**.
3. **Release Gate Invariant**: Production release requires a `wazir-ver`-signed `PASSED` DSSE attestation logged in Rekor matching both the run's 40-char `commitSHA` and the kernel's `rubricVersion`.
4. **Thin Fleet**: `Fleet` (`Sources/Fleet`, `Sources/FleetCLI`) is a pure presentation and operator control surface (`WazirV3Client`) that never holds local scheduling, budget, or verification authority.

## Accepted Risks for v3.1.0 & Follow-Up
1. **Single-Host Co-location of Daemons (Thor)**: In `v3.1.0`, `wazir-gov`, `wazir-orch`, and `wazir-ver` run as separate unprivileged OS users (`wazir-gov`, `wazir-orch`, `wazir-ver`) on a single physical host (Jetson AGX Thor). Consequently, `root` on Thor can read all three key files. **Follow-up (`v3.2`)**: split `wazir-gov` and `wazir-ver` onto physically separate hosts or isolated confidential VMs.
2. **Plaintext File Keys**: In `v3.1.0`, Ed25519 signing keys are stored as `0600` PEM files under `/etc/wazir/keys/{gov,orch,ver}/ed25519.key` (and Rekor's ECDSA key at `/etc/wazir/keys/rekor/ecdsa.key`). **Follow-up (`v3.2`)**: migrate private key custody to TPM 2.0 / Secure Enclave hardware-sealed keys so raw private key material cannot be exported even by `root`.
3. **Thor Operator Passwordless Sudo (`wael` on Thor)**: On Thor (`100.83.18.14`), the operator account `wael` has passwordless `sudo` (`NOPASSWD: ALL`) for provisioning and systemd maintenance. Verified that `wael` on DGX Spark (`100.113.62.112`) **cannot** SSH non-interactively to Thor (`/home/wael/.ssh/authorized_keys` is absent on Thor, and Tailscale SSH is gated behind interactive web authentication), and the untrusted harness on DGX Spark runs inside a `--unshare-net` bubblewrap container as `wazir-harness` (`uid=990`) with no SSH keys and no route to Thor. **Accepted for `v3.1.0`**; **Follow-up (`v3.2`)**: require password/FIDO2 touch for `sudo` on Thor.
4. **DGX Spark Harness Container PID Namespace, `apparmor=flatpak`, and Blocklist Seccomp Profile**: Because Docker masks submounts under `/proc` inside the container, unprivileged `bwrap --unshare-user` cannot mount a fresh `procfs` (`--unshare-pid` is omitted) and instead bind-mounts `/proc` read-only (`--ro-bind /proc /proc`). As a result, the harness shares the container PID namespace with the container's `sshd` process (both running as `uid=990(wazir-harness)`), while `--tmpfs /etc/ssh` and `--tmpfs /home/wazir-harness` hide `sshd`'s host keys and `authorized_keys` inside the `bwrap` mount namespace. In addition, `apparmor=flatpak` provides no AppArmor confinement beyond permitting unprivileged `userns` creation on Ubuntu 24.04, and `seccomp-bwrap-userns.json` is a blocklist (`defaultAction: SCMP_ACT_ALLOW` with dangerous kernel syscalls blocked via `SCMP_ACT_ERRNO`). Confinement inside the container therefore relies on `--cap-drop=ALL` (zero capabilities), `uid 990` (`wazir-harness`), `no-new-privileges:true`, and non-setuid `bwrap` (`--unshare-user --unshare-ipc --unshare-uts --unshare-net --cap-drop ALL`).

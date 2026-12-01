# Selective Disclosure with Hidden Transaction Address

> **One-line summary:** A credential holder proves they satisfy a predicate (age, role, residency) without revealing their identity, address, or any credential field. Authorization comes from a zero-knowledge proof verified by an Aiken Gate Script on Cardano.

---

## Executive Summary

This repository demonstrates a complete, production-oriented **selective-disclosure** system for Cardano. It lets a credential holder prove they satisfy complex predicates (age gates, role checks, residency sets) without revealing any underlying data — not their name, not their address, not their credential fields.

**What you get:**
- **12 progressive steps** from simple predicate proofs to admin-mandated auditor disclosure in the pool
- **Two proof paths:** Groth16 (192-byte proofs, trusted setup) and Nova IVC (transparent folding, ~0.4–2.5 KiB proofs)
- **End-to-end scripts** for every step — run `step{N}/groth16_e2e.sh` or `step{N}/novaslim_e2e.sh`
- **On-chain verifiers** in Aiken for both proof systems
- **Full auditability** via Twisted ElGamal viewing-key encryption

**Key results (measured on reference hardware):**

| Step | What it proves | Constraints | Groth16 proof | Nova slim proof | On-chain verify |
|------|---------------|-------------|---------------|-----------------|-----------------|
| 1 — Predicate | `age ≥ 21` | ~5K | 192 B | ~0.4 KiB | ✅ Working e2e |
| 3 — Privacy Pool | Spend from Merkle tree | ~15K | 192 B | ~0.8 KiB | ✅ Working e2e |
| 5 — Full Audit | Amount + address encrypted | ~33K | 192 B | ~1.2 KiB | ✅ Working e2e |
| 6 — Batch Pool | N spends in one tx | ~33K × N | 192 B × N | ~1.2 KiB | ✅ Working e2e |
| 10 — Dynamic Auditors | Auditor from active Merkle set | ~35K | 192 B | ~1.3 KiB | ✅ Working e2e |
| 11 — Token Lifecycle | Pedersen token commitments in pool | ~58K | 192 B | ~0.9 KiB | ✅ Working e2e |
| 12 — Admin-Mandated Auditor | Pool admin mandates disclosure auditor | ~35K | 192 B | ~1.3 KiB | ✅ Working e2e |
| 9 — Recursive | Unbounded spends folded | 8.7K / step | — | ~0.8 KiB | ✅ Scaffold e2e |

**Quick start:**
```bash
# Step 1 — predicate proof (simplest)
./aiken/selective-disclosure/step1/groth16_e2e.sh
./aiken/selective-disclosure/step1/novaslim_e2e.sh

# Step 9 — recursive batch aggregation
./aiken/selective-disclosure/step9/groth16_nova_meta_e2e.sh
```

---

<details>
<summary><b>Table of Contents (click to expand)</b></summary>

## Table of Contents

1. [Overview](#overview)
2. [Design](#design)
3. [Step 0: Proof System Implementation (Prerequisite)](#step-0-proof-system-implementation-prerequisite)
4. [Step 1: Predicate Proofs with Aiken](#step-1-predicate-proofs-with-aiken)
5. [Step 2: Twisted ElGamal Extension](#step-2-twisted-elgamal-extension)
6. [Step 3: Privacy Pools & Shielded Transactions](#step-3-privacy-pools--shielded-transactions)
7. [Step 3+ — F5: Scaling to Multi-User with Batch Verification](#step-3--f5-scaling-to-multi-user-with-batch-verification)
8. [Step 4: Compliant Shielded Transfer (Viewing-Key Auditor Reveal)](#step-4-compliant-shielded-transfer-viewing-key-auditor-reveal)
 9. [Step 5: Full Auditor Reveal (Amount + Recipient Address)](#step-5-full-auditor-reveal-amount--recipient-address)
 10. [Step 6: Multi-User Batch Pool with Full Auditor Reveal](#step-6-multi-user-batch-pool-with-full-auditor-reveal)
 11. [Step 7: Revocable Predicate Proofs (Expiry + Revocation)](#step-7-revocable-predicate-proofs-expiry--revocation)
 12. [Step 8: Anonymous Delegation & Proxy Re-Encryption](#step-8-anonymous-delegation--proxy-re-encryption)
  13. [Step 9: Recursive Proof Aggregation (Nova-Folded Batches)](#step-9-recursive-proof-aggregation-nova-folded-batches)
  14. [Step 10: Dynamic Multi-Auditor Privacy Pool](#step-10-dynamic-multi-auditor-privacy-pool)
  15. [Step 11: Private Token Lifecycle](#step-11-private-token-lifecycle)
  16. [Step 12: Admin-Mandated Auditor](#step-12-admin-mandated-auditor)
  17. [Runnable e2e Scripts & Timing](#runnable-e2e-scripts--timing)
  18. [Comparison with CIP proposal: Native Confidential Transfers](#comparison-with-cip-proposal-native-confidential-transfers)
  19. [Compliance & Auditability](#compliance--auditability)
  20. [Threat Model & Deployment](#threat-model--deployment)
  21. [References](#references)

---

</details>

## Overview

This pattern enables a credential holder to prove they satisfy specific predicates (age, role, membership, etc.) without revealing:

1. The underlying credential fields
2. Their blockchain address or identity
3. Any link between separate transactions

The authorization to spend or access a resource comes from a **zero-knowledge proof** rather than a direct signature from a known address.

> **Design principle: Data minimization.** Inspired by the W3C Verifiable Credentials data model and the Panther Protocol principle that "the protocol verifies only what's required — nothing more," the system follows the principle that the holder should share *no more information than strictly necessary*. In this design, the holder does not reveal individual claims at all — they reveal only the truth value of a predicate computed over those claims.

---

<details>
<summary><b>Design (click to expand)</b></summary>

## Design

<details>
<summary><b>Expand</b></summary>

### Actors

| Actor | Role |
|-------|------|
| **Issuer** | Signs a rich credential (multiple fields) and publishes commitment roots (e.g., approved country sets, revocation lists) |
| **Holder** | Receives the credential, generates predicate proofs, submits transactions without exposing identity |
| **Verifier / Gate** | A Cardano script that releases funds or grants access when presented with a valid proof |
| **Relayer (optional)** | Submits transactions on behalf of the holder; cannot forge proofs |

### Architecture

```
Issuer ──signed credential──▶ Holder
        ──published roots───▶ (Merkle roots, revocation lists)

Holder ──predicate proof───▶ Gate Script (parameterized by vk)
                               └── verifies proof on-chain ──▶ release resource
```

The holder's proof is generated **locally** on their device. The script never checks an address, staking key, or known signature — only the mathematical validity of the proof.

### Off-Chain Flow

1. **Credential Issuance:** The issuer creates a credential, computes `claimsCommitment = Hash(field_1, ..., field_n)`, signs it, and delivers the bundle privately to the holder. Published roots (approved sets, revocation lists) are made public.
2. **Predicate Proof Generation:** The holder generates a ZK proof locally. Public inputs (visible on-chain) include issuer public key, timestamp, Merkle roots, and an `eligible` flag. Private inputs (never revealed) include all credential fields, issuer signature, Merkle witnesses, and reduction witnesses.
3. **Transaction Construction:** The holder (or relayer) builds a transaction spending a UTxO locked at the Gate Script, providing the proof in the **redeemer**. The holder's blockchain address is **not** included in the datum or redeemer.

### On-Chain Flow

```
Phase 1: Funding
  Someone locks funds at Gate Script
  Datum: unit (no identity data)

Phase 2: Unlocking
  Holder submits unlock tx
  Redeemer: proof + public inputs
  Script verifies proof → releases funds
```

### Privacy Properties

| Property | How It Is Achieved |
|----------|-------------------|
| **Credential fields hidden** | All fields are private inputs; only the predicate result is public |
| **Transaction address hidden** | The script does not require or verify any holder address |
| **Anonymity set** | Any valid proof can unlock any UTxO at the same Gate Script |
| **Unlinkable proofs** | Proofs against different circuits are cryptographically independent |
| **No external services** | Verification is self-contained; no oracles or registries needed |

### Example Workflows

**Anonymous Access:** Alice holds a credential `(dob: 1990, country: DEU, role: Doctor)`. She generates a proof that `role == Doctor AND age ≥ 30`, submits it to the Healthcare Portal's Gate Script, and gains access without revealing her identity, birth year, or address.

**Cross-Border Reuse:** Bob uses the same residency credential to generate two different proofs for a Banking DApp (`age ≥ 21 AND country ∈ {DEU, FRA, GBR}`) and an Insurance DApp (`age ≥ 25 AND country ∈ {DEU, NLD}`). Neither learns his exact age or country, and neither can link the two transactions.

</details>

---

</details>

<details>
<summary><b>Step 0: Proof System Implementation (Prerequisite) (click to expand)</b></summary>

## Step 0: Proof System Implementation (Prerequisite)

<details>
<summary><b>Expand</b></summary>

Before any selective-disclosure flow can run end-to-end, we need a working proof system over BLS12-381 split into an off-chain prover and an on-chain verifier.

| Path | Off-chain prover | On-chain verifier | Trusted setup | Proof size | Status |
|------|-----------------|-------------------|---------------|------------|--------|
| **A — Groth16** | `circom` + [`groth16-prover`](../../groth16-prover/README.md) (Rust/arkworks) | [`aiken/groth16`](../../aiken/groth16/README.md) (pairing check) | Per-circuit Phase-2 | 192 bytes | ✅ Working e2e |
| **B — Nova IVC** | [`nova-slim`](https://github.com/paweljakubas/nova-slim/blob/master/README.md) (Rust, folding) + Circom step circuits | [`nova-slim/cardano/nova-slim-verifier/`](https://github.com/paweljakubas/nova-slim/tree/master/cardano) (sumcheck verification) | None (transparent) | ~0.4–2.5 KiB slim | ✅ Working e2e |

**Path A** is the reference implementation: Circom circuits → R1CS → Rust Groth16 prover → Aiken on-chain pairing check.

**Path B** uses [`nova-slim`](https://github.com/paweljakubas/nova-slim/blob/master/README.md): the predicate is decomposed into identical step circuits, the holder folds N steps off-chain into a single compressed proof, and the on-chain verifier checks a sumcheck argument. No trusted setup; proof size is ~0.4–2.5 KiB depending on step-circuit size.

> **Nova lives upstream.** The cutting-edge Nova implementation — **NovaSlim** — is maintained in its own repository, **[`paweljakubas/nova-slim`](https://github.com/paweljakubas/nova-slim)** (NIFS folding, transparent sumcheck compression, modular commitment and curve backends, formal QROM analysis). The `novaslim_e2e.sh` scripts in `step1`–`step9` drive that upstream CLI; the in-tree [`clis/nova`](../../clis/nova/) CLI and [`nova-prover`](../../nova-prover/) crate are the snapshot this pipeline is pinned to. **Start new Nova work upstream.**

Both paths use BLS12-381 and the same Circom circuit infrastructure. The key trade-off is **proof size vs. flexibility**: Groth16 gives 192-byte proofs but requires a separate circuit per predicate; Nova gives ~0.4–2.5 KiB proofs but allows predicate composition by folding different step circuits.

### When to Use Which

| Consideration | Groth16 (Path A) | Nova IVC (Path B) |
|---------------|-----------------|-------------------|
| **Proof size** | 192 bytes | ~0.4–2.5 KiB |
| **On-chain cost** | ~20% of script CPU (pairing check) | ~25% of script CPU (sumcheck verify) |
| **Trusted setup** | Per-circuit Phase-2 ceremony | None |
| **Predicate composition** | One circuit per predicate combination | Fold different step circuits freely |
| **Proof generation** | Single-shot (prover → proof) | Sequential folding (N steps → compress) |
| **Best for** | Fixed predicates, minimal on-chain cost | Dynamic predicates, credential composition |

### Ingredient Inventory (Path A)

The Step 1 predicate circuit requires five cryptographic primitives:

| Primitive | Needed for | Status | Source |
|-----------|-----------|--------|--------|
| **Poseidon hash (BLS12-381)** | `claims_msg = Poseidon(dob_year, country)`, Merkle tree nodes | ✅ Working e2e | `circom/PoseidonPreimage/poseidon_bls12_381.circom` |
| **Range proof** | `assert dob_year <= current_year - 21` | ✅ Working e2e | `circom/RangeProof/range_proof_simple.circom` |
| **Merkle verify (Poseidon-based)** | `Merkle_Verify(country, country_root, merkle_proof)` | ✅ Working e2e | `circom/PoseidonMerkle/poseidon_merkle.circom` |
| **EdDSA verify (JubJub)** | `EdDSA_Verify(issuer_pk, claims_msg, signature)` | ✅ Working e2e | `circom/EdDSAJubJub/eddsa_jubjub.circom` |
| **Groth16 prover + Aiken verifier** | All steps | ✅ Working e2e | `groth16-prover/` + `aiken/groth16/` |

### Quick-Start: Groth16 (Path A)

1. Compile a Circom circuit → `.r1cs` + `.wasm`
2. Generate a witness with `snarkjs` → `.wtns`
3. Run a dev ceremony with the Rust CLI → `.pk` + `.vk`
4. Generate a proof with the Rust CLI → `proof.bin`
5. Export the VK to Aiken → `.ak` source file
6. Verify in Aiken — paste the proof bytes into an Aiken test or validator

See [`aiken/groth16/README.md`](../../aiken/groth16/README.md) and [`circom/README.md`](../../circom/README.md) for step-by-step commands.

### Quick-Start: Nova IVC (Path B)

1. **Prepare step witnesses** — one JSON per step
2. **Fold** — `nova-slim fold --circuit <step.r1cs> --steps <witness-dir> --out <fold.json>`
3. **Compress** — `nova-slim compress --slim --ivc <fold.json> --out <proof.cbor>`
4. **Verify** — `nova-slim verify --ivc <fold.json> --slim-proof <proof.cbor>`
5. **On-chain** — the slim proof is submitted as a redeemer; the Aiken sumcheck verifier checks it

See [`nova-slim/README.md`](https://github.com/paweljakubas/nova-slim/blob/master/README.md) and [`nova-slim/cardano/`](https://github.com/paweljakubas/nova-slim/tree/master/cardano) for details.

</details>

---

</details>

<details>
<summary><b>Folding & Recursive Proofs (click to expand)</b></summary>

## Folding & Recursive Proofs

<details>
<summary><b>Expand</b></summary>

### What is folding?

**Folding** is a cryptographic technique that recursively compresses many proof steps into a single, constant-sized proof. Instead of verifying N proofs independently (costing N × verification time), a *folding scheme* like Nova IVC builds a chain where each step "folds" the previous step's state into the current one. After N steps, you have one *accumulated instance* that represents the entire computation. A final compression step turns this into a compact proof.

```mermaid
graph LR
    subgraph "Folding chain"
        S0["State 0<br/>(initial)"] --> S1["State 1<br/>fold(step 1)"]
        S1 --> S2["State 2<br/>fold(step 2)"]
        S2 --> S3["State N<br/>fold(step N)"]
    end
    S3 --> C["Compress → slim proof<br/>~0.4–2.5 KiB"]
    C --> V["Verify (1 sumcheck)"]
```

### Why folding matters for selective disclosure

| Without folding | With folding (Nova) |
|-----------------|---------------------|
| One proof per predicate | One proof for N composed predicates |
| Fixed circuit per use case | Step circuits combined dynamically |
| Proof size grows with complexity | Proof size stays constant |
| Per-circuit trusted setup | **No trusted setup** |

### How it works in this repo

Every Step 1–9 circuit can be expressed as a **step circuit** — a single R1CS constraint system with:
- **Public inputs:** current state (e.g., Merkle root, nullifier accumulator)
- **Public outputs:** next state
- **Private witnesses:** the actual data (credential fields, Merkle paths, proofs)

The `nova-slim` CLI folds these steps:

```bash
# 1. Generate step witnesses (one JSON per step)
python3 gen_step_witnesses.py --steps 10 --out steps/

# 2. Fold all steps into one accumulated instance
nova-slim fold --nifs --circuit step.r1cs --steps steps/ --out folded.ivc.cbor

# 3. Compress to a slim proof (~0.4–2.5 KiB)
nova-slim compress --slim --circuit step.r1cs --steps steps/ --out slim.proof.cbor

# 4. Verify (off-chain or on-chain)
nova-slim verify --ivc folded.ivc.cbor --slim-proof slim.proof.cbor
```

### Folding in practice: Step 9

Step 9 (Recursive Proof Aggregation) is the culmination of the folding approach. Instead of verifying N Groth16 batch proofs on-chain, we fold them:

```mermaid
graph TB
    subgraph Epoch["One epoch = 4 spends"]
        B["Groth16 batch verify<br/>(off-chain)"]
    end
    subgraph Fold["Nova Folding"]
        F0["U_0 = initial state"]
        F1["fold(U_0, epoch_1) → U_1"]
        FK["fold(U_{K-1}, epoch_K) → U_K"]
    end
    B --> F1
    F0 --> F1 --> FK
    FK --> C["compress → slim proof"]
```

**Measured performance (Step 9, 3 epochs):**

| Phase | Time | Output size |
|-------|------|-------------|
| Epoch generation (4 spends) | ~25 s | 4 × 192 B proofs |
| Fold 3 epochs | ~0.5 s | 570 B IVC bundle |
| Compress (--slim) | ~8 s | **795 B** slim proof |
| Verify | ~0.3 ms | — |

The 795-byte proof is **independent** of the number of epochs folded.

### Comparison: Groth16 vs Nova folding

| Property | Groth16 (Path A) | Nova IVC (Path B) |
|----------|-----------------|-------------------|
| Proof size | 192 B | ~0.4–2.5 KiB (slim) |
| Trusted setup | Per-circuit Phase-2 | **None** |
| On-chain verifier | Pairing check (BLS12-381) | Sumcheck (native field ops) |
| On-chain cost | ~20% script CPU | ~25% script CPU |
| Predicate composition | One circuit per combination | Fold step circuits freely |
| Best for | Fixed predicates, minimal size | Dynamic composition, no ceremony |

Both paths are implemented end-to-end. Choose Groth16 for minimal on-chain footprint; choose Nova for flexibility and no trusted setup.

</details>

---

</details>

<details>
<summary><b>Step 1: Predicate Proofs with Aiken (click to expand)</b></summary>

## Step 1: Predicate Proofs with Aiken

<details>
<summary><b>Expand</b></summary>

The simplest valid end-to-end flow: one issuer signs a two-field credential (`dobYear`, `country`), the holder generates a proof that `age >= 21 AND country in approved set`, and an Aiken Gate Script verifies the proof on-chain before releasing locked ADA.

```mermaid
graph LR
    subgraph OffChain["Off-Chain"]
        P1["Phase 1: Trusted Setup<br/>Circuit → R1CS → SRS → vk + pk"]
        P2["Phase 2: Issuance<br/>Issuer signs credential"]
        P5["Phase 5: Proof Generation<br/>Holder generates ZK proof"]
    end
    subgraph OnChain["On-Chain (Cardano)"]
        P3["Phase 3: Deploy Gate<br/>Aiken validator (vk)"]
        P4["Phase 4: Fund Gate<br/>Lock ADA at script"]
        P6["Phase 6: Unlock tx<br/>Script verifies proof → releases"]
    end
    P1 -->|"Zk trusted setup → pass vk (dev)"| P3
    P2 -->|"Issuer signs credential, delivers off-chain (issuer → holder)"| P5
    P3 -->|"Submit funding tx (payer)"| P4
    P5 -->|"Submit unlock tx w/ ZK proof (holder)"| P6
    P4 -->|"Verify proof on-chain → release ADA (gate)"| P6
```

---

### Path A: Groth16

#### Phase 1 — Trusted Setup & Circuit Compilation (Off-Chain)

The predicate circuit is compiled and a trusted setup ceremony is run to produce the proving key (`pk`) and verifying key (`vk`).

**Data created:** `proving_key` (holder use, off-chain), `verifying_key` (embedded in Gate Script), `circuit_hash` (cache validation).

**Example circuit (pseudocode):**
```
Public:  issuer_pk, current_year, country_root, eligible
Secret:  dob_year, country, signature, merkle_proof

1. claims_msg = Poseidon(dob_year, country)
2. EdDSA_Verify(issuer_pk, claims_msg, signature)
3. assert dob_year <= current_year - 21
4. Merkle_Verify(country, country_root, merkle_proof)
5. assert eligible == 1
```

#### Phase 2 — Credential Issuance (Off-Chain)

The issuer creates a credential, hashes its fields, signs the hash, and delivers the bundle privately to the holder. The issuer also publishes the approved-country Merkle root.

**Important:** The credential bundle lives entirely off-chain in the holder's wallet. Only the `country_root` needs to be publicly available.

#### Phase 3 — Deploy Gate Script (On-Chain)

An Aiken validator parameterized with the verifying key (`vk`) from Phase 1 is compiled and deployed to Cardano as a Plutus V3 script.

```aiken
validator gate(
  vk_alpha: ByteArray,
  vk_beta: ByteArray,
  vk_gamma: ByteArray,
  vk_delta: ByteArray,
  vk_ic: List<ByteArray>,
) {
  fn spend(_datum: Void, redeemer: ProofRedeemer, _ctx: ScriptContext) -> Bool {
    expect redeemer.eligible == #[1]
    let public_inputs = [
      redeemer.pk_u, redeemer.pk_v,
      redeemer.current_year, redeemer.country_root, redeemer.eligible,
    ]
    groth16_verify_bls12_381(public_inputs, redeemer.pi_a, redeemer.pi_b, redeemer.pi_c,
      vk_alpha, vk_beta, vk_gamma, vk_delta, vk_ic)
  }
}
```

**Data created:** `script_hash` (Gate address derivation), `gate_address` (where funds are locked).

#### Phase 4 — Fund the Gate (On-Chain)

Anyone locks ADA at the Gate script address. The datum is a unit (`()`), carrying no identity information. The funder's address is visible but irrelevant to the eventual holder.

#### Phase 5 — Proof Generation (Off-Chain)

The holder uses their credential, issuer signature, published `country_root`, and `proving_key` to generate a zero-knowledge proof entirely on their device.

**Public inputs (on-chain redeemer):** `issuer_pk.u`, `issuer_pk.v`, `current_year`, `country_root`, `eligible = 1`

**Private inputs (never leave holder's device):** `dob_year`, `country`, `signature.r`, `signature.s`, `k_mod_l`, `k_quotient`, `merkle_siblings`, `merkle_path_bits`

**Data created:** `pi_a` (G1, 48 B), `pi_b` (G2, 96 B), `pi_c` (G1, 48 B), public inputs.

#### Phase 6 — Unlock Transaction (On-Chain)

The holder (or relayer) constructs a transaction spending the locked UTxO. The proof and public inputs are in the **redeemer**. The Gate script validates and releases funds.

**Privacy outcome:** An observer sees that *someone* produced a valid proof. They cannot determine:
- Who the holder is
- The holder's birth year or country
- Whether this is the same person who used another gate yesterday

#### Copy-paste: Groth16 end-to-end (reproducible)

The phases above are the architecture; this is the exact command sequence to
reproduce a valid proof **from scratch**. Everything runs off-chain in the
`bls/` repo; inputs are deterministic (same seed ⇒ same proof inputs). It uses
`circom/Predicate` (the composite Step 1 circuit) and the `--sparse` path for
the ~10.4K-constraint circuit.

```bash
# 0. (one-time) build the two Rust CLIs, then alias them
cargo build --release --manifest-path clis/trusted-setup/Cargo.toml
cargo build --release --manifest-path clis/groth16/Cargo.toml
TS=clis/trusted-setup/target/release/trusted-setup
G16=clis/groth16/target/release/groth16

# 1. Off-chain scenario: issuer keypair + approved-countries Merkle root +
#    signed credential (dob_year=1990, country=DEU). Deterministic via --seed.
mkdir -p /tmp/pred
python3 circom/Predicate/gen_predicate_input.py --depth 2 \
  --output /tmp/pred/input.json --seed 1
#    → input.json  (issuer pk, current_year, country_root, eligible,
#                   dob_year, country, signature, merkle witness)

# 2. Compile the circuit
cd circom/Predicate
circom predicate_depth2.circom --r1cs --wasm --sym --prime bls12381 \
  -o /tmp/pred \
  -l ../EdDSAJubJub -l ../PoseidonPreimage -l ../EdDSAJubJub/node_modules/circomlib/circuits
cd ../..

# 3. Generate the witness (holder device)
snarkjs wtns calculate /tmp/pred/predicate_depth2_js/predicate_depth2.wasm \
  /tmp/pred/input.json /tmp/pred/predicate.wtns

# 4. Dev trusted-setup ceremony (use --sparse for this circuit's size)
$TS ceremony-dev --sparse \
  --circuit /tmp/pred/predicate_depth2.r1cs \
  --proving-key /tmp/pred/predicate.pk --verifying-key /tmp/pred/predicate.vk

# 5. Prove (holder device)
$G16 prove --sparse \
  --circuit /tmp/pred/predicate_depth2.r1cs \
  --witness /tmp/pred/predicate.wtns \
  --proving-key /tmp/pred/predicate.pk --out /tmp/pred/predicate.proof

# 6. Verify off-chain
$G16 verify \
  --proof /tmp/pred/predicate.proof --public /tmp/pred/predicate.pub \
  --verifying-key /tmp/pred/predicate.vk
# → Verification result: VALID

# 7. Aiken integration (on-chain Gate verifies the same proof)
$G16 export-vk --verifying-key /tmp/pred/predicate.vk --out /tmp/pred/predicate_vk.ak
```

**Verified end-to-end:** the sequence above produces `VALID`. The public
inputs are `pku, pkv, current_year, country_root, eligible=1`; the private
inputs `dob_year, country, Ru, Rv, S, sibling, direction` never leave the
holder's device. The resulting 192-byte proof + 5-field public list are exactly
what the Aiken `gate` validator (Phase 3) consumes.

> **Tip:** the same reproducible pattern is used for Steps 2 and 3 — only the
> circuit directory and its input generator change. See
> [`circom/Predicate/README.md`](../../circom/Predicate/README.md) for the
> rejected-tamper cases.

#### Is Groth16 on Cardano Actually Feasible?

**Yes.** Cardano's Plutus V3 has native BLS12-381 support: `bls12_381_G1_element`, `bls12_381_G2_element`, `bls12_381_millerLoop`, `bls12_381_finalVerify`, and scalar field operations.

| Concern | Reality |
|---------|---------|
| **Curve support** | Built-ins added specifically for ZK proof verification |
| **Verifier complexity** | ~3 Miller loops + 1 final pairing check + G1 MSMs; maps directly to Plutus V3 built-ins |
| **Execution budget** | A full Groth16 verification with 5 public inputs fits comfortably within current per-transaction limits |
| **Trusted setup** | Standard zkSNARK infrastructure; `vk` is a few kilobytes embedded as validator parameters |
| **Proving** | Entirely off-chain in the holder's wallet |

---

### Path B: NovaSlim e2e

Below is a complete end-to-end run of the same predicate flow using [`nova-slim`](https://github.com/paweljakubas/nova-slim/blob/master/README.md). All commands assume you are in the `bls/` repo root and `nova-slim` is built as a sibling directory.

```bash
# Build the nova-slim CLI (one time)
cargo build --release --manifest-path ../nova-slim/cli/Cargo.toml
NOVA=../nova-slim/cli/target/release/nova-slim
```

#### Phase 1 — Compile the step circuit & prepare witnesses (off-chain)

```bash
cd circom/Predicate
circom --prime bls12381 -l ../../node_modules/circomlib/circuits \
  predicate_nova.circom --r1cs --wasm --sym
cd ../..
```

Generate one JSON witness per step. For a composite predicate this is typically 255 steps:

```bash
python3 ../nova-slim/benchmarks/gen_step_witnesses.py \
  --wasm circom/Predicate/predicate_nova_js/predicate_nova.wasm \
  --initial credential_input.json \
  --steps 255 --dir steps/
```

#### Phase 2 — Fold (off-chain)

```bash
$NOVA fold --curve bls12-381 \
  --circuit circom/Predicate/predicate_nova.r1cs \
  --steps steps/ --out predicate.ivc.cbor
```

#### Phase 3 — Compress (off-chain)

```bash
$NOVA compress --slim --curve bls12-381 \
  --ivc predicate.ivc.cbor --out predicate_slim.proof.cbor
```

#### Phase 4 — Verify off-chain (optional)

```bash
$NOVA verify --curve bls12-381 \
  --ivc predicate.ivc.cbor --slim-proof predicate_slim.proof.cbor
```

#### Phase 5 — Deploy Gate Script (on-chain)

Deploy the Aiken validator parameterized with the expected `CircuitParams` and `PredicatePolicy`. The script uses the NovaSlim sumcheck verifier instead of a Groth16 pairing check. See [`aiken/nova`](../../aiken/nova/README.md).

#### Phase 6 — Submit unlock tx (on-chain)

The redeemer contains the slim proof (~1.0 KiB for a 7.7K-constraint step circuit) and public inputs. The Gate Script re-derives Fiat-Shamir challenges on-chain, runs the sumcheck verifier, and releases funds.

</details>

---

</details>

<details>
<summary><b>Step 2: Twisted ElGamal Extension (click to expand)</b></summary>

## Step 2: Twisted ElGamal Extension

<details>
<summary><b>Expand</b></summary>

Only use this if your use case requires hiding **amounts** (balances, transfer values) in addition to hiding identity. Twisted ElGamal is realizable on Cardano by substituting Ristretto255 with **BLS12-381 G1** — all required operations (point addition, scalar multiplication, negation, equality) are already in Plutus V3. The catch is that messages live in the exponent, so amounts must be split into `u16` limbs and range proofs added to the Groth16 circuit.

**Skip this if your use case is identity-only.** For identity-only selective disclosure (age verification, role checks, residency), encrypted balances are pure overhead.

```mermaid
graph LR
    subgraph OffChain["Off-Chain"]
        E1["Phase 1: Trusted Setup<br/>Amount-verification circuit → R1CS → SRS → vk + pk"]
        E2["Phase 2: Encrypt<br/>Split amount into u16 limbs, ElGamal-encrypt each"]
        E5["Phase 5: Proof Generation<br/>Prove each limb in-range in ZK"]
    end
    subgraph OnChain["On-Chain (Cardano)"]
        E3["Phase 3: Deploy Gate<br/>Aiken validator (vk)"]
        E4["Phase 4: Fund Gate<br/>Lock ADA; datum stores encrypted G1 points"]
        E6["Phase 6: Unlock tx<br/>Script verifies range proofs → releases amount"]
    end
    E1 -->|"Zk trusted setup → pass vk (dev)"| E3
    E2 -->|"Split amount to limbs + ElGamal-encrypt (holder)"| E5
    E3 -->|"Submit funding tx w/ datum ciphertexts (payer)"| E4
    E5 -->|"Prove limbs in-range in ZK (holder)"| E6
    E4 -->|"Submit unlock tx → verify range proofs → release (holder/gate)"| E6
```

| Aspect | Step 1 Only | + Twisted ElGamal |
|--------|-------------|-------------------|
| **On-chain state** | Unit datum | Datum stores encrypted G1 points |
| **Circuit complexity** | Signature + Merkle + comparison | Same + ElGamal equations + range decomposition |
| **What is hidden** | Identity + credential fields | Identity + credential fields + amounts |

If you go this route, the composition is: **predicate proof for identity + ElGamal encryption for amounts**, verified by a single Groth16 proof checked by the same Aiken Gate Script.

#### Circuits

Implemented (compiles clean, BLS12-381 scalar field) in [`circom/TwistedElGamal/`](../../circom/TwistedElGamal/README.md):

- `twisted_elgamal.circom` — prove knowledge of `(m, r)` for `E = r·G`, `C = m·H + r·PK` (JubJub).
- `limb_decompose.circom` — split an amount into `u16` limbs (the selective-disclosure primitive).
- `transfer.circom` — single monolithic transfer with value conservation + range checks.
- `twisted_elgamal_nova.circom` — **Nova IVC step**: one `u16` limb per step, `state_out = state_in + (new_limb − old_limb)`.

Compile (note the `-l` Circomlib include paths):

```bash
cd circom/TwistedElGamal
circom twisted_elgamal_nova.circom --r1cs --wasm --sym --prime bls12381 \
  -l ../EdDSAJubJub/node_modules/circomlib/circuits \
  -l ./node_modules/circomlib/circuits
cd ../..
```

#### Path A: Groth16 e2e (mention-only amounts)

The whole transfer in one monolithic `transfer.circom` proof (32 non-linear constraints), checked on-chain by the standard pairing check. Every command below assumes you are in the `bls/` repo root and uses the Rust CLIs from [`groth16-prover`](../../groth16-prover/README.md) / [`clis/trusted-setup`](../../clis/trusted-setup/README.md).

1. **Compile the transfer circuit & generate a witness** (off-chain):

```bash
cd circom/TwistedElGamal
circom transfer.circom --r1cs --wasm --sym --prime bls12381 \
  -l ../EdDSAJubJub/node_modules/circomlib/circuits \
  -l ./node_modules/circomlib/circuits
snarkjs wtns calculate transfer_js/transfer.wasm input_transfer.json witness.wtns
cd ../..
```

`input_transfer.json` supplies the private `amount` and the public `oldBalance` / `newBalance` (satisfying `newBalance == oldBalance - amount`).

2. **Run a dev ceremony** (one time per circuit — produces the proving/verifying keys):

```bash
cargo run --release --manifest-path clis/trusted-setup/Cargo.toml -- ceremony-dev \
  --circuit circom/TwistedElGamal/transfer.r1cs \
  --proving-key /tmp/transfer.pk \
  --verifying-key /tmp/transfer.vk
```

3. **Prove** (off-chain, holder device):

```bash
cargo run --release --manifest-path clis/groth16/Cargo.toml -- prove \
  --circuit circom/TwistedElGamal/transfer.r1cs \
  --witness circom/TwistedElGamal/witness.wtns \
  --proving-key /tmp/transfer.pk \
  --out /tmp/transfer.proof
```

4. **Verify** off-chain:

```bash
cargo run --release --manifest-path clis/groth16/Cargo.toml -- verify \
  --proof /tmp/transfer.proof \
  --public /tmp/transfer.pub \
  --verifying-key /tmp/transfer.vk
# → Verification result: VALID
```

5. **Export the verifying key to Aiken** (on-chain integration):

```bash
cargo run --release --manifest-path clis/groth16/Cargo.toml -- export-vk \
  --verifying-key /tmp/transfer.vk \
  --out /tmp/transfer_vk.ak
```

Paste the generated `VerificationKey` into the Gate Script's parameter block and submit `oldBalance` + `newBalance` as the public inputs in the redeemer, with the 192-byte `proof` alongside. See [`aiken/groth16/README.md`](../../aiken/groth16/README.md).

#### Path B: NovaSlim e2e (mention-only amounts)

A single transfer folded with Nova instead of a big monolithic Groth16 circuit. Every command below assumes you are in the `bls/` repo root with `nova-slim` built as a sibling:

```bash
NOVA=../nova-slim/cli/target/release/nova-slim
```

1. **Compile & generate limb witnesses** — decompose the transfer into `nLimbs` steps, one limb per step:

```bash
python3 ../nova-slim/benchmarks/gen_step_witnesses.py \
  --wasm circom/TwistedElGamal/twisted_elgamal_nova_js/twisted_elgamal_nova.wasm \
  --initial .input/teg_transfer.json \
  --steps 8 --dir teg_steps/
```

2. **Fold** the 8 limb-steps into one IVC proof:

```bash
$NOVA fold --curve bls12-381 \
  --circuit circom/TwistedElGamal/twisted_elgamal_nova.r1cs \
  --steps teg_steps/ --out teg.ivc.cbor
```

3. **Compress** to a slim (~KiB) proof:

```bash
$NOVA compress --slim --curve bls12-381 \
  --ivc teg.ivc.cbor --out teg_slim.proof.cbor
```

4. **Verify** off-chain:

```bash
$NOVA verify --curve bls12-381 \
  --ivc teg.ivc.cbor --slim-proof teg_slim.proof.cbor
```

The final folded state equals `−amount` (sum of `new_limb − old_limb` over all limbs), giving value conservation. Compute the `initial` state as `0` and validate the final `state_out` against the intended transfer amount.

</details>

---

</details>

<details>
<summary><b>Step 3: Privacy Pools & Shielded Transactions (click to expand)</b></summary>

## Step 3: Privacy Pools & Shielded Transactions

<details>
<summary><b>Expand</b></summary>

Steps 1 and 2 solve two independent problems: (1) hiding identity via predicate proofs, and (2) hiding amounts via Twisted ElGamal. **Step 3 composes both into a single system: a privacy pool where users can deposit, privately transfer, and withdraw funds without revealing their address, identity, or transaction value.**

```mermaid
graph LR
    subgraph OffChain["Off-Chain"]
        P1["Phase 1: Trusted Setup<br/>Pool circuit → R1CS → SRS → vk + pk"]
        P2["Phase 2: Deposits<br/>Commit notes into Merkle tree (root)"]
        P5["Phase 5: Proof Generation<br/>Holder proves note membership + fresh nullifier"]
    end
    subgraph OnChain["On-Chain (Cardano)"]
        P3["Phase 3: Deploy Pool<br/>Aiken validator (vk) + root state"]
        P4["Phase 4: Deposit tx<br/>Add note commitment, update root"]
        P6["Phase 6: Shielded spend tx<br/>Verify Merkle + nullifier + conservation → update root"]
    end
    P1 -->|"Zk trusted setup → pass vk (dev)"| P3
    P2 -->|"Build note commitments, pass Merkle root (depositor)"| P4
    P3 -->|"Pool holds root + nullifier set (pool contract)"| P4
    P5 -->|"Submit shielded-spend tx w/ ZK proof (holder)"| P6
    P4 -->|"Verify Merkle + nullifier + conservation → update root (pool)"| P6
```

| Aspect | Step 1 (Predicate Only) | Step 2 (+ ElGamal) | Step 3 (Privacy Pool) |
|--------|------------------------|-------------------|----------------------|
| **What is hidden** | Identity + credential fields | + Amounts | + Transaction graph |
| **On-chain state** | Unit datum | G1 ciphertexts | **Merkle root of note commitments** |
| **Circuit proves** | Signature + Merkle + comparison | + ElGamal + range constraints | **Merkle membership + range proofs + value conservation + nullifier uniqueness** |
| **Anonymity set** | All users of the same Gate | Same | **All users who ever deposited** |

The Pool Script maintains a Merkle root that evolves as notes are spent and created. The circuit is a direct composition of five gadgets already working end-to-end in `circom/`: Poseidon commitments, Merkle verification, range proofs, value conservation, and nullifier hashing. See [`groth16-prover/docs/F5_RESEARCH_DIRECTION.md`](../../groth16-prover/docs/F5_RESEARCH_DIRECTION.md) for the full constraint budget (~65K for 2-in/2-out/depth-20).

#### Circuits

Implemented (compiles clean, BLS12-381 scalar field) in [`circom/PrivacyPool/`](../../circom/PrivacyPool/README.md):

- `note.circom` — note commitment `Poseidon(Poseidon(nullifier, amount), blinding)` + `nullifier_hash`.
- `merkle.circom` — reusable Poseidon Merkle membership over a supplied leaf.
- `privacy_pool.circom` — **1-in / 2-out spend**: Merkle membership + nullifier-uniqueness + range checks + conservation (`in == out1 + out2 + fee`). ~7.1K constraints at depth 4.
- `privacy_pool_nova.circom` — **Nova IVC step**, one Merkle level per step (`state_out = Poseidon(switch(state_in, sibling, direction))`).
- `gen_privacy_input.py` / `gen_nova_privpool_steps.py` — off-chain witness builders.

Compile:

```bash
cd circom/PrivacyPool
circom privacy_pool.circom --r1cs --wasm --sym --prime bls12381 \
  -l ../RangeProof/node_modules/circomlib/circuits -l ./node_modules/circomlib/circuits
cd ../..
```

#### Path A: Groth16 e2e

```bash
# 1. Off-chain values
python3 circom/PrivacyPool/gen_privacy_input.py 4          # → circom/PrivacyPool/input.json
cd circom/PrivacyPool
snarkjs wtns calculate privacy_pool_js/privacy_pool.wasm input.json witness.wtns

# 2. Dev ceremony (--sparse for this circuit's size)
cargo run --release --manifest-path ../../clis/trusted-setup/Cargo.toml -- ceremony-dev --sparse \
  --circuit privacy_pool.r1cs --proving-key /tmp/pp.pk --verifying-key /tmp/pp.vk

# 3. Prove & verify
cargo run --release --manifest-path ../../clis/groth16/Cargo.toml -- prove --sparse \
  --circuit privacy_pool.r1cs --witness witness.wtns --proving-key /tmp/pp.pk --out /tmp/pp.proof
cargo run --release --manifest-path ../../clis/groth16/Cargo.toml -- verify \
  --proof /tmp/pp.proof --public /tmp/pp.pub --verifying-key /tmp/pp.vk
# → Verification result: VALID
```

**Verified e2e run** (depth 4): a 100-ADA input note → two outputs of 40 + 55 plus a 5-ADA fee, with a fresh nullifier/blinding per output. Public inputs (`merkle_root`, `nullifier_hash`, `out_commitment_1`, `out_commitment_2`, `fee`) are committed in the tree; the proof verifies as `VALID`.

#### Path B: NovaSlim e2e

Fold the 4 Merkle levels of the input note's path into a single proof (610-byte slim proof for 635-constraint steps):

```bash
NOVA=../nova-slim/cli/target/release/nova-slim

# 1. Chained step witnesses (leaf → root over `depth` levels)
python3 circom/PrivacyPool/gen_nova_privpool_steps.py \
  --wasm circom/PrivacyPool/privacy_pool_nova_js/privacy_pool_nova.wasm \
  --depth 4 --dir pp_steps/

# 2. Fold / compress / verify
$NOVA fold   --curve bls12-381 --circuit circom/PrivacyPool/privacy_pool_nova.r1cs \
  --steps pp_steps/ --out pp.ivc.cbor
$NOVA compress --slim --curve bls12-381 --circuit circom/PrivacyPool/privacy_pool_nova.r1cs \
  --steps pp_steps/ --out pp_slim.proof.cbor
$NOVA verify --curve bls12-381 --ivc pp.ivc.cbor --slim-proof pp_slim.proof.cbor
# → Verified 4 steps: slim sumcheck proof OK, state chain OK
```

The folded chain provably transforms the input note's commitment into the Merkle root; in a production pool a terminal constraint additionally asserts the range-conservation and non-nullifier checks of the spend before the pool updates its new root.

</details>

---

</details>

<details>
<summary><b>Step 3+ — F5: Scaling to Multi-User with Batch Verification (click to expand)</b></summary>

## Step 3+ — F5: Scaling to Multi-User with Batch Verification

<details>
<summary><b>Expand</b></summary>

Step 3 demonstrates a **single-user** privacy pool: one holder, one proof, one spend. **F5** ("Five") is the multi-user scaling layer: many holders share the same Merkle tree, submit independent proofs, and a bundler/relayer verifies them all in **one on-chain transaction** via batch verification.

```mermaid
graph LR
    subgraph SingleUser["Step 3 — Single User"]
        S1["User 1: deposit → spend<br/>1 proof → 1 tx<br/>~20% script CPU"]
    end

    subgraph MultiUser["F5 — Multi-User Batch"]
        M1["User 1: spend → proof₁"]
        M2["User 2: spend → proof₂"]
        M3["User N: spend → proof_N"]
        B["Bundler / Relayer"]
        V["On-chain validator<br/>verify_batch(proofs)<br/>N+3 pairings → 1 check"]
        M1 --> B
        M2 --> B
        M3 --> B
        B -->|"1 tx with N proofs"| V
    end

    S1 -->|"scale up"| MultiUser
```

### What changes from Step 3 to F5

| Aspect | Step 3 (single-user) | F5 (multi-user batch) |
|--------|---------------------|----------------------|
| Users per pool | 1 | **Many** |
| Spends per transaction | 1 | **N** |
| Proofs verified on-chain | 1 Groth16 (~20% CPU) | **1 batch check** (N+3 pairings) |
| Anonymity set | Just the depositor | **All users who ever deposited** |
| Transaction graph | Visible per-tx | **Hidden across the whole batch** |
| Pool state | Single root | **Shared root + nullifier log** |

### The prover evolution that makes F5 possible

Five successive Groth16 implementations turned a memory-bound, single-user demo into a scalable multi-user system:

| Implementation | What changed | Impact on F5 |
|---------------|-------------|--------------|
| **Impl 6 — Sparse** | Native sparse `.r1cs` parsing | **60× less RAM**, **4× faster prove** |
| **Impl 7 — h_scalar** | Collapse `h_query` MSM to one scalar | **2× smaller PK**, eliminates 55% prove bottleneck |
| **Impl 7 — Parallel** | Rayon parallel MSM assembly | **1.5–2×** faster on multi-core |
| **Impl 8 — Native blst** | C/ASM Pippenger MSM + pairing | **1.7–2.8×** faster hot paths |
| **Impl 11 — Batch verify** | N proofs → one multi-pairing product | **4.3×** faster at N=8, makes N-spends feasible in one tx |

### Measured on `privacy_pool.circom` (depth 4, ~7.1K constraints)

| Phase | Dense (old) | Sparse + h_scalar (current) | Speedup |
|-------|------------|----------------------------|---------|
| Ceremony | ~45 s, ~1.5 GiB | ~6.7 s, ~25 MiB | **6.7×** faster, **60×** less RAM |
| Prove | ~12 s, ~1.5 GiB | ~2.5 s, ~20 MiB | **4.8×** faster, **75×** less RAM |
| Verify (single) | ~60 ms | ~60 ms | Same |
| Verify (batch, N=4) | 4 × ~60 ms = ~240 ms | ~80 ms | **3.0×** |
| Verify (batch, N=8) | 8 × ~60 ms = ~480 ms | ~90 ms | **4.3×** |

### Architecture

```mermaid
graph LR
    subgraph OffChain["Off-Chain"]
        F1["Phase 1: Dev ceremony<br/>--sparse --h-scalar → .pk + .vk"]
        F2["Phase 2: Deposits<br/>N users commit notes → shared Merkle tree"]
        F5["Phase 5: Proof generation<br/>Each user: note → Groth16 proof (192 B)"]
    end
    subgraph OnChain["On-Chain (Cardano)"]
        F3["Phase 3: Deploy pool<br/>Aiken validator (vk) + root datum"]
        F4["Phase 4: Deposit txs<br/>Add commitments, update root"]
        F6["Phase 6: Batch spend tx<br/>verify_batch(proofs) → update root + nullifiers"]
    end
    F1 -->|"vk parameter"| F3
    F2 -->|"Merkle root"| F4
    F3 -->|"pool UTxO"| F4
    F5 -->|"bundler submits N proofs"| F6
    F4 -->|"new root"| F6
```

### How to run the F5 pipeline

```bash
# Full multi-user demo (4 users, depth 4, batch verify)
bash aiken/f5/demo/f5_e2e_groth16.sh

# Scaling sweep (1 → 16 users)
CONFIGS="4:1 6:4 6:8 6:16" bash aiken/f5/bench/bench_f5_groth16.sh

# Selective-disclosure pipeline (Steps 1 → 2 → 3 batch)
bash aiken/selective-disclosure/f5_pipeline_e2e.sh
```

For the complete implementation-by-implementation comparison, measured numbers, and CLI reproduction commands, see [`F5_GROTH16_EVOLUTION.md`](F5_GROTH16_EVOLUTION.md).

</details>

---

</details>

<details>
<summary><b>Step 4: Compliant Shielded Transfer (Viewing-Key Auditor Reveal) (click to expand)</b></summary>

## Step 4: Compliant Shielded Transfer (Viewing-Key Auditor Reveal)

<details>
<summary><b>Expand</b></summary>

Steps 1–3 deliver privacy by default, but production systems also need **oversight**.
Step 4 layers a designated-auditor reveal on top of Step 3's shielded pool: the same
privacy-pool spend (reused verbatim) additionally encrypts the private input amount
to an **auditor's public key** with Twisted ElGamal, so the pool hides identity and
the transaction graph while the auditor — and only the auditor, holding the viewing
key `sk_audit` — can decrypt the amount.

```mermaid
graph LR
    subgraph OffChain["Off-Chain"]
        A1["Phase 1: Trusted Setup<br/>Viewable pool circuit → R1CS → SRS → vk + pk"]
        A2["Phase 2: Deposit + Auditor<br/>Pin pk_audit; commit notes; E, C made public"]
        A5["Phase 5: Proof Generation<br/>Shielded spend + ElGamal-encrypt amount to pk_audit"]
        A7["Phase 7: Auditor Reveal<br/>C - sk_audit*E = amount*H (viewing key)"]
    end
    subgraph OnChain["On-Chain (Cardano)"]
        A3["Phase 3: Deploy Pool<br/>Aiken validator (vk) + whitelisted pk_audit"]
        A4["Phase 4: Fund / Deposit<br/>Lock ADA"]
        A6["Phase 6: Shielded spend tx<br/>Verify Merkle + nullifier + ciphertext → update root"]
    end
    A1 -->|"Zk trusted setup → pass vk (dev)"| A3
    A2 -->|"Deposit, pin pk_audit, E/C public (depositor/auditor)"| A4
    A3 -->|"Pool whitelists pk_audit (pool contract)"| A4
    A5 -->|"Submit shielded-spend tx w/ ZK proof (holder)"| A6
    A4 -->|"Verify Merkle + nullifier + ElGamal ciphertext → update root (pool)"| A6
    A6 -->|"Reveal C - sk_audit*E = amount*H (auditor, viewing key)"| A7
```

```
E = r * G                       ephemeral component (public)
C = in_amount * H + r * pk_audit   commitment   (public)
in_amount * H = C - sk_audit * E   viewing-key reveal (auditor decrypts)
```

| Aspect | Step 3 (Privacy Pool) | Step 4 (+ Viewing-Key Audit) |
|--------|----------------------|------------------------------|
| **What is hidden** | Identity + amount + transaction graph | Same, **except from the designated auditor** |
| **On-chain state** | Merkle root of note commitments | + public `pk_audit`, `E`, `C` (auditor ciphertext) |
| **Circuit proves** | Merkle + range + conservation + nullifier | Same **+** ElGamal encryption of `in_amount` to `pk_audit` |
| **Regulatory** | Offline/absent | Auditor reveals per-tx amount on demand |

**Circuits** in [`circom/PrivacyPool/`](../../circom/PrivacyPool/README.md):

- `privacy_pool_lib.circom` — the Step 3 `PrivacyPool` template extracted into an
  include-only library (kept identical; `privacy_pool.circom` now just adds its `main`).
- `privacy_pool_viewable.circom` — **Groth16**: Step 3 pool + `TwistedElGamalEncrypt`
  of `in_amount` to `pk_audit`; public because `E[2], C[2]` are outputs. ~13K non-linear
  constraints (depth 4).
- `elgamal_viewkey_nova.circom` — **NovaSlim step**: encrypt the amount to the auditor;
  the public IVC state (`wit[1]`) is a Poseidon commitment to the ciphertext, so the
  slim proof binds the `(E, C)` the prover reveals off-chain. ~2.1K non-linear constraints.
- `privacy_pool.circom` / `privacy_pool_nova.circom` / `note.circom` / `merkle.circom` —
  unmodified, reused from Step 3.
- `gen_viewable_input.py` — witness builder that reuses `gen_privacy_input.generate()`,
  derives the auditor keypair, and runs the **off-chain decrypt check**
  (`C - sk_audit*E == amount*H`, recovering e.g. `in_amount = 100`).

A policy layer (not enforced in-circuit) pins `pk_audit` to the pool's registered
auditor; the on-chain gate can whitelist that public key.

**Verified e2e** (both paths, see [`step4/README.md`](step4/README.md) for the measured
comparison): `privacy_pool_viewable.circom` proves `VALID` with the auditor revealing
`in_amount = 100`; `elgamal_viewkey_nova.circom` folds+verifies with `state chain OK`
(684 B slim proof) and the same reveal.

</details>

---

</details>

<details>
<summary><b>Step 5: Full Auditor Reveal (Amount + Recipient Address) (click to expand)</b></summary>

## Step 5: Full Auditor Reveal (Amount + Recipient Address)

<details>
<summary><b>Expand</b></summary>

Step 4 let a designated auditor decrypt the **amount**. Step 5 extends the
viewing-key reveal so the auditor can additionally decrypt the **recipient
address / identity**. The shielded privacy-pool spend (Step 3, reused verbatim)
now carries a *multi-message* Twisted ElGamal ciphertext to **one** auditor
public key using **shared** ephemeral randomness `r`, encrypting the amount
**and** the recipient address (split into two `u16` limbs):

```
E     = r * G                           shared ephemeral (public)
C     = in_amount  * H + r * pk_audit   amount ciphertext   (public)
C_a0  = addr_limb0 * H + r * pk_audit   address low  u16 limb (public)
C_a1  = addr_limb1 * H + r * pk_audit   address high u16 limb (public)

m * H = C_x - sk_audit * E              auditor reveal (off-chain decrypt)
addr  = limb0 + 2^16 * limb1            reassemble recipient address
```

The address is bound to the spend via a public commitment
`addr_commitment = Poseidon(recipient_addr, nullifier)`, so the auditor can
verify the decrypted address against the chain. Only the auditor holding
`sk_audit` sees both the amount and the recipient; everyone else sees only
ciphertexts and the transaction graph stays hidden.

```mermaid
graph LR
    subgraph OffChain["Off-Chain"]
        D1["Phase 1: Trusted Setup<br/>Full-reveal pool circuit → R1CS → SRS → vk + pk"]
        D2["Phase 2: Deposit + Auditor<br/>Pin pk_audit; commit notes; E, C, C_a public"]
        D5["Phase 5: Proof Generation<br/>Shielded spend + ElGamal-encrypt amount + address to pk_audit"]
        D7["Phase 7: Auditor Reveal<br/>C - sk_audit*E = amount*H; C_a - sk_audit*E = addr limbs"]
    end
    subgraph OnChain["On-Chain (Cardano)"]
        D3["Phase 3: Deploy Pool<br/>Aiken validator (vk) + whitelisted pk_audit"]
        D4["Phase 4: Fund / Deposit<br/>Lock ADA"]
        D6["Phase 6: Shielded spend tx<br/>Verify Merkle + nullifier + ciphertexts → update root"]
    end
    D1 -->|"Zk trusted setup → pass vk (dev)"| D3
    D2 -->|"Deposit, pin pk_audit, E/C/C_a public (depositor/auditor)"| D4
    D3 -->|"Pool whitelists pk_audit (pool contract)"| D4
    D5 -->|"Submit shielded-spend tx w/ ZK proof (holder)"| D6
    D4 -->|"Verify Merkle + nullifier + ElGamal ciphertexts → update root (pool)"| D6
    D6 -->|"Reveal amount + address via sk_audit (auditor, viewing key)"| D7
```

| Aspect | Step 3 (Privacy Pool) | Step 4 (+ Amount Reveal) | Step 5 (+ Address Reveal) |
|--------|----------------------|--------------------------|---------------------------|
| **What is hidden** | Identity + amount + graph | Same, **except amount from auditor** | Same, **except amount + address from auditor** |
| **On-chain state** | Merkle root | + public `pk_audit`, `E`, `C` | + `addr_commitment`, `C_a0`, `C_a1` |
| **Circuit proves** | Merkle + range + conservation + nullifier | + ElGamal of `in_amount` | + multi-message ElGamal of `in_amount` **and** `recipient_addr` (2 limbs, shared `r`) |
| **Auditor decrypts** | — (absent) | amount | **amount + recipient address** |

**Circuits** in [`circom/PrivacyPool/`](../../circom/PrivacyPool/README.md):

- `privacy_pool_viewable_addr.circom` — **Groth16**: full Step 3 pool + a
  multi-message `TwistedElGamalEncrypt` of `in_amount` and the two address limbs
  to `pk_audit` (shared `r`). Public `E, C, C_a0, C_a1` + `addr_commitment`.
  ~33.6K non-linear constraints (depth 4).
- `elgamal_viewkey_addr_nova.circom` — **NovaSlim step**: folds the multi-message
  auditor encryption as a single Nova step; the public IVC state (`wit[1]`) is a
  Poseidon commitment to the shared `E` and the three `C` points. ~5.8K
  non-linear constraints.
- `privacy_pool_viewable.circom` / `privacy_pool.circom` / `privacy_pool_nova.circom`
  / `note.circom` / `merkle.circom` / `elgamal_viewkey_nova.circom` — unmodified,
  reused from Steps 3/4.
- `gen_viewable_addr_input.py` — witness builder reusing `gen_privacy_input.generate()`,
  deriving the auditor keypair, and running the **off-chain decrypt checks**
  (recovers `in_amount`, both address limbs, reassembles `recipient_addr`, and
  checks `Poseidon(addr, nullifier) == addr_commitment`).

A policy layer (not enforced in-circuit) pins `pk_audit` to the pool's
registered auditor; the on-chain gate can whitelist that public key.

**Verified e2e** (both paths, see [`step5/README.md`](step5/README.md) for the
measured comparison): `privacy_pool_viewable_addr.circom` proves `VALID` with the
auditor revealing `in_amount = 100` and `recipient_addr = 0x1234`;
`elgamal_viewkey_addr_nova.circom` folds+verifies with `state chain OK`
(758 B slim proof) and the same reveal.

</details>

---

</details>

<details>
<summary><b>Step 6: Multi-User Batch Pool with Full Auditor Reveal (click to expand)</b></summary>

## Step 6: Multi-User Batch Pool with Full Auditor Reveal

<details>
<summary><b>Expand</b></summary>

> **One-line summary:** N users shielded-spend from a shared pool; each spend encrypts amount + recipient address to a designated auditor; all N proofs are verified in **one on-chain batch check** (N+3 pairings). The auditor decrypts every amount and address off-chain.

Step 6 is the **capstone**: it marries F5 (multi-user batch verification) with Step 5 (full auditor reveal). A production deployment gets both privacy *and* oversight at scale.

```mermaid
graph LR
    subgraph OffChain["Off-Chain"]
        S1["Phase 1: Dev ceremony<br/>privacy_pool_viewable_addr.circom → .pk + .vk"]
        S2["Phase 2: Deposits<br/>N users commit notes → shared Merkle tree"]
        S5["Phase 5: Proof generation<br/>Each user: shielded spend + encrypt amount + addr to pk_audit"]
        S7["Phase 7: Auditor reveal<br/>sk_audit decrypts all amounts + addresses from public ciphertexts"]
    end
    subgraph OnChain["On-Chain (Cardano)"]
        S3["Phase 3: Deploy pool<br/>Aiken validator (vk) + whitelisted pk_audit"]
        S4["Phase 4: Deposit txs<br/>Add commitments, update root"]
        S6["Phase 6: Batch spend tx<br/>verify_batch(proofs) → update root + nullifiers"]
    end
    S1 -->|"vk parameter"| S3
    S2 -->|"Merkle root"| S4
    S3 -->|"pool UTxO"| S4
    S5 -->|"bundler submits N proofs"| S6
    S4 -->|"new root"| S6
    S6 -->|"public E/C/C_a0/C_a1 per user"| S7
```

### Per-user flow

Each user's spend is a `privacy_pool_viewable_addr.circom` proof:

```
Public inputs  : merkle_root, nullifier_hash, out_commitment_1,
                 out_commitment_2, fee, pk_audit[2], addr_commitment
Public outputs : E[2], C[2], C_a0[2], C_a1[2]

E     = r * G
C     = in_amount   * H + r * pk_audit
C_a0  = addr_limb0  * H + r * pk_audit
C_a1  = addr_limb1  * H + r * pk_audit
```

The auditor holding `sk_audit` recovers:

```
amount     = dlog( C  - sk_audit * E )
addr_limb0 = dlog( C_a0 - sk_audit * E )
addr_limb1 = dlog( C_a1 - sk_audit * E )
recipient_addr = addr_limb0 + 2^16 * addr_limb1
```

Because the ciphertexts are **public outputs** of the circuit, they appear on-chain. The auditor scans the chain and runs the decrypt off-chain. No one else can do this without `sk_audit`.

### What changes from Step 5 to Step 6

| Aspect | Step 5 (single-user) | **Step 6 (multi-user batch)** |
|--------|---------------------|------------------------------|
| Users per pool | 1 | **N** |
| Spends per transaction | 1 | **N** |
| Proofs verified on-chain | 1 Groth16 (~20% CPU) | **1 batch check** (N+3 pairings) |
| Amount audit | per-tx decrypt | **per-batch decrypt** |
| Address audit | per-tx decrypt | **per-batch decrypt** |
| Anonymity set | Just the depositor | **All users who ever deposited** |

### Measured on `privacy_pool_viewable_addr.circom` (depth 4)

| Phase | Single verify × N | Batch verify (Impl 11) | Speedup |
|-------|-------------------|------------------------|---------|
| N = 4 | 0.24 s | 0.08 s | **3.0×** |
| N = 8 | 0.39 s | 0.09 s | **4.3×** |

For N=8, single verify would need **~160%** of script budget (impossible in one tx). Batch verify needs **~28%** — well within budget.

### CLI

```bash
# Groth16 batch path (default: 4 users, depth 4)
./aiken/selective-disclosure/step6/groth16_e2e.sh

# Scale up
USERS=8 DEPTH=6 ./aiken/selective-disclosure/step6/groth16_e2e.sh

# NovaSlim path (per-user verify, no batch yet)
./aiken/selective-disclosure/step6/novaslim_e2e.sh
```

The Groth16 script emits per-user `.proof`/`.pub` files, a shared `pp_vk.ak`, and `auditor_meta.json` containing the decrypt data for every user. The NovaSlim script emits per-user `.ivc.cbor` + `_slim.proof.cbor` files.

See [`step6/README.md`](step6/README.md) for the full comparison table and on-chain integration notes.

</details>

---

</details>

<details>
<summary><b>Runnable e2e Scripts & Timing (click to expand)</b></summary>

## Runnable e2e Scripts & Timing

<details>
<summary><b>Expand</b></summary>

Every step has a `step{N}/` directory of runnable scripts (`aiken/selective-disclosure/step{N}/`) that reproduce the e2e from scratch. Steps 1–8 and 10–12 have working Groth16/NovaSlim e2e scripts as indicated below. Step 9 has a working e2e script and a scaffold circuit; the embedded pairing arithmetic is TODO.

```text
aiken/selective-disclosure/
├── step1/  groth16_e2e.sh   novaslim_e2e.sh   README.md   (Predicate)
├── step2/  groth16_e2e.sh   novaslim_e2e.sh   README.md   (Twisted ElGamal)
├── step3/  groth16_e2e.sh   novaslim_e2e.sh   README.md   (Privacy Pool)
├── step4/  groth16_e2e.sh   novaslim_e2e.sh   README.md   (Compliant Shielded Transfer)
├── step5/  groth16_e2e.sh   novaslim_e2e.sh   README.md   (Full Auditor Reveal)
├── step6/  groth16_e2e.sh   novaslim_e2e.sh   README.md   (Multi-User Batch + Audit)
├── step7/  groth16_e2e.sh   novaslim_e2e.sh   README.md   (Revocable Predicate)
├── step8/  groth16_e2e.sh   novaslim_e2e.sh   README.md   (Anonymous Delegation)
├── step9/  groth16_nova_meta_e2e.sh           README.md   (Recursive Aggregation — scaffold)
├── step10/ groth16_e2e.sh   novaslim_e2e.sh   README.md   (Dynamic Multi-Auditor)
├── step11/ groth16_e2e.sh   novaslim_e2e.sh   README.md   (Private Token Lifecycle)
└── step12/ groth16_e2e.sh   novaslim_e2e.sh   README.md   (Admin-Mandated Auditor)
```

Run from the repo root (or anywhere; repo root is auto-detected):

```bash
./aiken/selective-disclosure/step1/groth16_e2e.sh    # Groth16 — full pipeline
./aiken/selective-disclosure/step1/novaslim_e2e.sh   # NovaSlim — needs nova-slim CLI
```

The Groth16 scripts emit the Aiken `*_vk.ak` source for the `aiken/groth16`
gate validator; the NovaSlim scripts emit the `.ivc.cbor` + `.slim.proof.cbor`
consumed by the `nova-slim/cardano/nova-slim-verifier` on-chain validator.

### Per-step comparison table

Each step's own README runs **both** proof paths (Groth16 + NovaSlim) and
compares them — preparation, prove-generation, verification, and proof size —
in a table:

- [`step1/README.md`](step1/README.md) — Predicate
- [`step2/README.md`](step2/README.md) — Twisted ElGamal
- [`step3/README.md`](step3/README.md) — Privacy Pool
- [`step4/README.md`](step4/README.md) — Compliant Shielded Transfer (viewing-key auditor reveal)
- [`step5/README.md`](step5/README.md) — Full Auditor Reveal (amount + recipient address)
- [`step6/README.md`](step6/README.md) — Multi-User Batch Pool with Full Auditor Reveal
- [`step7/README.md`](step7/README.md) — Revocable Predicate Proofs (expiry + revocation)
- [`step8/README.md`](step8/README.md) — Anonymous Delegation & Proxy Re-Encryption
- [`step9/README.md`](step9/README.md) — Recursive Proof Aggregation (Nova-folded batches — research)
- [`step10/README.md`](step10/README.md) — Dynamic Multi-Auditor Privacy Pool (active-set Merkle tree)
- [`step11/README.md`](step11/README.md) — Private Token Lifecycle (Pedersen commitments in the pool)
- [`step12/README.md`](step12/README.md) — Admin-Mandated Auditor (datum-bound disclosure policy)

See those READMEs for the measured numbers rather than repeating them here.

### F5 multi-user batch pipeline (Step 3 scaled)

The standalone F5 demo (`aiken/f5/demo/`) shows a multi-user privacy pool with **batch verification** (N proofs → one multi-pairing product). A pipeline script connects it to the selective-disclosure steps:

```bash
./aiken/selective-disclosure/f5_pipeline_e2e.sh
```

This runs Step 1 (predicate), Step 2 (ElGamal), and Step 3 (F5 batch pool) in sequence, placing artifacts under `/tmp/sd_pipeline/`:

- `step1/` — predicate proof + Aiken vk
- `step2/` — ElGamal transfer proof + Aiken vk
- `step3/` — F5 batch proofs + scenario + timings (batch speedup printed)

Options:

```bash
USERS=8 DEPTH=6 ./aiken/selective-disclosure/f5_pipeline_e2e.sh
WITH_AUDITOR=1 ./aiken/selective-disclosure/f5_pipeline_e2e.sh   # also run Step 4
```

The script demonstrates how credential eligibility (Step 1) and confidential amounts (Step 2) feed into a shared multi-user pool whose batch spends are verified with the `groth16/batch` batched verifier (`aiken/groth16/lib/groth16/batch.ak`).

</details>

---

</details>

<details>
<summary><b>Step 7: Revocable Predicate Proofs (Expiry + Revocation) (click to expand)</b></summary>

## Step 7: Revocable Predicate Proofs (Expiry + Revocation)

<details>
<summary><b>Expand</b></summary>

> **One-line summary:** Credentials now have an **expiry** and can be **revoked** by the issuer. The holder proves both that the credential is still valid (not expired) and that it is **not** in the issuer's revocation tree.

Step 1 proved credential eligibility once. Step 7 makes credentials **live**: they expire after a set date and can be revoked by the issuer at any time.

| | Step 1 (Predicate) | **Step 7 (Revocable)** |
|---|---|---|
| **Expiry** | ❌ none | **✅** `expiry_year >= current_year` |
| **Revocation** | ❌ none | **✅** Sparse-Merkle-Tree non-membership |
| **On-chain check** | predicate only | predicate + expiry + revocation |

### Sparse Merkle Tree non-membership

The issuer maintains an SMT where revoked credentials are inserted at position `claims_msg % 2^depth` with leaf value `Poseidon(claims_msg, 0)`. The holder proves non-revocation by showing the path from the default empty leaf (`0`) at their position to the published `revocation_root`.

```mermaid
graph LR
    I["Issuer maintains revocation SMT"] --> R["Publish revocation_root on-chain"]
    H["Holder computes claims_msg"] --> P["Generate SMT non-membership proof"]
    R --> G["Gate Script verifies root"]
    P --> G
```

### Circuit additions

- `expiry_year` (public) — checked with `GreaterEqThan`
- `revocation_root` (public) — root of issuer's revocation SMT
- `revocation_sibling[depth]`, `revocation_direction[depth]` (private) — Merkle path proving leaf = 0

### CLI

```bash
./aiken/selective-disclosure/step7/groth16_e2e.sh
./aiken/selective-disclosure/step7/novaslim_e2e.sh
```

Both paths compile `predicate_revocable_depth2.circom` / `predicate_revocable_nova.circom` and verify the proof as `VALID` / `state chain OK`.

See [`step7/README.md`](step7/README.md) for the full comparison and security notes.

</details>

---

</details>

<details>
<summary><b>Step 8: Anonymous Delegation & Proxy Re-Encryption (click to expand)</b></summary>

## Step 8: Anonymous Delegation & Proxy Re-Encryption

<details>
<summary><b>Expand</b></summary>

> **One-line summary:** A holder delegates proof-generation rights to a **proxy** (relayer, wallet service) without revealing the credential witness. The proxy generates ZK proofs on behalf of the holder but cannot forge proofs for other holders or circuits.

Step 1 required the holder to generate the proof themselves. Step 8 enables **delegation**: the holder signs a time-bounded delegation token authorizing a specific proxy to generate proofs for their credential.

| | Step 1 (Predicate) | **Step 8 (Delegatable)** |
|---|---|---|
| **Delegation** | ❌ none | **✅** proxy can generate proofs |
| **Proxy binding** | ❌ none | **✅** signature binds proxy to credential |
| **Expiry** | ❌ none | **✅** delegation has time limit |

### Delegation token

The holder signs:

```
delegation_msg = PoseidonT6(proxy_pku, proxy_pkv, delegation_expiry, 0, 0, 0)
delegation_sig  = EdDSA_Sign(holder_sk, delegation_msg)
```

The circuit verifies:
1. Credential predicate (as before)
2. `holder_pk = holder_sk * G`
3. `EdDSA_Verify(holder_pk, delegation_sig, delegation_msg)`
4. `delegation_expiry >= current_year`

### Security properties

| Property | Guarantee |
|----------|-----------|
| Proxy cannot forge | Without `holder_sk`, no valid delegation token |
| Proxy cannot replay | Token bound to `proxy_pk` and `expiry` |
| Proxy cannot sub-delegate | No re-delegation mechanism in circuit |
| Expiry limits exposure | Token invalid after `delegation_expiry` |

### CLI

```bash
./aiken/selective-disclosure/step8/groth16_e2e.sh
./aiken/selective-disclosure/step8/novaslim_e2e.sh
```

See [`step8/README.md`](step8/README.md) for future extensions (threshold delegation, hierarchical delegation, revocable delegation).

</details>

---

</details>

<details>
<summary><b>Step 9: Recursive Proof Aggregation (Nova-Folded Batches) (click to expand)</b></summary>

## Step 9: Recursive Proof Aggregation (Nova-Folded Batches)

<details>
<summary><b>Expand</b></summary>

> **Research scaffold.** Wrap Groth16 batch verifications (Step 6) inside Nova IVC steps, so that many epoch-sized batches fold into one transparent proof. A three-tier hierarchy: individual spend → batch check → recursive batch proof.
>
> ⚠️ **Honest status:** The MetaBatchStep circuit is a **scaffold**. The embedded Groth16 batch pairing check (Miller loop + final exponentiation on BLS12-381 in R1CS) is marked **TODO** — it requires ~500K–2M constraints and is not yet implemented. The circuit **does** implement the state transition (Merkle root update, nullifier accumulator, batch commitment hashing) and compiles cleanly.

### The problem

Step 6 verifies N spends in one transaction. Step 9 answers: "what if I have 10,000 spends per day?" You cannot put 10,000 proofs in one batch — the redeemer would exceed Cardano's tx size limit. But you can **fold batch proofs across epochs**:

| Tier | What it does | Proof size | Ceremony? |
|------|-------------|------------|-----------|
| **Tier 1** — Individual spend | Groth16 proof per user | 192 B | per-circuit |
| **Tier 2** — Epoch batch | Groth16 `verify_batch` (N+3 pairings) | implicit | same vk |
| **Tier 9** — Meta-batch | Nova fold over K epoch batches | ~0.4–1.5 KiB (sumcheck) | **none** |

### Architecture

```mermaid
graph TB
    subgraph Epoch1["Epoch 1 (e.g., 8 spends)"]
        E1B["Groth16 batch verify → valid"]
    end
    subgraph EpochK["Epoch K"]
        EKB["Groth16 batch verify → valid"]
    end
    subgraph NovaFold["Nova Folding Layer (nova-slim)"]
        F0["U_0 = (root_0, nullifier_0, vk_hash)"]
        F1["fold(U_0, epoch_1) → U_1"]
        FK["fold(U_{K-1}, epoch_K) → U_K"]
    end
    subgraph Final["Final Verification"]
        C["compress(U_K) → slim proof"]
        V["verify(sumcheck) — ONE check"]
    end
    E1B --> F1
    EKB --> FK
    F0 --> F1 --> FK
    FK --> C --> V
```

### What is implemented (scaffold)

- ✅ **MetaBatchStep circuit** (`circom/MetaBatch/groth16_batch_verifier_nova.circom`) — correct interface, state transition, batch commitment hashing
- ✅ **Witness generator** (`circom/MetaBatch/gen_meta_batch_input.py`) — consumes Step 6 epoch outputs
- ✅ **e2e script** (`step9/groth16_nova_meta_e2e.sh`) — full pipeline: Step 6 → witness → compile → fold → compress → verify
- ✅ **nova-slim integration** — reuses existing `fold`/`compress`/`verify` CLI

### What remains (TODO)

- ⏳ **Embedded pairing arithmetic** — Miller loop + final exponentiation in R1CS (~500K–2M constraints)
- ⏳ **Full batch verifier in R1CS** — verify all N Groth16 proofs inside the step circuit

See [`step9/README.md`](step9/README.md) for the full architecture, estimated constraint budget, and roadmap to completion.

</details>

</details>

<details>
<summary><b>Step 10: Dynamic Multi-Auditor Privacy Pool (click to expand)</b></summary>

## Step 10: Dynamic Multi-Auditor Privacy Pool

> **One-line summary:** Replace the single hard-coded auditor with a **Merkle active-set of auditors**.  Each spend encrypts amount + recipient address to one active auditor, and the circuit proves `pk_audit` is in the current `auditor_root`.  Auditors can join after setup and can be revoked.

Step 6 encrypts every spend to a single `pk_audit` fixed at trusted-setup time.
Step 10 generalises this to a **dynamic set**:

| | Step 6 | **Step 10** |
|---|---|---|
| Auditors | 1 fixed | **N active** |
| Join after setup | ❌ | **✅** insert key → new root |
| Replace / revoke | ❌ | **✅** rebuild tree → new root |
| Holder choice | none | **any active auditor** |

The active set is a Merkle tree whose leaves are `Poseidon(pk_audit.x, pk_audit.y)`.
The spend circuit adds a standard `PoseidonMerklePath` membership proof for the
chosen auditor, binding the spend to the current `auditor_root` public input.
The on-chain gate checks that this root matches the root stored in the pool
datum.  Admin updates to the root are ordinary transactions; no new trusted
setup is required.

```bash
./aiken/selective-disclosure/step10/groth16_e2e.sh     # multi-auditor batch
./aiken/selective-disclosure/step10/novaslim_e2e.sh    # needs nova-slim CLI
```

Overrides: `USERS=`, `AUDITORS=`, `DEPTH=`, `AUDITOR_DEPTH=`, `SEED=`, `OUT=`.

**Forward-secrecy caveat:** revoking an auditor stops future spends from using
them, but past on-chain ciphertexts remain decryptable by that auditor's
`sk_audit`.  If retroactive rotation is required, combine Step 10 with Step 8's
proxy re-encryption machinery.

See [`step10/README.md`](step10/README.md) for the full design, circuit files,
and operational lifecycle.

</details>

</details>

<details>
<summary><b>Step 11: Private Token Lifecycle (click to expand)</b></summary>

## Step 11: Private Token Lifecycle

> **One-line summary:** Step 10's dynamic-auditor pool, but every spend is bound to real Pedersen token commitments.  The circuit proves token-value conservation across the spend, bridging a CIP-113-style private token to the privacy pool.

Step 10 hid the sender, amount, and graph while supporting multiple auditors.
Step 11 adds the **asset layer**:

| | Step 10 | **Step 11** |
|---|---|---|
| Asset | Abstract pool note | **Pedersen token commitment** |
| Conservation | Pool-note arithmetic | **Pool + token commitments** |
| Mint/burn semantics | None | **Input → two output commitments** |
| Ledger view | Nothing | **Token UTxOs carrying commitments** |

The token commitment uses the same generators as Twisted ElGamal:

```
C_token = value * H + blinding * G     (G = BASE8, H = 2*G)
```

The circuit proves:

```
token_in_value  = token_out1_value + token_out2_value + fee
in_amount       = token_in_value
out_amount_1    = token_out1_value
out_amount_2    = token_out2_value
```

so the contract can enforce mint/burn of real token UTxOs without learning the
values.  Amount and recipient address are still encrypted to a dynamically
chosen active auditor.

```bash
# Groth16 (trusted setup, small proofs, batched verification)
./aiken/selective-disclosure/step11/groth16_e2e.sh

# NovaSlim (transparent setup, one folded step per spend)
./aiken/selective-disclosure/step11/novaslim_e2e.sh
```

Overrides: `USERS=`, `AUDITORS=`, `DEPTH=`, `AUDITOR_DEPTH=`, `SEED=`, `OUT=`.

Constraint count at depth 4 / auditor-depth 4 is **~58K** non-linear constraints;
the Groth16 proof size remains **192 bytes**.  The NovaSlim slim proof is
**869 bytes** with no trusted setup.

See [`step11/README.md`](step11/README.md) for the full design, circuit files,
and the CIP-113 mapping.

</details>

<details>
<summary><b>Step 12: Admin-Mandated Auditor (click to expand)</b></summary>

## Step 12: Admin-Mandated Auditor

> **One-line summary:** Step 10's dynamic auditor set, but the pool admin mandates which active auditor receives disclosures. Holders must encrypt to the datum-bound mandated auditor; the circuit proves equality and active-set membership.

Step 10 lets the holder choose any active auditor. Step 12 moves that right to pool policy:

| | Step 10 | **Step 12** |
|---|---|---|
| **Disclosure right** | holder selects active auditor | **admin mandates auditor** |
| **Circuit check** | `pk_audit ∈ auditor_root` | **`pk_audit == mandated_pk_audit` AND `pk_audit ∈ auditor_root`** |
| **Datum/gate binding** | `auditor_root` | **`auditor_root` + `mandated_pk_audit`** |
| **Rotation** | active set update | active set and/or mandated-auditor update |
| **Use case** | holder discretion / jurisdiction choice | compliance policy / assigned regulator |

```bash
./aiken/selective-disclosure/step12/groth16_e2e.sh
./aiken/selective-disclosure/step12/novaslim_e2e.sh
```

See [`step12/README.md`](step12/README.md) for roles, diagrams, circuits, and e2e artifacts.

</details>

</details>

<details>
<summary><b>Comparison with CIP proposal: Native Confidential Transfers (click to expand)</b></summary>

## Comparison with CIP proposal: Native Confidential Transfers

A parallel proposal aims to hide transaction amounts at the **ledger layer** using Pedersen commitments over ristretto255 and Bulletproofs range proofs. Our research demonstrates that **the same amount confidentiality is achievable within Cardano's existing BLS12-381 primitive set** — without new curves, without new proof systems, and without a hard fork.

| Aspect | CIP proposal (Ledger-Native) | Our Research (Smart-Contract ZK) |
|--------|------------------------------|----------------------------------|
| **Amounts hidden?** | ✅ Yes | ✅ Yes |
| **Identity hidden?** | ❌ No | ✅ Yes |
| **Curve** | ristretto255 (NEW) | BLS12-381 G1 (already live) |
| **Hard fork required** | ✅ Yes | ❌ No |
| **Proof verification cost** | O(n log n) (Bulletproofs) | **O(1)** (Groth16) |
| **Script address support** | ❌ Deferred | ✅ Core architecture |

---

</details>

<details>
<summary><b>Compliance & Auditability (click to expand)</b></summary>

## Compliance & Auditability

Privacy-by-default does not mean absence of oversight. Production deployments can layer compliance on top without weakening privacy.

| Mechanism | How It Works |
|-----------|--------------|
| **Per-credential auditing** | Issuer encrypts a viewing key to auditor keys at issuance; no per-transaction overhead — now demonstrated end-to-end in [Step 4](#step-4-compliant-shielded-transfer-viewing-key-auditor-reveal) (private amount ElGamal-encrypted to the auditor, recoverable only by `sk_audit`) and [Step 5](#step-5-full-auditor-reveal-amount--recipient-address) (amount **and** recipient address encrypted, recoverable only by `sk_audit`) |
| **Permissioned gates** | Gate Script checks an additional on-chain policy (KYC registry, rate limit, allowlist) alongside the ZK proof |
| **Emergency controls** | Revocation (new Merkle root), global pause (`is_active` flag), freeze (frozen set), coercion resistance (proofs never reveal field values) |
| **Forensic Data Escrow** | Non-sensitive metadata encrypted to a governance multi-sig; decryptable under defined circumstances without exposing credential fields |

---

</details>

<details>
<summary><b>Threat Model & Deployment (click to expand)</b></summary>

## Threat Model & Deployment

| Threat | Mitigation |
|--------|-----------|
| Credential theft | Bind credential to a holder secret (commitment in signed message) |
| Proof replay | Add nonce, epoch, or transaction hash as a public input |
| Sybil attacks | Issuer ensures one credential per real-world identity (out of cryptographic scope) |
| Colluding verifiers | Proofs are unlinkable by design |
| Holder coercion | Holder can only be forced to produce (or not produce) a proof; field values remain hidden |

### Deployment Checklist

- [ ] Define credential schema (fields, encoding)
- [ ] Define predicate circuits per use case
- [ ] Run trusted setup (universal Powers of Tau + per-circuit Phase 2)
- [ ] Deploy Gate Scripts parameterized by each circuit's verifying key
- [ ] Publish issuer public key and Merkle roots via trusted channel
- [ ] Implement holder-side proof generation
- [ ] Optional: deploy relayer infrastructure for address-less submission

### Hiding the Fee Payer

For full anonymity, even the transaction fee payer can be hidden via a **relayer network** (relayer pays fees, cannot forge proofs), **stealth addresses** (one-time addresses), or **coin mixing**.

---

</details>

<details>
<summary><b>References (click to expand)</b></summary>

## References

1. A. De Salve et al., "Selective disclosure approaches in Self-Sovereign Identity: an experimental comparison," *IEEE Access*, 2025. DOI: [10.1109/ACCESS.2025.3649167](https://doi.org/10.1109/ACCESS.2025.3649167)
2. W3C, *Verifiable Credentials Data Model 2.0*, 2025. https://www.w3.org/TR/vc-data-model-2.0/
3. W3C, *Decentralized Identifiers (DIDs) v1.0*, 2022. https://www.w3.org/TR/did-core/
4. Mysten Labs, *Confidential Transfers on Sui*, 2025. https://github.com/MystenLabs/confidential-transfers
5. Panther Protocol, "Programmable Privacy Is Live," May 2026. https://blog.pantherprotocol.io/programmable-privacy-is-live-panther-protocol-deploys-on-polygon/
6. **LACTv2** — lattice-based anonymous credentials. https://github.com/jaymine/LACTv2
7. A. De Salve, P. Mori, and L. Ricci, "A fully homomorphic encryption based scheme for verifiable credential selective disclosure," *IET Information Security*, 2018. DOI: [10.1049/iet-ifs.2018.5491](https://dl.acm.org/doi/10.1049/iet-ifs.2018.5491)
8. **ZKPoSP** — V. Botta et al., "ZKPoSP: Post-Quantum Zero-Knowledge Proofs for Hierarchical Deterministic Wallets," IACR ePrint [2026/1508](https://eprint.iacr.org/2026/1508); CIP draft in [cardano-foundation/CIPs PR 1242](https://github.com/cardano-foundation/CIPs/pull/1242)
9. CoinDesk Research, "Building the Zcash Machine: Tachyon and Quantum Readiness," June 2026. https://www.coindesk.com/research/building-the-zcash-machine-tachyon-and-quantum-readiness

</details>

# Step 12 — Admin-Mandated Dynamic Auditor Privacy Pool

> **One-line summary:** Step 10's dynamic auditor set, but the **pool admin mandates which active auditor receives disclosures**. Holders encrypt amount + recipient address to the admin-designated auditor; the circuit proves the ciphertext is for that mandated auditor and that the auditor is in the current active set.

---

## What Step 12 changes

| | Step 10 (holder-chosen active auditor) | **Step 12 (admin-mandated auditor)** |
|---|---|---|
| **Who gives disclosure right** | Holder picks any active auditor | **Pool admin mandates auditor** in pool datum |
| **Holder choice** | any active `pk_audit` | must encrypt to `mandated_pk_audit` |
| **Active set** | Merkle-root membership | Merkle-root membership **and** equality to mandated key |
| **Auditor rotation** | admin updates `auditor_root` | admin updates `auditor_root` and/or `mandated_pk_audit` |
| **Compliance posture** | holder discretion | **pool policy / regulatory assignment** |
| **Proof size** | 192 B | 192 B (Groth16) |

The cryptographic reveal is unchanged:

```
E     = r * G
C     = in_amount   * H + r * pk_audit
C_a0  = addr_limb0  * H + r * pk_audit
C_a1  = addr_limb1  * H + r * pk_audit
```

The new constraint is:

```
pk_audit == mandated_pk_audit
PoseidonMerklePath(Poseidon(pk_audit.x, pk_audit.y), auditor_root, ...) == valid
```

Only the mandated auditor holding `sk_audit` can decrypt that spend.

---

## Roles and rights

| Role | Controls | Cannot do |
|---|---|---|
| **Pool admin** | Updates pool datum: `auditor_root`, `mandated_pk_audit`; authorizes active-set changes | Cannot decrypt without `sk_audit`; cannot forge spend proof |
| **Holder/spender** | Creates spend, encrypts selected fields to mandated auditor, generates ZK proof | Cannot choose a different auditor; cannot reveal less than circuit requires |
| **Mandated auditor** | Decrypts disclosed fields for spends encrypted to their key | Cannot spend pool funds; cannot decrypt spends to other keys |
| **Observer** | Sees ciphertexts, commitments, nullifiers, roots | Cannot decrypt or identify holder/recipient |

**Admin gives the disclosure right** by setting `mandated_pk_audit` in the pool datum. The on-chain gate accepts a spend proof only when the proof's public `mandated_pk_audit` (and `auditor_root`) matches the current datum. Rotating the mandated auditor is an admin datum update; it affects future spends only.

---

## Architecture

```mermaid
graph LR
    subgraph Admin["Pool Admin"]
        A1["Maintain active auditor Merkle tree"]
        A2["Select mandated auditor"]
        A3["Publish datum: auditor_root + mandated_pk_audit"]
    end
    subgraph Holder["Holder / Spender"]
        H1["Build shielded spend"]
        H2["Encrypt amount + address to mandated_pk_audit"]
        H3["Prove membership in auditor_root"]
        H4["Prove pk_audit == mandated_pk_audit"]
    end
    subgraph Chain["On-Chain Gate"]
        G1["Check datum-bound auditor_root"]
        G2["Check datum-bound mandated_pk_audit"]
        G3["Verify ZK proof"]
    end
    subgraph Auditor["Mandated Auditor"]
        D1["Decrypt with sk_audit"]
    end
    A1 --> A2 --> A3 --> G1
    A3 --> G2
    H1 --> H2 --> H3 --> H4 --> G3
    G1 --> G3
    G2 --> G3
    G3 --> D1
```

### Datum-bound policy

```mermaid
flowchart TD
    D["Pool Datum\n- auditor_root\n- mandated_pk_audit\n- admin authority policy"] --> U["Admin update tx"]
    U --> D2["New Datum\nrotated mandated auditor / active set"]
    D --> S["Spend tx"]
    S --> P["Public inputs include\nauditor_root, mandated_pk_audit, pk_audit"]
    P --> C["Circuit enforces\npk_audit == mandated_pk_audit\nAND membership in auditor_root"]
    C --> V["Gate verifies proof\nAND public inputs == datum"]
```

### Operational lifecycle

| Action | Off-chain | On-chain/datum effect | Disclosure effect |
|---|---|---|---|
| **Setup** | build auditor set; pick mandated auditor | publish `auditor_root`, `mandated_pk_audit` | future spends disclose to mandated auditor |
| **Rotate mandated auditor** | choose another active auditor | admin updates `mandated_pk_audit` | future spends disclose to new mandated auditor |
| **Add auditor** | insert key into active set | update `auditor_root` | auditor becomes eligible for mandate |
| **Remove auditor** | remove key from active set | update `auditor_root` (and mandate if needed) | removed auditor cannot be mandated for valid future spends |
| **Spend** | encrypt to mandated auditor, prove equality+membership | gate checks proof + datum binding | mandated auditor can decrypt this spend |

---

## Security and limitations

- **Forward-looking rotation only.** Rotating `mandated_pk_audit` prevents future spends from using the old key, but old ciphertexts remain decryptable by the old auditor.
- **Admin authority is critical.** The mechanism that authorizes datum updates (multisig, governance, script credential) is deployment-specific and must be trusted/audited.
- **No holder auditor choice.** This is intentional: compliance policy selects the disclosure recipient. If holder choice is needed, use Step 10.
- **Ciphertext visibility.** Ciphertexts are public on-chain; only the mandated auditor key can decrypt.

---

## Circuits

| File | Purpose |
|---|---|
| `circom/PrivacyPool/privacy_pool_viewable_addr_mandated.circom` | Groth16 circuit: pool spend + ElGamal to `pk_audit` + active-set membership + `pk_audit == mandated_pk_audit` |
| `circom/PrivacyPool/elgamal_viewkey_addr_mandated_nova.circom` | NovaSlim step circuit: ElGamal reveal + active-set membership + mandated-auditor equality |
| `circom/PrivacyPool/gen_mandated_auditor_input.py` | Witness generator; builds active set, picks admin-mandated auditor, generates Groth16 inputs |
| `circom/PrivacyPool/gen_mandated_auditor_nova_steps.py` | Converts scenario into Nova step witnesses and expected `state_out` |

---

## Public inputs

### Groth16

```
merkle_root, nullifier_hash, out_commitment_1, out_commitment_2,
fee, pk_audit[2], mandated_pk_audit[2], addr_commitment, auditor_root
```

Public outputs: `E[2], C[2], C_a0[2], C_a1[2]`.

The gate must enforce `pk_audit == mandated_pk_audit == datum.mandated_pk_audit` and `auditor_root == datum.auditor_root`.

### NovaSlim

NovaSlim requires `n_pub_in == n_pub_out == 1`, so the step circuit exposes only `state_in` as public input and `state_out` as public output. `mandated_pk_audit` and `auditor_root` are private instance data committed into `state_out`, and the circuit constrains `pk_audit == mandated_pk_audit`.

---

## Run

### Groth16

```bash
./aiken/selective-disclosure/step12/groth16_e2e.sh
```

### NovaSlim

```bash
./aiken/selective-disclosure/step12/novaslim_e2e.sh
```

The e2e scripts demonstrate an admin rotation: initial spends disclose to mandated auditor A; after admin updates the mandated key, later spends disclose to mandated auditor B.

---

## Benchmarks (measured)

Measured on dev machine with `USERS=2 SPENDS=2 AUDITORS=3 DEPTH=4 AUDITOR_DEPTH=4 SEED=42`.

| Path | Constraints (R1CS / non-linear) | Proof size | Witness | Setup / Fold | Prove / Compress | Verify | Notes |
|---|---:|---:|---:|---:|---:|---:|---|
| Groth16 | 42,599 / 34,846 | 192 B × 2 | 2.05 s, 2.03 s | 38.87 s dev ceremony (154,300 KiB RSS) | 23.27 s, 20.42 s (118,976 KiB RSS) | 0.25 s, 0.20 s individual; 0.13 s batch | `ALL 2 PROOFS VALID`; Aiken VK exported |
| NovaSlim | 41,241 / 34,280 | 832 B × 2 slim | n/a (not separately timed) | 108.91 s, 109.49 s fold | 218.99 s, 222.75 s compress | 0.029 s, 0.013 s | `slim sumcheck proof OK, state chain OK`; no trusted setup |

Artifacts: Groth16 `/tmp/sd_step12_groth16_bench`, NovaSlim `/tmp/sd_step12_novaslim_bench3`.

---

## E2E artifacts

The Groth16 e2e writes:

- `scenario.json` — pool/auditor scenario, mandated auditor assignments, rotation point
- `auditor_meta.json` — ciphertexts and decrypt checks per spend
- `user_*.proof`, `user_*.pub` — per-spend Groth16 proofs
- `pp_vk.ak` — exported Aiken verifying key

The NovaSlim e2e writes:

- `steps/user_*/input_0000.json` — Nova step witnesses
- `user_*.ivc.cbor`, `user_*_slim.proof.cbor` — folded/compressed proofs
- `timings.tsv` — fold/compress/verify timings

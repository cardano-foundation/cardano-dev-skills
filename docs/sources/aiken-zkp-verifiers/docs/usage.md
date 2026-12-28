# Using the library

How to add the verifiers to an Aiken project, call each one from a validator, and what to check when something fails. The [README](../README.md#getting-started) has the short version, and [`circom-example.md`](./circom-example.md) goes from writing a circuit to verifying its proof, command by command.

- [Install](#install)
- [Verification keys](#verification-keys)
- [Groth16](#groth16)
- [PLONK](#plonk)
- [Bulletproofs](#bulletproofs)
- [Costs](#costs)
- [Reference](#reference)
- [Troubleshooting](#troubleshooting)

## Install

Use Aiken v1.1.21, the version CI pins, with Plutus V3.

Add the package to your project with

```sh
aiken packages add adaocommunity/zk --version <commit>
```

or add it to `aiken.toml` by hand, next to the standard library:

```toml
[[dependencies]]
name = "aiken-lang/stdlib"
version = "3.0.0"
source = "github"

[[dependencies]]
name = "adaocommunity/zk"
version = "<commit>"
source = "github"
```

- `version` takes a commit, a tag or a branch. Pin a commit, or a release tag once there is one: `main` moves, and any change to the library changes your validator's script and its hash.
- Use `aiken-lang/stdlib` 3.x; the library is built against 3.0.0. Aiken v1.1.21 can't compile stdlib 4, which uses syntax added in v1.1.24: `aiken check` stops with a parser error in `cardano/value.ak`, with or without this library. `aiken new` puts 4.0.0 in a new project, so change it with `aiken packages upgrade aiken-lang/stdlib --version 3.0.0`. [#42](https://github.com/ADAOcommunity/zk/issues/42) tracks moving to v1.1.24 and stdlib 4.
- Import modules by their path, as the examples below do: `groth/groth`, `plonk/verifier`, `bullet/bullet` and so on. The paths aren't namespaced, so a folder of your own named `groth/`, `plonk/`, `bullet/`, `common/` or `tests/` can clash with them.

## Verification keys

A verifier is only as good as the key it checks against: anyone who chooses the key can make a "valid" proof of anything.

- **Groth16 and PLONK:** the key comes from your trusted setup (for SnarkJS, `snarkjs zkey export verificationkey`). Put it in the validator as a constant, as in the examples below. It is then part of the script, so the script's hash pins it. Never take the key from a redeemer. If a key has to come from a datum (one validator for many circuits, say), check it against a hash fixed in the validator first; the library has no helper for that yet, and the Groth16 decoder doesn't reject identity points in a key ([#33](https://github.com/ADAOcommunity/zk/issues/33)).
- **Bulletproofs:** there is no setup ceremony. Call `setup(n)` in the validator with a fixed `n`, never one read from the transaction. The key type is opaque, so Aiken won't let it come from a redeemer, datum or parameter at all.

## Groth16

`verify_compressed(vk, proof, public_inputs)` in `groth/groth` takes the key and proof as compressed bytes and the public inputs as integers:

```aiken
use cardano/transaction.{OutputReference, Transaction}
use groth/groth.{CompressedProof, CompressedVK, verify_compressed}

// Your circuit's verification key, as compressed points.
const vk: CompressedVK =
  CompressedVK {
    alpha: #"8e3d…",
    beta: #"8cd6…",
    gamma: #"93e0…",
    delta: #"9382…",
    vkIC: [#"b581…", #"a41a…", #"8e02…"],
  }

pub type GrothRedeemer {
  public_inputs: List<Int>,
  proof: CompressedProof,
}

validator groth_gate {
  spend(
    _datum: Option<Data>,
    redeemer: GrothRedeemer,
    _own_ref: OutputReference,
    _self: Transaction,
  ) {
    verify_compressed(vk, redeemer.proof, redeemer.public_inputs)
  }

  else(_) {
    fail
  }
}
```

With the full key from the tests, this validator compiles to 3,420 bytes. A real one would also check what the public inputs mean for the transaction, for example that an input equals a value in the datum.

- `alpha` is a 48-byte G1 point; `beta`, `gamma` and `delta` are 96-byte G2 points; `vkIC` holds one 48-byte G1 point per public input plus one, `IC_0` first. In the proof, `a` and `c` are G1 and `b` is G2.
- Points use the ZCash compressed encoding, and SnarkJS writes decimal coordinates. `python scripts/groth16_snarkjs_to_aiken.py --vk verification_key.json` prints the key from SnarkJS's file; add `--proof proof.json` and `--public public.json` to print a proof and its inputs too, for tests. [`circom-example.md`](./circom-example.md) uses it from start to finish, and [`test-fixtures.md`](./test-fixtures.md#this-repos-fixture) gives the encoding and the field names, for writing your own.
- Public inputs go in SnarkJS's `public.json` order: the circuit's outputs, then its public inputs. There must be exactly one per `vkIC` entry after the first, each in `[0, r)`, where `r` is the order of the scalar field, or `verify_compressed` returns `False`.

### Making the redeemer

Aiken can print the redeemer for a proof, whatever type your validator takes. Put the proof and inputs that the script prints in the validator's file, add `use aiken/cbor` to its imports, and add this test:

```aiken
test print_groth_redeemer() {
  trace cbor.serialise(
    GrothRedeemer { public_inputs: groth16_pub_inputs, proof: groth16_proof },
  )
  True
}
```

`aiken check` then prints the redeemer's CBOR in hex, as the test's trace. Use it for a one-off transaction, or to check the encoder in your off-chain code, which an app that makes a proof for each transaction needs. As `Data`, a `CompressedProof` is constructor 0 with `a`, `b` and `c` as byte strings: the same bytes the script prints. `b` is 96 bytes, and CBOR for `Data` has to split a byte string longer than 64 bytes into chunks, so an encoder you write yourself has to do that.

## PLONK

Proofs from stock SnarkJS verify (`snarkjs plonk prove` or `plonk fullprove`, on BLS12-381). For a prover that hashes compressed points instead, see [Compressed points](#compressed-points). Each public input costs a lot, so at most 6 fit a transaction (see [Costs](#costs)).

The flow is three calls: `plonk_prepare_preinputs` checks and decodes the key, `plonk_prepare_proof` checks and decodes the proof and works out its Lagrange inverses, and `verify_plonk` checks it.

```aiken
use cardano/transaction.{OutputReference, Transaction}
use common/blst_affine.{G1Infinity, G1Point, G2Point}
use plonk/preinputs.{PlonkPreInputs, plonk_prepare_preinputs}
use plonk/proofs.{PlonkProof, plonk_prepare_proof}
use plonk/verifier.{verify_plonk}

// Your circuit's verification key, as scripts/plonk_snarkjs_to_aiken.py prints it.
const vkey: PlonkPreInputs =
  PlonkPreInputs {
    n_public: 2,
    power: 3,
    k1: 2,
    k2: 3,
    q_m: G1Point { x: #"…", y: #"…" },
    q_l: G1Point { x: #"…", y: #"…" },
    q_r: G1Infinity,
    q_o: G1Point { x: #"…", y: #"…" },
    q_c: G1Infinity,
    s_sig1: G1Point { x: #"…", y: #"…" },
    s_sig2: G1Point { x: #"…", y: #"…" },
    s_sig3: G1Point { x: #"…", y: #"…" },
    x2: G2Point { x: (#"…", #"…"), y: (#"…", #"…") },
    w: 28761180743467419819834788392525162889723178799021384024940474588120723734663,
  }

pub type PlonkRedeemer {
  public_inputs: List<Int>,
  proof: PlonkProof,
}

validator plonk_gate {
  spend(
    _datum: Option<Data>,
    redeemer: PlonkRedeemer,
    _own_ref: OutputReference,
    _self: Transaction,
  ) {
    let vk = plonk_prepare_preinputs(vkey)
    let proof = plonk_prepare_proof(vk, redeemer.public_inputs, redeemer.proof)
    verify_plonk(vk, redeemer.public_inputs, proof)
  }

  else(_) {
    fail
  }
}
```

With the key from the tests, this compiles to 6,591 bytes.

- `python scripts/plonk_snarkjs_to_aiken.py --vk verification_key.json` prints the key from SnarkJS's file. Add `--proof proof.json` and `--public public.json` to print a proof and its inputs too, for tests. It prints only the constants, so add the `common/blst_affine`, `plonk/preinputs` and `plonk/proofs` imports they use, as above, and run `aiken fmt`. `--help` lists the options, including the constants' names. Each point becomes a `G1Affine` or `G2Affine` with 48-byte big-endian coordinates, and the fields follow SnarkJS's: `Qm` … `Qc` → `q_m` … `q_c`, `S1` … `S3` → `s_sig1` … `s_sig3`, `X_2` → `x2`; in the proof, `A`, `B`, `C`, `Z`, `T1` … `T3`, `Wxi`, `Wxiw` → `commitment_a` … `w_omega_zeta`, and `eval_a` … `eval_zw` → `a_eval` … `z_omega`.
- Keep the key as above and prepare it in the validator. A validator holding the prepared key as a constant (`const vk = plonk_prepare_preinputs(vkey)`) compiles to 33,604 bytes, over the 16,384-byte transaction limit.
- To make a redeemer, print it from Aiken as for [Groth16](#making-the-redeemer), with the proof and inputs that the PLONK script prints:

  ```aiken
  test print_plonk_redeemer() {
    trace cbor.serialise(
      PlonkRedeemer { public_inputs: plonk_pub_inputs, proof: plonk_proof },
    )
    True
  }
  ```

  For an encoder of your own: as `Data`, a `PlonkProof` is constructor 0 with its fifteen fields in order. Each point is constructor 1 with `x` and `y` as byte strings, or constructor 0 with no fields for the point at infinity, and each evaluation is an integer in `[0, r)`.

### Compressed points

A PLONK proof's challenges come from hashing its points, so the verifier has to hash them in the same encoding as the prover. SnarkJS hashes each point's `x` and `y`. If your prover hashes the 48-byte compressed encoding instead, with the rest of the transcript as SnarkJS has it, use `plonk/compressed`. `verify_plonk` is the same:

```aiken
let vk = plonk_prepare_compressed_preinputs(vkey)
let proof =
  plonk_prepare_compressed_proof(vk, redeemer.public_inputs, redeemer.proof)
verify_plonk(vk, redeemer.public_inputs, proof)
```

- `CompressedPlonkPreInputs` and `CompressedPlonkProof` have the same fields as `PlonkPreInputs` and `PlonkProof`, with each point as a `ByteArray` in the encoding [`test-fixtures.md`](./test-fixtures.md#this-repos-fixture) describes: 48 bytes for G1 and 96 for `x2`.
- `python scripts/plonk_snarkjs_to_aiken.py --compressed` prints these types from SnarkJS-format files.
- **Compressing a SnarkJS proof doesn't make it verify this way.** Its challenges came from each point's `y`, which compression drops. Use the affine types for SnarkJS.
- Prepare the key and the proof with the same module. Mixing the two rejects every honest proof.
- A proof is smaller: 664 bytes as `Data` for the test proof, against 1,150 for the SnarkJS one. With the key from the tests, the example validator above compiles to 5,071 bytes this way.
- Stock SnarkJS doesn't use this transcript. The first version of perturbing's SnarkJS fork does ([`snarkjs-cardano` at `5e84e29`](https://github.com/perturbing/snarkjs-cardano/tree/5e84e29)), and the test proof was made with it; [`test-fixtures.md`](./test-fixtures.md#plonk-compressed-points) has the commands. Since May 2024 the fork's `plonk prove` uses Blake2b-224, which this library doesn't support.

## Bulletproofs

`verify(vk, commitment, proof)` in `bullet/bullet` checks that a Pedersen commitment `V = value · g + gamma · h` hides a value in `[0, 2^n)`, without revealing the value:

```aiken
use aiken/crypto/bls12_381/g1
use bullet/bullet.{CompressedBulletproofProof, setup, uncompress_proof, verify}
use cardano/transaction.{OutputReference, Transaction}

validator range_gate {
  spend(
    datum: Option<ByteArray>,
    redeemer: CompressedBulletproofProof,
    _own_ref: OutputReference,
    _self: Transaction,
  ) {
    expect Some(commitment) = datum
    verify(setup(8), g1.decompress(commitment), uncompress_proof(redeemer))
  }

  else(_) {
    fail
  }
}
```

This compiles to 2,888 bytes. Calling `setup(8)` costs about 2B CPU, but holding its result as a constant made a validator of 22,647 bytes, over the transaction limit.

- The commitment here is a 48-byte compressed G1 point in the datum. Why the validator should trust that commitment (who wrote the datum, or how it was computed) is up to your application.
- The library's prover, `generate_proof`, is written in Aiken, and there is no prover in another language yet. It needs every blinding factor from the caller, and they must be truly random: anyone who can guess them can read the value ([Bulletproofs report](./bulletproofs-implementation-report.md) §8).
- `setup` accepts `n` from 1 to 64, but cost has only been measured at `n = 8` here ([#38](https://github.com/ADAOcommunity/zk/issues/38)).

## Costs

A transaction's scripts together may use at most 14M memory units and 10B CPU units, and a transaction may be at most 16,384 bytes. Figures measured with Aiken v1.1.21, for the verifier calls alone:

| Verifier | What runs | Memory | CPU |
|---|---|---|---|
| Groth16, 2 public inputs | `verify_compressed` | 89.6K | 2.80B |
| PLONK, 2 public inputs | the three calls in the example above | 4.92M | 6.70B |
| PLONK, 2 public inputs, compressed points | the three calls in [Compressed points](#compressed-points) | 4.52M | 6.52B |
| PLONK, each further input, either way | | +1.86M | +0.61B |
| Bulletproofs, `n = 8` | `setup(8)` and `verify` | 3.16M | 7.81B |

PLONK therefore fits a transaction only up to 6 public inputs. Decoding the Bulletproofs proof and commitment from a redeemer and datum adds about 0.23M memory and 0.28B CPU. The implementation reports have the breakdowns: [Groth16](./groth16-implementation-report.md), [PLONK](./plonk-implementation-report.md) §7, [Bulletproofs](./bulletproofs-implementation-report.md).

## Reference

Every public function and type a validator would use. Decoders **fail** (an error, which fails the transaction) on bad encodings; verifiers **return `False`** for proofs that don't check out. Either way the transaction is rejected.

### `groth/groth`

| Name | Takes | Does |
|---|---|---|
| `CompressedVK` | `alpha`, `beta`, `gamma`, `delta`, `vkIC: List<ByteArray>` | The key as compressed points (see [Groth16](#groth16)). Can be decoded from `Data`. |
| `CompressedProof` | `a`, `b`, `c` | The proof as compressed points. Can be decoded from `Data`. |
| `verify_compressed` | `vk: CompressedVK`, `proof: CompressedProof`, `inputs: List<Int>` | Decompresses both, then `verify`. Fails if a point doesn't decompress. |
| `verify` | `vk: VerifierKey`, `proof: Proof`, `inputs: List<Int>` | `False` unless there is one input per `vkIC` entry after the first, each in `[0, r)`, and the pairing check holds. Fails if `vkIC` is empty. |
| `uncompress_vk`, `uncompress_proof` | the compressed type | Decompress to `VerifierKey` and `Proof`. Fail on an invalid point. |
| `derive` | `vk_ic: List<G1Element>`, `public: List<Int>`, `result: G1Element` | Returns `result + Σ inputᵢ · ICᵢ`. Fails if the two lists differ in length. |
| `pairing_check` | `a`, `b`, `c`, `delta`, `alpha`, `beta`, `k`, `gamma` | The pairing equation alone, with no input checks. |

### `plonk/preinputs`, `plonk/proofs`, `plonk/compressed`, `plonk/verifier`

| Name | Takes | Does |
|---|---|---|
| `PlonkPreInputs` | `n_public`, `power`, `k1`, `k2`, `q_m` … `q_c` and `s_sig1` … `s_sig3` as `G1Affine`, `x2` as `G2Affine`, `w` | The key, one field per field of SnarkJS's `verification_key.json` (see [PLONK](#plonk)). Can be decoded from `Data`. |
| `plonk_prepare_preinputs` | `inputs: PlonkPreInputs` | Checks and decodes the key and builds the evaluation domain. Fails on an invalid point. |
| `PlonkProof` | nine commitments as `G1Affine`, six evaluations as `Int` | The proof, one field per field of SnarkJS's `proof.json`. Can be decoded from `Data`. |
| `plonk_prepare_proof` | `preinputs`, `pub_inputs: List<Int>`, `proof: PlonkProof` | Checks and decodes the proof and computes its Lagrange inverses. Fails on an invalid point or an evaluation outside `[0, r)`. |
| `CompressedPlonkPreInputs`, `CompressedPlonkProof` | as `PlonkPreInputs` and `PlonkProof`, with each point as a `ByteArray` | The key and proof for a prover that hashes compressed points (see [Compressed points](#compressed-points)). Can be decoded from `Data`. |
| `plonk_prepare_compressed_preinputs`, `plonk_prepare_compressed_proof` | as the two prepare functions above, with the compressed types | The same, for the compressed types. |
| `verify_plonk` | `preinputs`, `pub_inputs: List<Int>`, `proof: PreparedPlonkProof` | `False` unless there are exactly `n_public` inputs, each in `[0, r)`, one Lagrange inverse per generator (`max(1, n_public)` of them), and the pairing check holds. |

`plonk/transcript` has the Fiat–Shamir transcript the others share, and `HashedPoint`, the opaque type of the points in a `PreparedPlonkProof`. The prepare functions make them, so a validator doesn't need to.

### `bullet/bullet`

| Name | Takes | Does |
|---|---|---|
| `setup` | `n: Int` | The generators for `n`-bit range proofs, as an opaque `BulletproofVerificationKey`. Fails unless `1 <= n <= 64`. |
| `verify` | `vk`, `v_commit: G1Element`, `proof: BulletproofProof` | `True` when `v_commit` hides a value in `[0, 2^n)`. `False` if the proof's vectors aren't `n` long or the proof doesn't check out. |
| `CompressedBulletproofProof` | `a`, `s`, `t1`, `t2` as `ByteArray`; `tau_x`, `mu` as `Int`; `l_vec`, `r_vec` as `List<Int>` (`n` entries each) | The proof as plain data. Can be decoded from `Data`. |
| `uncompress_proof`, `compress_proof` | the proof | Convert between the two forms. `uncompress_proof` fails on an invalid point or a scalar outside `[0, r)`. |
| `commit_value` | `vk`, `value: Int`, `gamma: State<Scalar>` | Returns `value · g + gamma · h`. Fails unless `0 <= value < r`. |
| `generate_proof` | `vk`, `value: Int`, `gamma`, `blinding: ProofBlinding` | The reference prover. Fails unless `0 <= value < 2^n`. |

### `common/*`

Shared helpers the verifiers call, which a validator rarely needs: `check_public_inputs` and `scalar_in_field` (`common/inputs`, the count and range checks), the point types `G1Affine` and `G2Affine` with `g1_affine_compress`, `g2_affine_compress`, `g1_affine_decode`, `g2_affine_decode`, `g1_affine_uncompressed`, `g1_affine_valid`, `g2_affine_valid` and `g1_on_curve` (`common/blst_affine`), and the BLS12-381 constants, `concat_and_keccak_256`, `scalar_sum` and `g1_sum` (`common/common`).

## Troubleshooting

**`unknown module 'groth/groth'` (or another of this library's modules).** Check the `[[dependencies]]` entry ([Install](#install)). A `version` from before the package moved to the repo root, in December 2026, has no `lib/` at the root, so Aiken finds no modules in it.

**The transaction is over budget.** Check the [Costs](#costs): PLONK grows by about 0.61B CPU per public input, and Bulletproofs hasn't been measured past `n = 8` here; one respondent to the developer feedback measured 9.25B CPU at `n = 16` and 16.41B at `n = 32` ([#38](https://github.com/ADAOcommunity/zk/issues/38)). The limits cover every script in the transaction together.

**The script is too large.** A key held as a prepared constant makes the script grow past the 16,384-byte limit: keep the PLONK key as a `PlonkPreInputs` and call `plonk_prepare_preinputs` in the validator, and call `setup` in the validator for Bulletproofs ([PLONK](#plonk), [Bulletproofs](#bulletproofs)).

**A point fails to decompress.** It isn't in the ZCash compressed encoding. Usual causes: SnarkJS's decimal coordinates passed straight in, an uncompressed point, a missing flag bit, or a G2 point with `c0` before `c1`. `scripts/groth16_snarkjs_to_aiken.py` converts SnarkJS's files, and [`test-fixtures.md`](./test-fixtures.md#this-repos-fixture) gives the encoding.

**A Groth16 proof that SnarkJS accepts returns `False`.** Check the public inputs: SnarkJS's order (outputs first), one per `vkIC` entry after the first, and each already reduced below `r`. Then check that the key is the one that made the proof.

**A PLONK proof that SnarkJS accepts returns `False`.** Check the public inputs as for Groth16: SnarkJS's order, exactly `n_public` of them, each below `r`. Then check that the key is the one that made the proof, and that both were converted field for field, for instance with `scripts/plonk_snarkjs_to_aiken.py`. If you compressed the proof's points, use the affine types instead ([Compressed points](#compressed-points)).

**`plonk_prepare_preinputs` or `plonk_prepare_proof` fails.** A point isn't on the curve, or a coordinate isn't exactly 48 bytes below `p`; or, for the proof, an evaluation isn't in `[0, r)`. The usual cause is a coordinate converted with the wrong length or byte order, or `c0` and `c1` swapped in `x2`.

**`aiken build` refuses a validator that takes a `BulletproofVerificationKey` as its redeemer, datum or parameter.** That's on purpose: the key must come from `setup` ([Verification keys](#verification-keys)).

**`aiken check` exits with 1 and prints no error.** Aiken prints compile errors only to a terminal. Run it in one rather than through a pipe or a captured shell.

**The compiler crashes with no message.** Aiken v1.1.21 was seen to crash on an anonymous function with a multi-statement body passed to `list.map`; move the body into a named function ([Bulletproofs report](./bulletproofs-implementation-report.md) §7).

**`aiken fmt` reformats the library's files.** Use Aiken v1.1.21. A feedback respondent reported that v1.1.24's formatter rejects the current code ([#42](https://github.com/ADAOcommunity/zk/issues/42)).

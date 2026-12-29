# PLONK Verifier - Implementation Report

- **Module:** `lib/plonk/{preinputs,proofs,compressed,transcript,verifier}.ak`
- **Status:** Functional, tested, unaudited
- **Test results:**
  - `aiken check` 15/15 in `tests/plonk_tests`, 13/13 in `tests/plonk_props`, 10/10 in `tests/plonk_compressed_tests`, plus 15/15 in the closely-related `tests/point_tests` and 4/4 in `tests/point_props`
  - `aiken fmt` clean
  - `aiken build` succeeds

## 1. Overview

This module implements a PLONK zk-SNARK verifier over the BLS12-381 curve, as one of three zero-knowledge proof systems in this repository's Aiken package for Cardano smart contracts (Aiken, targeting Plutus V3). Given a universal-but-still-trusted verification key, a proof, and a list of public inputs, it checks the standard PLONK gate/permutation/quotient identity via a batched KZG opening, using a Keccak-256 Fiat–Shamir transcript hashed exactly as SnarkJS hashes it, so proofs from stock SnarkJS verify (§4).

Like `lib/groth`, this module implements **verification only** - PLONK's universal SRS still requires a trusted setup, and generating a proof requires a full circuit compiler and witness computation this codebase does not reimplement, consistent with this package's own design notes (`docs/step-by-step.md`).

This is the most structurally complex of the three modules in this package, spread across five files rather than one: the verification key and the proof each have a plain form, which a validator can hold as a constant or decode from a redeemer, and a prepared form with native group elements, the transcript has a module of its own, and so do the forms for provers that hash compressed points.

## 2. Position within the package

| Module | Proof system | Setup | Core primitive |
|---|---|---|---|
| `lib/groth` | Groth16 | Trusted, circuit-specific | Pairings (`bls12_381_miller_loop`, `bls12_381_final_verify`) |
| `lib/plonk` | PLONK | Universal, trusted | Kate (KZG) commitments, permutation argument |
| `lib/bullet` | Bulletproofs | Public, trustless | Discrete-log / Pedersen commitments, no pairings |
| `lib/common` | — | — | Shared constants, hashing and sums, affine point checks, the public-input and proof-scalar range checks |

PLONK's universal SRS (reusable across circuits, unlike Groth16's circuit-specific one) is the reason this module exists alongside `groth`: it trades a one-time-per-circuit ceremony for a one-time-ever ceremony, at the cost of a larger, more expensive verification equation - the most expensive of this package's three verifiers per call (§7).

## 3. Architecture

**Files and roles**

- `preinputs.ak` - `PlonkPreInputs` (the verification key, one field per field of SnarkJS's `verification_key.json`, with affine points) and `PreparedPlonkPreInputs` (decoded, with the evaluation-domain data and the key's transcript bytes filled in); `plonk_prepare_preinputs` converts one to the other.
- `proofs.ak` - `PlonkProof` (one field per field of SnarkJS's `proof.json`: affine points and `Int` evaluations) and `PreparedPlonkProof` (decoded, each point a `HashedPoint`, `Scalar` evaluations, plus a derived `lagrange_inverses` hint); `plonk_prepare_proof` converts one to the other.
- `compressed.ak` - `CompressedPlonkPreInputs` and `CompressedPlonkProof`, the same key and proof as compressed points, for provers whose transcript hashes those bytes (§4); `plonk_prepare_compressed_preinputs` and `plonk_prepare_compressed_proof` convert them to the same prepared types.
- `transcript.ak` - the Fiat–Shamir transcript (§4), and `HashedPoint`, a proof point together with the bytes the transcript hashes for it (§5). The transcript hashes the bytes it is given, so the prepare functions decide the encoding.
- `verifier.ak` - `verify_plonk`, the actual pairing-and-permutation check.

**Key types**

```
PlonkPreInputs         { n_public, power, k1, k2, q_m, q_l, q_r, q_o, q_c, s_sig1, s_sig2, s_sig3, x2, w }  // affine points + Int scalars
PreparedPlonkPreInputs { n, generator, generators, n_public, power, k1, k2, ...points decoded to G1Element/G2Element, transcript_key }
PlonkProof             { commitment_a/b/c/z, t_low/mid/high, w_omega, w_omega_zeta, a_eval, ... }  // affine points + Int evals
PreparedPlonkProof     { ...same, with HashedPoint points and Scalar evals, plus lagrange_inverses: List<Scalar> }
HashedPoint            { point: G1Element, bytes: ByteArray }  // opaque
CompressedPlonkPreInputs, CompressedPlonkProof  // as the plain forms, with each point as a compressed ByteArray
```

`power` is `log2` of the evaluation-domain size (`n = 2^power`); `generators` holds `ω^0 .. ω^(k-1)` with `k = max(1, n_public)`, one per public input and never fewer than one, since the permutation check always uses `L_1`; `k1`/`k2` are the coset generators separating the three permutation copies; `x2` is the SRS's `[x]_2` G2 element the pairing check is anchored to; `w` is `ω`, the domain generator. `transcript_key` holds the key's points as the transcript hashes them, and each `HashedPoint` holds its own point's bytes.

**Entry points**

- `plonk_prepare_preinputs` / `plonk_prepare_proof` - check and decode the points and derive the working forms. They fail unless every point is valid (§5), and `plonk_prepare_proof` also unless every evaluation lies in `[0, r)` (§4).
- `plonk_prepare_compressed_preinputs` / `plonk_prepare_compressed_proof` - the same for the compressed types.
- `verify_plonk(preinputs, pub_inputs, proof) -> Bool` - the verifier; the only function a validator needs.

## 4. Protocol walkthrough

**Transcript.** `plonk/transcript.ak` derives the challenges as SnarkJS's PLONK verifier does (`calculateChallenges` with its `Keccak256Transcript`): `beta` over the key's eight selector and permutation commitments, the public inputs and the three wire commitments; `gamma = keccak256(beta)`; `alpha` over `beta`, `gamma` and `commitment_z`; `zeta` over `alpha` and the three quotient commitments; `v` over `zeta` and the six evaluations; and `u` over the two opening-proof commitments. Each point is hashed uncompressed, its `x` then its `y` as 48 big-endian bytes each, or 96 zero bytes for the point at infinity; each scalar as 32 big-endian bytes; and each digest is read as a big-endian integer mod `r`. `verify_plonk` recomputes every challenge from its own arguments, the prepared key's and proof's point bytes and the public inputs it is given, so nothing about the transcript is trusted from the prover.

**Which provers match the transcript.** Stock SnarkJS, through `PlonkPreInputs` and `PlonkProof`: the main test fixture is a proof from SnarkJS 0.8.0 (§7). Apart from the fork below, proofs from other provers haven't been tested ([#40](https://github.com/ADAOcommunity/zk/issues/40)).

**Provers that hash compressed points.** A proof's challenges depend on the encoding its prover hashed, so a verifier has to hash the same one. `plonk/compressed.ak` covers a prover that hashes each point's 48-byte compressed encoding and otherwise matches the transcript above. The two paths don't overlap: each rejects the other's proofs, and compressing a SnarkJS proof doesn't move it to the compressed path. Nor could this library take a compressed SnarkJS proof and recover the bytes to hash: compression keeps only the sign of `y`, and with the pinned Aiken v1.1.21 a square root mod `p` costs about 2.06M memory and 0.72B CPU (measured), so a proof's nine points would take about 18.5M memory against the 14M limit. The compressed path is tested against one proof, made with the first version of perturbing's SnarkJS fork, [`snarkjs-cardano` at `5e84e29`](https://github.com/perturbing/snarkjs-cardano/tree/5e84e29) ([`test-fixtures.md`](./test-fixtures.md#plonk-compressed-points)). Since May 2024 the fork has used Blake2b-224, which neither path supports.

**Public-input checks.** Before anything else, `verify_plonk` requires exactly `n_public` inputs, each in `[0, r)` (`check_public_inputs` in `common/inputs.ak`, shared with Groth16), and a non-empty Lagrange inverse list; otherwise it returns `False`. The Lagrange check then requires exactly one inverse per generator, counting them in the same walk that checks each inverse, so a surplus or missing inverse also returns `False`. Without these checks an input could be hashed into the transcript yet left out of the constraint: an extra input has no Lagrange term, and an inverse list that is too short pairs some input with nothing. The range check matters because `scalar.from_int` reduces mod `r` in both the maths and the transcript, so `x` and `x + r` would otherwise produce identical challenges and verify with the same proof.

**Evaluation range check.** `plonk_prepare_proof` fails unless each of the proof's six evaluations lies in `[0, r)` (`scalar_in_field` in `common/inputs.ak`, which Bulletproofs' `uncompress_proof` also uses). The transcript hashes each evaluation only after reducing it mod `r`, so without the check `x`, `x + r` and `x - r` would give the same challenge `v` and verify alike, and one proof would have unboundedly many encodings. That matters to a validator that keys replay protection on the proof as submitted ([#28](https://github.com/ADAOcommunity/zk/issues/28)). Every evaluation enters through this function or `plonk_prepare_compressed_proof`, which makes the same check, since a `PreparedPlonkProof` holds opaque `State<Scalar>` values, which Aiken won't decode from a redeemer. It fails rather than returning `False`, like the point checks in the same function.

**Public-input evaluation.** For each public input position `i`, the verifier needs `L_i(zeta)`, the Lagrange basis polynomial evaluated at the challenge point, whose closed form is `L_i(zeta) = (zeta^n - 1)·ω^i / (n·(zeta - ω^i))`. Computing that division on-chain via modular exponentiation (Fermat's little theorem, `a^(p-2)`) is expensive - roughly 254 scalar multiplications per public input. Instead, `PreparedPlonkProof.lagrange_inverses` carries the inverses as an untrusted hint, computed in `plonk_prepare_proof` by exactly that exponentiation, and `verify_plonk` checks each one with a single cheap multiplication: `inv · (n·(zeta - ω^i)) == 1`. The intent is the same as Bulletproofs' disclosed-vector approach documented in this package's other report: replace an expensive on-chain computation with a cheap on-chain check of an off-chain-computed value. In a validator, though, the hint saves nothing yet. A `PreparedPlonkProof` holds opaque scalars, so it can't be decoded from a redeemer, and the validator has to call `plonk_prepare_proof` itself: the exponentiation runs on-chain, and it is where most of each public input's cost goes (§7). Taking the inverses from the redeemer as plain integers would leave only `verify_plonk`'s check on-chain.

**Linearization and batching.** The verifier computes the PLONK linearization polynomial `r(zeta)` (folding in the public-input evaluation, the permutation grand-product argument via `alpha`/`beta`/`gamma`, and the quotient polynomial split into low/mid/high parts), then batches every polynomial commitment the identity depends on - the three gate-selector commitments scaled by witness evaluations, the permutation commitment `Z`, the third permutation-sigma commitment, and the quotient commitments - into a single combined commitment via the `v` challenge, following the standard batched-KZG technique that collapses what would otherwise be several separate opening checks into two.

**Pairing check.** Two Miller loops are computed: one pairs the combined opening-proof commitments (`w_omega + u·w_omega_zeta`) against `x2` (the SRS point), the other pairs a combination of `zeta`-scaled and `u·zeta·ω`-scaled opening commitments plus the batched polynomial/evaluation difference against the G2 generator. `final_exponentiation` on the two combined results is the actual KZG-opening acceptance check.

**Final acceptance.** After the public-input checks, `verify_plonk` returns `final_verification && lagrange_check` - both the batched-KZG pairing check *and* the independent verification of every Lagrange-inverse hint must hold. Neither alone is sufficient: the pairing check alone would trust unverified Lagrange inverses (letting a prover misstate the public-input polynomial evaluation), and the Lagrange check alone says nothing about the constraint system itself.

## 5. Design differentiation and notable implementation choices

**Affine points in, so the transcript can hash `y`.** For SnarkJS, the key and the proof take each point as affine coordinates (`G1Affine`, `G2Affine` from `common/blst_affine.ak`), as SnarkJS writes them, rather than compressed bytes. The transcript hashes `x` and `y` as they are (`g1_affine_uncompressed`), and `g1_affine_decode` turns each point into a native `G1Element` by compressing it and calling the `g1.decompress` builtin, which checks curve and subgroup membership. Compression keeps `x` and only the sign of `y`, so `g1_affine_compress` first checks the point (`g1_affine_valid`): each coordinate must be exactly 48 bytes and below `p`, and `y² = x³ + 4` must hold, so every G1 point has exactly one affine form ([#15](https://github.com/ADAOcommunity/zk/issues/15)). It fails otherwise. That check is also what ties the hashed `y` to the point: without it, one point could be given with many different `y` values, each giving different challenges. `g2_affine_decode` does the same for `x2` with `g2_affine_valid`, which checks the four Fp components the same way and `y² = x³ + 4(1 + u)` in Fp2.

**Compressed points are hashed as given.** `plonk/compressed.ak` passes each point to the decompress builtin and puts the same bytes in the transcript, with no checks of its own. That is safe because the builtin accepts exactly one encoding of each point: it rejects any length but 48 bytes and an `x` at or above `p`, and a test covers each. The paths share the domain setup, the Lagrange inverses, the evaluation range check, the transcript and all of `verify_plonk`, so they differ only in how a point comes in and which bytes of it are hashed.

**The key is destructured once.** A validator usually holds the key as a constant, and Aiken copies a constant into the script at every field read. Read field by field in `plonk_prepare_preinputs`, the test key made a validator about 27,000 bytes, over the transaction size limit; destructured once at the top of the function, 6,591 (§7).

**Transcript derivation happens twice, deliberately.** `plonk_prepare_proof` (in `proofs.ak`) independently computes `beta`, `gamma`, `alpha`, and `zeta` - the same challenges `verify_plonk` will later recompute a second time from scratch - purely to derive the `lagrange_inverses` hint at prepare-time. This is not redundant from a soundness standpoint: `verify_plonk` cannot trust `zeta` (or any other challenge) as supplied by whatever prepared the proof, since a party controlling that value could otherwise choose a favorable challenge. Recomputing the full transcript inside `verify_plonk` itself is what makes the challenges binding; the earlier computation in `plonk_prepare_proof` only exists to produce the Lagrange-inverse hint, which `verify_plonk` checks again. In a validator both run in the same transaction (§4), so the transcript is computed twice on-chain. Both use `transcript.ak`, so they can't drift apart, and with the points' bytes already in hand the hashing is cheap next to the rest.

**Each proof point carries the bytes it is hashed as.** `verify_plonk` hashes stored bytes rather than the native points, because a native point can only be compressed, and compressing a point read from a record costs about 58M CPU (§7). That is sound only if the bytes are the points' own. If they could differ, a prover could fix every challenge first and then solve for a `commitment_a` that satisfies the pairing check, whatever the public inputs. So each point in a `PreparedPlonkProof` is a `HashedPoint` (`transcript.ak`), which holds a point and its bytes and is opaque. Only `hashed_affine` and `hashed_compressed` make one, each from a single checked encoding. Code outside `transcript.ak` therefore can't pair a point with other bytes, and replacing a point replaces the bytes hashed for it. The key's `transcript_key` has no such guard: the key is the validator's own, and a prover who could choose any part of it could already choose the circuit.

**Batched KZG rather than one pairing per polynomial.** A naive implementation of PLONK's verification equation would check each committed polynomial's opening separately - on the order of 7-9 individual pairings. This module follows the standard batching technique (via the `v` and `u` challenges) that folds all of them into exactly two Miller loops and one final exponentiation, which is the difference between an unusably expensive verifier and one that fits a single Cardano transaction (§7).

**A bare `Bool`, matching the rest of the package.** As with `groth` and `bullet`, `verify_plonk` returns `Bool` rather than a typed error, for the same reason: a Plutus validator ultimately reduces to accept/reject.

## 6. Security argument

PLONK's soundness rests on three layers this module is responsible for enforcing together, none of which is sufficient alone: the gate constraints bind `(a, b, c)` to values satisfying the circuit's arithmetic at every domain point; the copy-permutation argument (via `alpha`, `beta`, `gamma`, and the grand-product commitment `Z`) binds those same wire values to a consistent single execution trace across gates; and the batched KZG opening binds every polynomial evaluation the verifier trusts (the constraint identity, the permutation argument, the quotient split) to the actual committed polynomials, under the standard KZG discrete-log assumption over the SRS. All of this is checked at one random point `zeta`, via a Schwartz–Zippel argument: a prover who did not honestly satisfy the constraint and permutation identities as full polynomials would need the identity to coincidentally hold at a point they could not have predicted before committing.

The three things this module's `verify_plonk` asserts - that the public inputs and the inverse list have the lengths the key fixes, with every input in `[0, r)`; `final_verification` (the batched pairing check); and `lagrange_check` (every Lagrange-inverse hint is a genuine field inverse) - are, together, the complete on-chain expression of that argument. The first is what ties each input the validator sees to exactly one term of the public-input polynomial. As with Groth16, this module does not and cannot verify that the SRS's toxic waste was destroyed; that is a precondition of whichever ceremony produced `x2`, entirely out of scope for on-chain code.

## 7. Testing and verification

Fifteen tests in `tests/plonk_tests.ak` exercise this module directly, against one proof from stock SnarkJS 0.8.0 (`n_public = 2`, `power = 3`, i.e. an 8-point evaluation domain), made for `fixtures/plonk/multiplier.circom` and converted by `scripts/plonk_snarkjs_to_aiken.py` ([`test-fixtures.md`](./test-fixtures.md#plonk)). As with Groth16, this codebase implements no PLONK prover or setup of its own:

| Test | Verifies |
|---|---|
| `test_vkey_g1_compression` / `test_vkey_g2_compression` | Every vkey point compresses without error |
| `test_plonk_prepare_preinputs` / `test_plonk_prepare_proof` | The key and the proof decode |
| `test_uncompressed_point_bytes` / `test_transcript_key_bytes` | Points are hashed as SnarkJS writes them, `x` then `y`, and 96 zero bytes at infinity; the key's eight points go into the transcript in SnarkJS's order |
| `test_hashed_point_matches_its_encoding` / `test_hashed_point_rejects_wrong_y` | Both constructors give a `HashedPoint` the point and the bytes of the encoding they were given; a `y` that isn't the point's own fails |
| `test_challenges_match_snarkjs` | All six challenges equal the ones `snarkjs plonk verify -v` prints for this proof |
| `test_generator_value` / `test_power_calculation` / `test_generator_list_creation` | The evaluation-domain scalars (`ω`, `2^power`, `ω^i` list) are computed correctly |
| `test_plonk_verification_snarkjs_proof` | The SnarkJS proof verifies against its key |
| `test_plonk_verification_rejects_tampered_proof` | Mutating `a_eval` by 1 is rejected (`test ... fail`) |
| `test_plonk_verification_rejects_wrong_pub_inputs` | Substituting a different public-input list is rejected (`test ... fail`) |

The challenge test covers something no verification test can: an honest proof verifies whatever `u` is, since `u` only batches two opening checks that each hold on their own, so a verifier that hashed the wrong bytes for it would still accept every honest proof.

`tests/plonk_compressed_tests.ak` (10 tests) covers the compressed path with its own proof, for the SnarkJS fixture's circuit and key. The proof verifies; changing an input, an evaluation or any of the nine commitments is rejected; and the key's points and the two opening commitments go into the transcript as given. The SnarkJS fixture, compressed, is rejected, and so is a key from one path with a proof from the other. An `x` at or above `p`, a point of the wrong length and an evaluation outside `[0, r)` don't decode.

`tests/point_tests.ak` (15 further tests) directly exercises `common/blst_affine.ak`'s compression and curve-membership helpers against this same fixture's proof and verification-key points, closing the loop on the affine points described in §5. Three of them cover `g2_affine_valid` ([#15](https://github.com/ADAOcommunity/zk/issues/15)), using the standard G2 generator since recovering random G2 points from their compressed bytes would need an Fp2 square root: the generator, its negation and the fixture's `x2` are valid and the first two compress to the builtin's bytes; a changed `y` component, a component at or above `p`, a flag bit already set, and an extra leading zero byte are rejected; and compressing a wrong `y` fails.

`tests/plonk_props.ak` adds property-based tests (using `aiken-lang/fuzz`, 100 random cases each). `prop_*` tests state behaviour that must hold for any input. Its properties: changing any public input to another value in `[0, r)` is rejected; changing any of the six evaluation scalars is rejected; an input shifted by `k · r` in either direction is rejected ([#12](https://github.com/ADAOcommunity/zk/issues/12)); extra inputs are rejected ([#13](https://github.com/ADAOcommunity/zk/issues/13)); and an inverse list one too long or one too short is rejected ([#14](https://github.com/ADAOcommunity/zk/issues/14)). Unit tests there cover too few inputs, a key whose `n_public` doesn't match the inputs, an empty inverse list, and the generator count for `n_public` of 0, 1, 2 and 5 ([#19](https://github.com/ADAOcommunity/zk/issues/19)). The extra- and missing-input tests can't show the forgery [#13](https://github.com/ADAOcommunity/zk/issues/13) describes: an honest proof already fails with the wrong number of inputs, because the transcript changes, so they pass with or without the count check, and showing the forgery needs a modified prover. The `n_public` test guards the check instead: it keeps a valid proof, inputs and generators and sets the key's `n_public` to 1 and then 3, and only the count check reads that field. The other new tests were each checked against the unfixed code, where they fail. For the evaluation range check ([#28](https://github.com/ADAOcommunity/zk/issues/28)), a property shifts any of the six evaluations by `k · r`, for `k` from -1000 to 1000 and not zero, and requires `plonk_prepare_proof` to fail; unit tests check that an evaluation of exactly `r` or `-1` fails to decode, and that `0` and `r - 1` decode to themselves. The `r` and `-1` tests compare the decoded scalar rather than verify, because a wrong evaluation fails verification with or without the check. Removing either half of the check, moving either bound by one in either direction, and skipping the check for any one of the six evaluations each make at least one of these tests fail. `tests/point_props.ak` checks that `g1_affine_compress` produces exactly the builtin's encoding for random points, and that `g1_affine_valid` rejects a different `y` on the same side of `(p - 1) / 2`, a coordinate at or above `p` (including an `x` with a flag bit already set), and a coordinate with an extra leading zero byte ([#15](https://github.com/ADAOcommunity/zk/issues/15)); a unit test checks that compressing a point with the wrong `y` fails. Each was checked by removing the matching part of the check, where it fails.

**Cost.** Measured with Aiken v1.1.21, as the execution units `aiken check` reports for a test that runs the steps shown (M = million memory units, B = billion CPU units):

| Public inputs | `verify_plonk` alone | with `plonk_prepare_proof` | with `plonk_prepare_preinputs` too (what a validator runs) |
|---|---|---|---|
| 1 | 0.57M, 4.19B | 2.76M, 5.46B | 3.06M, 6.10B |
| 2 | 0.63M, 4.21B | 4.61M, 6.06B | 4.92M, 6.70B |
| 4 | 0.73M, 4.25B | 8.30M, 7.27B | 8.66M, 7.93B |
| 8 | 0.93M, 4.32B | 15.68M, 9.69B | 16.17M, 10.38B |

The right-hand column is what a validator with a fixed key pays before decoding its redeemer, including the checks on every point. The proof has to be prepared on-chain (§4), and so, in practice, does the key: a validator holding the key as a constant and calling `plonk_prepare_preinputs`, as in [`usage.md`](./usage.md#plonk), compiles to 6,591 bytes, while one holding the prepared key as a constant (`const vk = plonk_prepare_preinputs(...)`) compiles to 33,604 bytes, over the 16,384-byte transaction limit.

The compressed path costs a little less, since it has no coordinates to check: 4.52M memory and 6.52B CPU at 2 inputs for the same three steps, about 0.4M and 0.19B under the right-hand column at every row. The same validator with that fixture's key compiles to 5,071 bytes, and its proof is 664 bytes as `Data` against 1,150.

Only the 2-input row comes from a real proof. The other rows run the same proof with the key's `n_public` set to that many inputs, so verification returns `False`. The work is the same except that a failing call skips the final Lagrange check (`final_verification && lagrange_check`), so its cost, about 14K memory and 5M CPU per input (measured at 2 inputs), is added back.

Each public input past the first adds about 1.86M memory and 0.61B CPU in a validator, almost all of it in `plonk_prepare_proof`'s Lagrange inverses, each an exponentiation to `r - 2`; `verify_plonk` itself adds only about 50K memory and 18M CPU per input. Against Cardano's per-transaction limits of 14M memory and 10B CPU, 6 inputs fit (about 12.4M memory and 9.2B CPU, interpolating between the rows, which leaves little for the rest of the transaction), 7 are over the memory limit, and 8 are over both. For comparison, Groth16's `verify_compressed` measures ~89.6K memory and 2.80B CPU including decompressing the key and proof, and Bulletproofs' `verify` at `n = 8` ~3.16M and 7.81B when the validator calls `setup` itself.

Aiken keeps a `G1Element` in a record compressed and decompresses it at every read, so reading a point out of a prepared key or proof costs about 57M CPU, and compressing it again to hash it would bring that to about 58M (both measured). Hashing the stored bytes instead of the 17 points saves about 1B CPU (§5). The equations still read the points, so each is decompressed twice, once when prepared and once when read (§8). The point checks cost about 11K memory and 4.6M CPU per finite G1 point, or 161K memory and 68M CPU for the fixture's 15 (six in the key and nine in the proof; the key's `q_r` and `q_c` are the point at infinity, which isn't checked), and about 31K memory and 16M CPU for `x2`. The evaluation range check adds about 15K memory and 3.9M CPU.

## 8. Known limitations and roadmap

- **No trusted-setup tooling.** This module consumes `x2` (and the rest of the verification key) but has no way to generate or attest to a universal SRS; that must come from an external ceremony (e.g. Perpetual Powers of Tau plus a circuit-specific phase 2) this package neither runs nor audits.
- **No on-chain prover, by design (§5).** Proof generation, circuit compilation, and preprocessing are all out of scope; a production integration needs its own off-chain PLONK toolchain feeding this verifier.
- **Only `n_public = 2` has a real proof to test against.** The `n_public = 0` path (one generator for `L_1`, no input terms) is covered only by the generator-count test.
- **Each public input is expensive.** In a validator, each input past the first adds about 1.86M memory and 0.61B CPU, mostly the on-chain Lagrange inverses, so a verification fits a transaction only up to 6 inputs (§7). Taking the inverses from the redeemer would remove most of that cost (§4). The figures for 1, 4 and 8 inputs come from a proof that fails, with the skipped check's cost added back, since only the 2-input fixture has a real proof.
- **No on-chain entry point yet.** Like the other two modules in this package, how a validator obtains and trusts a given verification key/proof pair (datum/redeemer wiring) is separate, follow-on work.
- **Each point is decompressed twice.** The prepare functions decompress every point, and `verify_plonk` decompresses it again at each read from the prepared key or proof (§7): about 19 G1 reads plus `x2`, roughly 1.1B of `verify_plonk`'s 4.21B CPU (an estimate from the measured cost of one read). Handing `verify_plonk` each point once, decoded in place, would save most of that.
- **One prover tested.** The SnarkJS fixture is from stock SnarkJS 0.8.0 with a throwaway one-party setup. Proofs from other provers haven't been tested ([#40](https://github.com/ADAOcommunity/zk/issues/40)). The compressed path has one proof to test against, from an early version of perturbing's SnarkJS fork.
- **No external cryptographic audit.** As with the rest of this package, internal design review only; not a substitute for a formal audit before mainnet or high-value use.

## 9. Conclusion

This module delivers a functional PLONK verifier built on native BLS12-381 pairing and decompression builtins, using the standard batched-KZG technique to keep a verification equation that would otherwise require many separate pairings down to two Miller loops and one final exponentiation. Its Lagrange-inverse hint (checked cheaply on-chain) and its SnarkJS-compatible transcript over affine points are documented, deliberate engineering choices; the clearest remaining gaps are the ones every verifier-only module in this package shares - no owned trusted setup, no owned prover, and no external audit.

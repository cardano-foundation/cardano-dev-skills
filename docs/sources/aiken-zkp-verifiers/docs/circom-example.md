# From a circom circuit to a verified proof

A worked example: write a small circuit, make a key and a proof with circom and SnarkJS, convert them to this library's types, and verify the proof in your own Aiken project. It uses Groth16. [PLONK](#the-same-circuit-with-plonk) needs only a few different commands, listed at the end.

You need:

- [circom](https://docs.circom.io/getting-started/installation/) 2.2.3
- Node.js, and SnarkJS 0.8.0: `npm install -g snarkjs@0.8.0`
- Python 3, for the converter (no packages; use `python3` below if that's its name on your system)
- Aiken v1.1.21

Other versions may work, but these are the ones the commands were run with. They are for a Unix shell (Git Bash on Windows). Run them in order, in an empty folder, starting with a copy of this repo for its converter:

```sh
git clone https://github.com/ADAOcommunity/zk.git
```

## 1. Write the circuit

Make a file called `multiplier.circom`:

```circom
pragma circom 2.0.0;

// c = a * b, with a private. Public signals are [c, b]: outputs first.
template Multiplier() {
    signal input a;
    signal input b;
    signal output c;
    c <== a * b;
}

component main {public [b]} = Multiplier();
```

Make another called `input.json`, with the inputs to prove:

```json
{"a": "9", "b": "7"}
```

A proof for this circuit says "I know an `a` for which `a · b = c`", and shows the verifier only `b` and `c`. Outputs are always public. An input is private unless `main` lists it as public.

## 2. Compile it for BLS12-381

```sh
circom multiplier.circom --r1cs --wasm --prime bls12381
```

**Don't leave out `--prime bls12381`.** circom's default curve is BN254 (`bn128`), which Plutus has no builtins for, so its proofs can't be verified on Cardano.

## 3. Make the keys

Groth16 needs a trusted setup in two parts: a powers-of-tau ceremony that any circuit can share, then a part for this circuit alone.

```sh
snarkjs powersoftau new bls12381 8 pot_0000.ptau
snarkjs powersoftau contribute pot_0000.ptau pot_0001.ptau --name="test only" -e="some random text"
snarkjs powersoftau prepare phase2 pot_0001.ptau pot_final.ptau

snarkjs groth16 setup multiplier.r1cs pot_final.ptau multiplier_0000.zkey
snarkjs zkey contribute multiplier_0000.zkey multiplier.zkey --name="test only" -e="more random text"
snarkjs zkey export verificationkey multiplier.zkey verification_key.json
```

`multiplier.zkey` is the proving key, and `verification_key.json` is what goes on chain.

**This setup is for testing only.** Anyone who knows the random values behind it can forge proofs, and here one person made them all. A real setup has several independent contributors to both parts, and is safe if at least one of them destroyed their secret. SnarkJS's README covers contributions, beacons and checking a ceremony. The prepared files it links to are for BN254 and don't work here; as of 0.8.0 it says a BLS12-381 ceremony is still in progress.

## 4. Make a proof

```sh
snarkjs groth16 fullprove input.json multiplier_js/multiplier.wasm multiplier.zkey proof.json public.json
snarkjs groth16 verify verification_key.json public.json proof.json
```

The second command should print `OK!`. `public.json` is `["63", "7"]`: the output `c`, then the public input `b`. The verifier takes them in that order.

## 5. Convert it and verify it in Aiken

SnarkJS writes points as decimal coordinates, and the library takes them as compressed bytes. [`scripts/groth16_snarkjs_to_aiken.py`](../scripts/groth16_snarkjs_to_aiken.py) prints the key, the proof and the public inputs as Aiken constants. Make a new Aiken project that depends on the library, and run the converter from it:

```sh
aiken new example/multiplier-check
cd multiplier-check
aiken packages upgrade aiken-lang/stdlib --version 3.0.0
aiken packages add adaocommunity/zk --version main
python ../zk/scripts/groth16_snarkjs_to_aiken.py --vk ../verification_key.json \
  --proof ../proof.json --public ../public.json
```

The third command is there because `aiken new` picks stdlib 4.0.0, which Aiken v1.1.21 can't compile. `main` is fine for trying things out, but pin a commit for anything you deploy ([Install](./usage.md#install)).

In the project, make a file called `lib/multiplier.ak` with the contents below, and paste the three constants the converter printed where the comment is:

```aiken
use groth/groth.{CompressedProof, CompressedVK, verify_compressed}

// Paste groth16_vkey, groth16_proof and groth16_pub_inputs here.

test proof_verifies() {
  verify_compressed(groth16_vkey, groth16_proof, groth16_pub_inputs)
}

test wrong_output_is_rejected() {
  !verify_compressed(groth16_vkey, groth16_proof, [64, 7])
}
```

Then format it and run the tests. Both should pass:

```sh
aiken fmt
aiken check
```

## 6. Use it in a validator

Keep the key in the validator as a constant and take the proof from the redeemer, as in [`usage.md`](./usage.md#groth16), which also shows how to [make the redeemer](./usage.md#making-the-redeemer). A valid proof only says that the prover knows an `a` for *some* `b` and `c`, so the validator has to check that the public inputs are the ones it wants: compare them with values from the datum or the transaction, or build the list from those values.

## Your own circuit

- **Ceremony size.** The `8` in `powersoftau new bls12381 8` allows up to 2⁸ constraints. `snarkjs r1cs info multiplier.r1cs` prints your circuit's counts. Groth16 needs `2^power` to be at least constraints + public inputs + outputs + 1. If it's too small, `groth16 setup` says "circuit too big for this power of tau ceremony".
- **Public inputs.** Each one adds a point to the key and a little to the verification cost. For Groth16 that's small ([Costs](./usage.md#costs)).
- **A changed circuit needs a new key.** Run step 3 again from `snarkjs groth16 setup`, with the same `pot_final.ptau`, and replace the constant in the validator.

## The same circuit with PLONK

PLONK has no per-circuit ceremony, so one powers-of-tau file covers every circuit that fits it. It costs more on chain: about 6 public inputs is the most that fits in a transaction ([Costs](./usage.md#costs)). Steps 1 and 2 are the same. From the folder with `multiplier.r1cs`:

```sh
snarkjs plonk setup multiplier.r1cs pot_final.ptau multiplier_plonk.zkey
snarkjs zkey export verificationkey multiplier_plonk.zkey plonk_verification_key.json
snarkjs plonk fullprove input.json multiplier_js/multiplier.wasm multiplier_plonk.zkey plonk_proof.json plonk_public.json
snarkjs plonk verify plonk_verification_key.json plonk_public.json plonk_proof.json
```

Then, in the Aiken project, [`scripts/plonk_snarkjs_to_aiken.py`](../scripts/plonk_snarkjs_to_aiken.py) prints the constants:

```sh
python ../zk/scripts/plonk_snarkjs_to_aiken.py --vk ../plonk_verification_key.json \
  --proof ../plonk_proof.json --public ../plonk_public.json
```

Make a file called `lib/multiplier_plonk.ak` with these contents, and paste the constants where the comment is:

```aiken
use common/blst_affine.{G1Infinity, G1Point, G2Point}
use plonk/preinputs.{PlonkPreInputs, plonk_prepare_preinputs}
use plonk/proofs.{PlonkProof, plonk_prepare_proof}
use plonk/verifier.{verify_plonk}

// Paste plonk_vkey, plonk_proof and plonk_pub_inputs here.

fn check(inputs: List<Int>) -> Bool {
  let vk = plonk_prepare_preinputs(plonk_vkey)
  verify_plonk(vk, inputs, plonk_prepare_proof(vk, inputs, plonk_proof))
}

test plonk_proof_verifies() {
  check(plonk_pub_inputs)
}

test plonk_wrong_output_is_rejected() {
  !check([64, 7])
}
```

Then, as before:

```sh
aiken fmt
aiken check
```

PLONK counts constraints differently and usually needs a larger power than Groth16, never less than 3. `plonk setup` prints the number as "Plonk constraints" and fails with the same message if the file is too small.

This repo's own tests use a key and proof of each kind for this circuit, in [`fixtures/groth16/`](../fixtures/groth16) and [`fixtures/plonk/`](../fixtures/plonk). [`test-fixtures.md`](./test-fixtures.md) describes them.

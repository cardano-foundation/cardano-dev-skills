//// Tests for `plonk/compressed`, the path for provers whose transcript hashes
//// compressed points. `verify_plonk` and its checks on inputs and inverses are
//// shared with the SnarkJS path and tested in `tests/plonk_props`; these cover
//// decoding, and which path accepts which proof.

use aiken/builtin.{keccak_256}
use aiken/collection/list
use aiken/crypto/bls12_381/g1
use aiken/crypto/bls12_381/scalar.{field_prime}
use aiken/fuzz
use aiken/primitive/bytearray
use common/blst_affine.{g1_affine_compress, g2_affine_compress}
use plonk/compressed.{
  CompressedPlonkPreInputs, CompressedPlonkProof,
  plonk_prepare_compressed_preinputs, plonk_prepare_compressed_proof,
}
use plonk/preinputs.{plonk_prepare_preinputs}
use plonk/proofs.{PreparedPlonkProof, plonk_prepare_proof}
use plonk/transcript.{challenge_u, hashed_bytes}
use plonk/verifier.{verify_plonk}
use tests/groth_props.{nonzero_scalar, update_at}
use tests/plonk_tests.{test_plonk_proof, test_plonk_pub_inputs, test_plonk_vkey}

// ---------------------------------------------------------------------------
// Fixture
// ---------------------------------------------------------------------------

// A proof whose prover hashed compressed points, for the same circuit, key and
// inputs as the SnarkJS fixture in `tests/plonk_tests`. It was made with an
// early version of perturbing's SnarkJS fork; see docs/test-fixtures.md.

pub const test_compressed_plonk_vkey: CompressedPlonkPreInputs =
  CompressedPlonkPreInputs {
    n_public: test_plonk_vkey.n_public,
    power: test_plonk_vkey.power,
    k1: test_plonk_vkey.k1,
    k2: test_plonk_vkey.k2,
    q_m: g1_affine_compress(test_plonk_vkey.q_m),
    q_l: g1_affine_compress(test_plonk_vkey.q_l),
    q_r: g1_affine_compress(test_plonk_vkey.q_r),
    q_o: g1_affine_compress(test_plonk_vkey.q_o),
    q_c: g1_affine_compress(test_plonk_vkey.q_c),
    s_sig1: g1_affine_compress(test_plonk_vkey.s_sig1),
    s_sig2: g1_affine_compress(test_plonk_vkey.s_sig2),
    s_sig3: g1_affine_compress(test_plonk_vkey.s_sig3),
    x2: g2_affine_compress(test_plonk_vkey.x2),
    w: test_plonk_vkey.w,
  }

pub const test_compressed_plonk_proof: CompressedPlonkProof =
  CompressedPlonkProof {
    commitment_a: #"adb1b12bd91ddb3239ed648f8093ecfb5cbe335037c5c8e44e7ced799e450a6a81f153561f55fdd33b1fd42d07d2d102",
    commitment_b: #"b4b94717a39dbb03fa8389929b51e9bf3f8cefc0a269b51eec82772caa034b73c44b8883fad710af8b66e139c5c1e7b9",
    commitment_c: #"8b12b9deecbd4cb7cc056cfbd4dba452c1ff57943586b83410d3ed53f6b1a7fd527873618f0175a271ee827a69b6168d",
    commitment_z: #"b8de4d30d4eb546b96abefc1a7215c945e1e30edd81928a7010225e10b6900cdf0b74f26092039fe5143facbf9941d09",
    t_low: #"b4c4e9572eb0bc7eccd2ebf844f83d363cfe08e6bb20bcc419383f5da5c348eec9c3270ebc5d3a3aaf5785839693af83",
    t_mid: #"827ecd7339c1594b8683a9c85b24e0401e44c0adbe26d558b032ef759eb1bdbf112e560fbce6eaa79dd9253a2c3ebd15",
    t_high: #"81b65761e33bd44c053ec58527bd0c51ed7038aafaecea790ff998f7e79cfb270c0e511c012415f07b3f6935bd7d8f8e",
    w_omega: #"8d67967fea69d98c43c5df45bd561a4ed0388d753f3e2d3397cdfdeb5b4dfccc60bf60ae997200f8be7aedddcb84613f",
    w_omega_zeta: #"a452c7d4323b67a798bece0d4f978c0f92bd19e0b9ce29a10c033c61c2e6d4b7c009fa79ae5b20ad650901970376ba18",
    a_eval: 26779665172496842841823233106542967570721837008399631330495753276365204332361,
    b_eval: 9622616965873527048574745882536412726966940044421734134023017912414975642809,
    c_eval: 24884544558361823461855275393039305061523288440885964204896768673554693482504,
    s_sig1_p: 9590152043234124087183624385036456048528011471683865459066858273474146827225,
    s_sig2_p: 13341306285058377090454508519616938213843898962432645766798055839561392486839,
    z_omega: 38381650116475395160705647889181005566397080435068539942280668217636692793512,
  }

pub const test_compressed_pub_inputs: List<Int> = test_plonk_pub_inputs

/// The SnarkJS fixture's proof with its points compressed.
const snarkjs_proof_compressed: CompressedPlonkProof =
  CompressedPlonkProof {
    commitment_a: g1_affine_compress(test_plonk_proof.commitment_a),
    commitment_b: g1_affine_compress(test_plonk_proof.commitment_b),
    commitment_c: g1_affine_compress(test_plonk_proof.commitment_c),
    commitment_z: g1_affine_compress(test_plonk_proof.commitment_z),
    t_low: g1_affine_compress(test_plonk_proof.t_low),
    t_mid: g1_affine_compress(test_plonk_proof.t_mid),
    t_high: g1_affine_compress(test_plonk_proof.t_high),
    w_omega: g1_affine_compress(test_plonk_proof.w_omega),
    w_omega_zeta: g1_affine_compress(test_plonk_proof.w_omega_zeta),
    a_eval: test_plonk_proof.a_eval,
    b_eval: test_plonk_proof.b_eval,
    c_eval: test_plonk_proof.c_eval,
    s_sig1_p: test_plonk_proof.s_sig1_p,
    s_sig2_p: test_plonk_proof.s_sig2_p,
    z_omega: test_plonk_proof.z_omega,
  }

/// Prepare and verify, the way an on-chain caller would.
fn verifies(
  vkey: CompressedPlonkPreInputs,
  proof: CompressedPlonkProof,
  pub_inputs: List<Int>,
) -> Bool {
  let preinputs = plonk_prepare_compressed_preinputs(vkey)
  let prepared = plonk_prepare_compressed_proof(preinputs, pub_inputs, proof)
  verify_plonk(preinputs: preinputs, pub_inputs: pub_inputs, proof: prepared)
}

/// Decode `proof` against the fixture key and inputs, without verifying it.
fn prepare(proof: CompressedPlonkProof) -> PreparedPlonkProof {
  plonk_prepare_compressed_proof(
    plonk_prepare_compressed_preinputs(test_compressed_plonk_vkey),
    test_compressed_pub_inputs,
    proof,
  )
}

/// Apply `f` to one of the six evaluation scalars.
fn map_eval(
  proof: CompressedPlonkProof,
  which: Int,
  f: fn(Int) -> Int,
) -> CompressedPlonkProof {
  when which is {
    0 -> CompressedPlonkProof { ..proof, a_eval: f(proof.a_eval) }
    1 -> CompressedPlonkProof { ..proof, b_eval: f(proof.b_eval) }
    2 -> CompressedPlonkProof { ..proof, c_eval: f(proof.c_eval) }
    3 -> CompressedPlonkProof { ..proof, s_sig1_p: f(proof.s_sig1_p) }
    4 -> CompressedPlonkProof { ..proof, s_sig2_p: f(proof.s_sig2_p) }
    _ -> CompressedPlonkProof { ..proof, z_omega: f(proof.z_omega) }
  }
}

/// Replace one of the nine commitments.
fn with_commitment(
  proof: CompressedPlonkProof,
  which: Int,
  point: ByteArray,
) -> CompressedPlonkProof {
  when which is {
    0 -> CompressedPlonkProof { ..proof, commitment_a: point }
    1 -> CompressedPlonkProof { ..proof, commitment_b: point }
    2 -> CompressedPlonkProof { ..proof, commitment_c: point }
    3 -> CompressedPlonkProof { ..proof, commitment_z: point }
    4 -> CompressedPlonkProof { ..proof, t_low: point }
    5 -> CompressedPlonkProof { ..proof, t_mid: point }
    6 -> CompressedPlonkProof { ..proof, t_high: point }
    7 -> CompressedPlonkProof { ..proof, w_omega: point }
    _ -> CompressedPlonkProof { ..proof, w_omega_zeta: point }
  }
}

// ---------------------------------------------------------------------------
// Verification
// ---------------------------------------------------------------------------

test compressed_plonk_verifies() {
  verifies(
    test_compressed_plonk_vkey,
    test_compressed_plonk_proof,
    test_compressed_pub_inputs,
  )
}

/// The points go into the transcript as given, in order. An honest proof
/// verifies whatever the last challenge, `u`, is, so only this test would
/// catch a missing `w_omega_zeta`.
test compressed_plonk_transcript_bytes() {
  let key =
    plonk_prepare_compressed_preinputs(test_compressed_plonk_vkey).transcript_key
  let proof = test_compressed_plonk_proof
  let prepared = prepare(proof)
  and {
    bytearray.length(key) == 384,
    bytearray.slice(key, 0, 47) == test_compressed_plonk_vkey.q_m,
    bytearray.slice(key, 336, 383) == test_compressed_plonk_vkey.s_sig3,
    challenge_u(prepared.w_omega, prepared.w_omega_zeta) == scalar.from_bytes(
      keccak_256(bytearray.concat(proof.w_omega, proof.w_omega_zeta)),
    ),
  }
}

/// Moving any public input to a different value in `[0, r)` must break the
/// proof.
test prop_compressed_plonk_rejects_changed_input(
  (index, delta) via fuzz.tuple(fuzz.int_between(0, 1), nonzero_scalar()),
) {
  let inputs =
    update_at(
      test_compressed_pub_inputs,
      index,
      fn(x) { ( x + delta ) % field_prime },
    )
  !verifies(test_compressed_plonk_vkey, test_compressed_plonk_proof, inputs)
}

/// Changing any evaluation scalar to another value in `[0, r)` must break the
/// proof.
test prop_compressed_plonk_rejects_tampered_evaluation(
  (which, delta) via fuzz.tuple(fuzz.int_between(0, 5), nonzero_scalar()),
) {
  !verifies(
    test_compressed_plonk_vkey,
    map_eval(
      test_compressed_plonk_proof,
      which,
      fn(x) { ( x + delta ) % field_prime },
    ),
    test_compressed_pub_inputs,
  )
}

/// Replacing any commitment with another valid point must break the proof.
test prop_compressed_plonk_rejects_replaced_commitment(
  (which, k) via fuzz.tuple(fuzz.int_between(0, 8), nonzero_scalar()),
) {
  let point = g1.compress(g1.scale(g1.generator, scalar.from_int(k)))
  !verifies(
    test_compressed_plonk_vkey,
    with_commitment(test_compressed_plonk_proof, which, point),
    test_compressed_pub_inputs,
  )
}

// ---------------------------------------------------------------------------
// Which path accepts which proof
// ---------------------------------------------------------------------------

/// Compressing a stock SnarkJS proof doesn't make it verify here: SnarkJS
/// hashed each point's `x` and `y`, so the challenges differ.
test compressed_snarkjs_proof_is_rejected() {
  !verifies(
    test_compressed_plonk_vkey,
    snarkjs_proof_compressed,
    test_plonk_pub_inputs,
  )
}

/// A key prepared by one module with a proof prepared by the other is
/// rejected, both ways round, even for the same key and proof.
test mixed_key_and_proof_paths_are_rejected() {
  let affine_key = plonk_prepare_preinputs(test_plonk_vkey)
  let compressed_key =
    plonk_prepare_compressed_preinputs(test_compressed_plonk_vkey)
  and {
    !verify_plonk(
      preinputs: affine_key,
      pub_inputs: test_plonk_pub_inputs,
      proof: plonk_prepare_compressed_proof(
        affine_key,
        test_plonk_pub_inputs,
        snarkjs_proof_compressed,
      ),
    ),
    !verify_plonk(
      preinputs: compressed_key,
      pub_inputs: test_plonk_pub_inputs,
      proof: plonk_prepare_proof(
        compressed_key,
        test_plonk_pub_inputs,
        test_plonk_proof,
      ),
    ),
  }
}

// ---------------------------------------------------------------------------
// Decoding
// ---------------------------------------------------------------------------

/// The transcript hashes a point's bytes as given, so each point must have one
/// encoding. `t_mid`'s `x` is small enough that `x + p` still fits beside the
/// flag bits, and that second encoding must not decode.
test compressed_plonk_rejects_x_above_p() fail {
  let shifted =
    bytearray.from_int_big_endian(
      bytearray.to_int_big_endian(test_compressed_plonk_proof.t_mid) + p,
      48,
    )
  hashed_bytes(
    prepare(
      CompressedPlonkProof { ..test_compressed_plonk_proof, t_mid: shifted },
    ).t_mid,
  ) != #""
}

const p: Int =
  0x1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab

/// An uncompressed point, `x` then `y`, doesn't decode.
test compressed_plonk_rejects_wrong_length() fail {
  let long =
    bytearray.concat(
      test_compressed_plonk_proof.t_mid,
      test_compressed_plonk_proof.t_mid,
    )
  hashed_bytes(
    prepare(CompressedPlonkProof { ..test_compressed_plonk_proof, t_mid: long }).t_mid,
  ) != #""
}

/// An evaluation shifted by `k * r` doesn't decode, for any of the six, so one
/// proof can't be given in many forms (ADAOcommunity/zk#28).
test prop_compressed_plonk_rejects_evaluation_out_of_field(
  (which, k, below) via fuzz.tuple3(
    fuzz.int_between(0, 5),
    fuzz.int_between(1, 1000),
    fuzz.bool(),
  ),
) fail {
  let shift =
    if below {
      -k * field_prime
    } else {
      k * field_prime
    }
  list.length(
    prepare(map_eval(test_compressed_plonk_proof, which, fn(x) { x + shift })).lagrange_inverses,
  ) > 0
}

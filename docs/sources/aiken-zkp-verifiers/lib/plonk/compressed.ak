//// PLONK keys and proofs given as compressed points, for provers whose
//// transcript hashes compressed points.
////
//// `plonk/preinputs` and `plonk/proofs` take affine points and hash each as
//// `x` then `y`, as stock SnarkJS does. The types here take each point in the
//// 48-byte ZCash encoding that `g1.decompress` reads, and hash those bytes.
//// The rest of the transcript, and `verify_plonk`, are the same.
////
//// The encoding is part of the transcript, so a proof verifies only through
//// the path its prover used. In particular, compressing a stock SnarkJS proof
//// doesn't make it verify here: its challenges came from each point's `y`,
//// which the compressed form drops. Prepare the key and the proof with the
//// same module.

use aiken/collection/list
use aiken/crypto/bls12_381/g1
use aiken/crypto/bls12_381/g2
use aiken/crypto/bls12_381/scalar
use aiken/primitive/bytearray
use common/inputs.{scalar_in_field}
use plonk/preinputs.{PreparedPlonkPreInputs, domain_generators}
use plonk/proofs.{PreparedPlonkProof, lagrange_inverses_at}
use plonk/transcript.{challenges_to_zeta, hashed_compressed}

/// `PlonkPreInputs` with compressed points: 48 bytes for each G1 point and 96
/// for `x2`. It can be decoded from `Data`.
pub type CompressedPlonkPreInputs {
  n_public: Int,
  power: Int,
  k1: Int,
  k2: Int,
  q_m: ByteArray,
  q_l: ByteArray,
  q_r: ByteArray,
  q_o: ByteArray,
  q_c: ByteArray,
  s_sig1: ByteArray,
  s_sig2: ByteArray,
  s_sig3: ByteArray,
  x2: ByteArray,
  w: Int,
}

/// `PlonkProof` with compressed points, 48 bytes each. It can be decoded from
/// `Data`, so a validator can take it as its redeemer.
pub type CompressedPlonkProof {
  commitment_a: ByteArray,
  commitment_b: ByteArray,
  commitment_c: ByteArray,
  commitment_z: ByteArray,
  t_low: ByteArray,
  t_mid: ByteArray,
  t_high: ByteArray,
  w_omega: ByteArray,
  w_omega_zeta: ByteArray,
  a_eval: Int,
  b_eval: Int,
  c_eval: Int,
  s_sig1_p: Int,
  s_sig2_p: Int,
  z_omega: Int,
}

/// Decode a compressed key and build the evaluation domain, like
/// `plonk_prepare_preinputs`. Fails unless every point is a valid compressed
/// point in the prime-order subgroup.
pub fn plonk_prepare_compressed_preinputs(
  inputs: CompressedPlonkPreInputs,
) -> PreparedPlonkPreInputs {
  // Destructured once, as in `plonk_prepare_preinputs`, so a constant key is
  // copied into the script only once.
  let CompressedPlonkPreInputs {
    n_public,
    power,
    k1,
    k2,
    q_m,
    q_l,
    q_r,
    q_o,
    q_c,
    s_sig1,
    s_sig2,
    s_sig3,
    x2,
    w,
  } = inputs
  let generator = scalar.from_int(w)

  PreparedPlonkPreInputs {
    n: scalar.to_int(scalar.scale(scalar.from_int(2), power)),
    generator,
    generators: domain_generators(generator, n_public),
    n_public,
    power,
    k1: scalar.from_int(k1),
    k2: scalar.from_int(k2),
    q_m: g1.decompress(q_m),
    q_l: g1.decompress(q_l),
    q_r: g1.decompress(q_r),
    q_o: g1.decompress(q_o),
    q_c: g1.decompress(q_c),
    s_sig1: g1.decompress(s_sig1),
    s_sig2: g1.decompress(s_sig2),
    s_sig3: g1.decompress(s_sig3),
    x2: g2.decompress(x2),
    transcript_key: list.foldr(
      [q_m, q_l, q_r, q_o, q_c, s_sig1, s_sig2, s_sig3],
      #"",
      bytearray.concat,
    ),
  }
}

/// Decode a compressed proof and compute its Lagrange inverses, like
/// `plonk_prepare_proof`. `preinputs` must come from
/// `plonk_prepare_compressed_preinputs`. Fails unless every point is a valid
/// compressed point in the prime-order subgroup (`hashed_compressed`) and every
/// evaluation lies in `[0, r)`.
pub fn plonk_prepare_compressed_proof(
  preinputs: PreparedPlonkPreInputs,
  pub_inputs: List<Int>,
  proof: CompressedPlonkProof,
) -> PreparedPlonkProof {
  let commitment_a = hashed_compressed(proof.commitment_a)
  let commitment_b = hashed_compressed(proof.commitment_b)
  let commitment_c = hashed_compressed(proof.commitment_c)
  let commitment_z = hashed_compressed(proof.commitment_z)
  let t_low = hashed_compressed(proof.t_low)
  let t_mid = hashed_compressed(proof.t_mid)
  let t_high = hashed_compressed(proof.t_high)
  let (_, _, _, zeta) =
    challenges_to_zeta(
      preinputs.transcript_key,
      pub_inputs,
      [commitment_a, commitment_b, commitment_c],
      commitment_z,
      [t_low, t_mid, t_high],
    )

  PreparedPlonkProof {
    commitment_a,
    commitment_b,
    commitment_c,
    commitment_z,
    t_low,
    t_mid,
    t_high,
    w_omega: hashed_compressed(proof.w_omega),
    w_omega_zeta: hashed_compressed(proof.w_omega_zeta),
    a_eval: scalar_in_field(proof.a_eval),
    b_eval: scalar_in_field(proof.b_eval),
    c_eval: scalar_in_field(proof.c_eval),
    s_sig1_p: scalar_in_field(proof.s_sig1_p),
    s_sig2_p: scalar_in_field(proof.s_sig2_p),
    z_omega: scalar_in_field(proof.z_omega),
    lagrange_inverses: lagrange_inverses_at(preinputs, zeta),
  }
}

use aiken/collection/list
use aiken/crypto/bitwise.{State}
use aiken/crypto/bls12_381/scalar.{Scalar, field_prime}
use common/blst_affine.{G1Affine}
use common/inputs.{scalar_in_field}
use plonk/preinputs.{PreparedPlonkPreInputs}
use plonk/transcript.{HashedPoint, challenges_to_zeta, hashed_affine}

/// A PLONK proof, with one field for each field of SnarkJS's `proof.json`,
/// in the same order: `A`, `B`, `C`, `Z`, `T1` … `T3`, `Wxi`, `Wxiw`, then
/// `eval_a`, `eval_b`, `eval_c`, `eval_s1`, `eval_s2`, `eval_zw`. Points are
/// affine coordinates, as in `PlonkPreInputs`. It can be decoded from `Data`,
/// so a validator can take it as its redeemer.
pub type PlonkProof {
  commitment_a: G1Affine,
  commitment_b: G1Affine,
  commitment_c: G1Affine,
  commitment_z: G1Affine,
  t_low: G1Affine,
  t_mid: G1Affine,
  t_high: G1Affine,
  w_omega: G1Affine,
  w_omega_zeta: G1Affine,
  a_eval: Int,
  b_eval: Int,
  c_eval: Int,
  s_sig1_p: Int,
  s_sig2_p: Int,
  z_omega: Int,
}

/// A proof decoded by `plonk_prepare_proof`, or by
/// `plonk_prepare_compressed_proof` in `plonk/compressed`, for `verify_plonk`.
/// Each point carries the bytes the transcript hashes for it (`HashedPoint`).
/// It can't be decoded from `Data`, since its points and scalars are opaque.
pub type PreparedPlonkProof {
  commitment_a: HashedPoint,
  commitment_b: HashedPoint,
  commitment_c: HashedPoint,
  commitment_z: HashedPoint,
  t_low: HashedPoint,
  t_mid: HashedPoint,
  t_high: HashedPoint,
  w_omega: HashedPoint,
  w_omega_zeta: HashedPoint,
  a_eval: State<Scalar>,
  b_eval: State<Scalar>,
  c_eval: State<Scalar>,
  s_sig1_p: State<Scalar>,
  s_sig2_p: State<Scalar>,
  z_omega: State<Scalar>,
  lagrange_inverses: List<State<Scalar>>,
}

/// The inverse of `n · (ζ - ω^i)` for each domain generator, which
/// `verify_plonk` checks and uses for the Lagrange terms.
pub fn lagrange_inverses_at(
  preinputs: PreparedPlonkPreInputs,
  zeta: State<Scalar>,
) -> List<State<Scalar>> {
  list.map(
    preinputs.generators,
    fn(x) {
      let denom = scalar.mul(scalar.from_int(preinputs.n), scalar.sub(zeta, x))
      scalar.scale(denom, field_prime - 2)
    },
  )
}

/// Decode a proof and compute its Lagrange inverses for `verify_plonk`. Fails
/// unless every point has canonical coordinates on the curve and lies in the
/// prime-order subgroup (`hashed_affine`), and every evaluation lies in
/// `[0, r)`. The evaluations are hashed into the transcript only after they
/// are reduced mod `r`, so without the range check `x` and `x + r` would
/// verify alike, and one proof would have many encodings.
pub fn plonk_prepare_proof(
  preinputs: PreparedPlonkPreInputs,
  pub_inputs: List<Int>,
  proof: PlonkProof,
) -> PreparedPlonkProof {
  let commitment_a = hashed_affine(proof.commitment_a)
  let commitment_b = hashed_affine(proof.commitment_b)
  let commitment_c = hashed_affine(proof.commitment_c)
  let commitment_z = hashed_affine(proof.commitment_z)
  let t_low = hashed_affine(proof.t_low)
  let t_mid = hashed_affine(proof.t_mid)
  let t_high = hashed_affine(proof.t_high)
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
    w_omega: hashed_affine(proof.w_omega),
    w_omega_zeta: hashed_affine(proof.w_omega_zeta),
    // convert polynomial evaluations, failing unless each is in [0, r)
    a_eval: scalar_in_field(proof.a_eval),
    b_eval: scalar_in_field(proof.b_eval),
    c_eval: scalar_in_field(proof.c_eval),
    s_sig1_p: scalar_in_field(proof.s_sig1_p),
    s_sig2_p: scalar_in_field(proof.s_sig2_p),
    z_omega: scalar_in_field(proof.z_omega),
    lagrange_inverses: lagrange_inverses_at(preinputs, zeta),
  }
}

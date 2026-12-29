use aiken/collection/list
use aiken/crypto/bitwise.{State}
use aiken/crypto/bls12_381/scalar.{Scalar, scale}
use common/blst_affine.{G1Affine, G2Affine, g1_affine_decode, g2_affine_decode}
use plonk/transcript.{points_bytes}

/// A PLONK verification key, with one field for each field of SnarkJS's
/// `verification_key.json`: `nPublic`, `power`, `k1`, `k2`, `Qm` … `Qc`,
/// `S1` … `S3`, `X_2` and `w`. Points are affine coordinates.
/// `scripts/plonk_snarkjs_to_aiken.py` writes one from SnarkJS's file.
pub type PlonkPreInputs {
  n_public: Int,
  power: Int,
  k1: Int,
  k2: Int,
  q_m: G1Affine,
  q_l: G1Affine,
  q_r: G1Affine,
  q_o: G1Affine,
  q_c: G1Affine,
  s_sig1: G1Affine,
  s_sig2: G1Affine,
  s_sig3: G1Affine,
  x2: G2Affine,
  w: Int,
}

pub type PreparedPlonkPreInputs {
  n: Int,
  generator: State<Scalar>,
  /// `w^0 .. w^(k - 1)` with `k = max(1, n_public)`: one per public input,
  /// and always at least `w^0`, whose Lagrange term the permutation check uses.
  generators: List<State<Scalar>>,
  /// How many public inputs the circuit takes. `verify_plonk` rejects any
  /// other count.
  n_public: Int,
  power: Int,
  k1: State<Scalar>,
  k2: State<Scalar>,
  q_m: G1Element,
  q_l: G1Element,
  q_r: G1Element,
  q_o: G1Element,
  q_c: G1Element,
  s_sig1: G1Element,
  s_sig2: G1Element,
  s_sig3: G1Element,
  x2: G2Element,
  /// `q_m` … `s_sig3` as the transcript hashes them, joined: 768 bytes, or
  /// 384 for a key from `plonk/compressed`.
  transcript_key: ByteArray,
}

/// `w^0 .. w^(k - 1)` with `k = max(1, n_public)`, for
/// `PreparedPlonkPreInputs.generators`.
pub fn domain_generators(
  generator: State<Scalar>,
  n_public: Int,
) -> List<State<Scalar>> {
  list.map(
    list.range(
      0,
      if n_public > 1 {
        n_public - 1
      } else {
        0
      },
    ),
    fn(n) { scale(generator, n) },
  )
}

/// Decode the key and build the evaluation domain. Fails unless every point
/// has canonical coordinates on the curve and lies in the prime-order
/// subgroup (`g1_affine_decode`, `g2_affine_decode`).
pub fn plonk_prepare_preinputs(inputs: PlonkPreInputs) -> PreparedPlonkPreInputs {
  // Destructured once: in a validator `inputs` is usually a constant, and
  // each `inputs.field` would copy the whole key into the script.
  let PlonkPreInputs {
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
    n: scalar.to_int(scale(scalar.from_int(2), power)),
    generator,
    generators: domain_generators(generator, n_public),
    n_public,
    power,
    k1: scalar.from_int(k1),
    k2: scalar.from_int(k2),
    q_m: g1_affine_decode(q_m),
    q_l: g1_affine_decode(q_l),
    q_r: g1_affine_decode(q_r),
    q_o: g1_affine_decode(q_o),
    q_c: g1_affine_decode(q_c),
    s_sig1: g1_affine_decode(s_sig1),
    s_sig2: g1_affine_decode(s_sig2),
    s_sig3: g1_affine_decode(s_sig3),
    x2: g2_affine_decode(x2),
    transcript_key: points_bytes(
      [q_m, q_l, q_r, q_o, q_c, s_sig1, s_sig2, s_sig3],
    ),
  }
}

//// The PLONK Fiat-Shamir transcript, hashed the way SnarkJS hashes it.
////
//// SnarkJS's PLONK verifier (`calculateChallenges` in `plonk_verify.js`)
//// uses its `Keccak256Transcript`, which writes each G1 point as 96 bytes,
//// `x` then `y` (`g1_affine_uncompressed`), and each scalar as 32 big-endian
//// bytes, and reads each Keccak-256 digest as a big-endian integer mod r.
//// These functions hash the same bytes in the same order, so a proof from
//// stock SnarkJS gets the same challenges here as in SnarkJS.
////
//// The challenge functions take a proof's points as `HashedPoint`s, which
//// carry the bytes to hash. `plonk/compressed` makes them from each point's
//// 48-byte compressed encoding instead, for provers that hash that.

use aiken/builtin.{keccak_256}
use aiken/collection/list
use aiken/crypto/bitwise.{State}
use aiken/crypto/bls12_381/g1
use aiken/crypto/bls12_381/scalar.{Scalar}
use aiken/primitive/bytearray
use common/blst_affine.{G1Affine, g1_affine_decode, g1_affine_uncompressed}
use common/common.{concat_and_keccak_256}

/// One of a proof's points, with the bytes the transcript hashes for it.
///
/// `verify_plonk` hashes the bytes but computes with the point, so the two
/// must agree. If they could differ, a commitment could be chosen after the
/// challenges were fixed, and a false statement would verify. The type is
/// opaque to rule that out: only `hashed_affine` and `hashed_compressed` make
/// one, and each derives both fields from the same checked encoding.
pub opaque type HashedPoint {
  point: G1Element,
  bytes: ByteArray,
}

/// A point to hash as `x` then `y`, as SnarkJS does. Fails unless the point
/// has canonical coordinates on the curve and lies in the prime-order subgroup
/// (`g1_affine_decode`), which is what ties the hashed `y` to the point.
pub fn hashed_affine(point: G1Affine) -> HashedPoint {
  HashedPoint {
    point: g1_affine_decode(point),
    bytes: g1_affine_uncompressed(point),
  }
}

/// A point to hash as its 48-byte compressed encoding, for `plonk/compressed`.
/// Fails unless `bytes` is a valid encoding of a point in the prime-order
/// subgroup. `g1.decompress` accepts one encoding of each point, so hashing
/// the bytes as given still gives a proof only one form.
pub fn hashed_compressed(bytes: ByteArray) -> HashedPoint {
  HashedPoint { point: g1.decompress(bytes), bytes }
}

/// The point itself. Each call decompresses it again, for about 57M CPU, since
/// Aiken stores a `G1Element` in a record compressed.
pub fn element(hashed: HashedPoint) -> G1Element {
  hashed.point
}

/// The bytes the transcript hashes for the point.
pub fn hashed_bytes(hashed: HashedPoint) -> ByteArray {
  hashed.bytes
}

/// Points as the transcript hashes them, joined in order, for a key's
/// `transcript_key`.
pub fn points_bytes(points: List<G1Affine>) -> ByteArray {
  list.foldr(
    points,
    #"",
    fn(point, acc) { bytearray.concat(g1_affine_uncompressed(point), acc) },
  )
}

/// The challenges β, γ, α and ζ, in that order. β hashes the key's eight
/// points, the public inputs, then `A`, `B` and `C`; γ hashes β; α hashes β, γ
/// and `Z`; ζ hashes α and `T1`, `T2`, `T3`. `key_points` is the prepared
/// key's `transcript_key`.
pub fn challenges_to_zeta(
  key_points: ByteArray,
  pub_inputs: List<Int>,
  abc: List<HashedPoint>,
  z: HashedPoint,
  t: List<HashedPoint>,
) -> (State<Scalar>, State<Scalar>, State<Scalar>, State<Scalar>) {
  let pub_input_bytes =
    list.map(pub_inputs, fn(x) { scalar.to_bytes(scalar.from_int(x)) })
  let beta =
    scalar.from_bytes(
      concat_and_keccak_256(
        [
          key_points,
          ..list.concat(pub_input_bytes, list.map(abc, hashed_bytes))
        ],
      ),
    )
  let gamma = scalar.from_bytes(keccak_256(scalar.to_bytes(beta)))
  let alpha =
    scalar.from_bytes(
      concat_and_keccak_256(
        [scalar.to_bytes(beta), scalar.to_bytes(gamma), z.bytes],
      ),
    )
  let zeta =
    scalar.from_bytes(
      concat_and_keccak_256(
        [scalar.to_bytes(alpha), ..list.map(t, hashed_bytes)],
      ),
    )
  (beta, gamma, alpha, zeta)
}

/// The challenge v, which hashes ζ and the six evaluations in the proof's
/// order: `a`, `b`, `c`, `s1`, `s2`, `zw`.
pub fn challenge_v(
  zeta: State<Scalar>,
  evals: List<State<Scalar>>,
) -> State<Scalar> {
  scalar.from_bytes(
    concat_and_keccak_256(list.map([zeta, ..evals], scalar.to_bytes)),
  )
}

/// The challenge u, which hashes `Wxi` and `Wxiw`.
pub fn challenge_u(
  w_omega: HashedPoint,
  w_omega_zeta: HashedPoint,
) -> State<Scalar> {
  scalar.from_bytes(
    keccak_256(bytearray.concat(w_omega.bytes, w_omega_zeta.bytes)),
  )
}

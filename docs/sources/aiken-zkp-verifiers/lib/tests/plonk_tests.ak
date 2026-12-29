use aiken/crypto/bls12_381/g1
use aiken/crypto/bls12_381/scalar
use aiken/primitive/bytearray
use common/blst_affine.{
  G1Infinity, G1Point, G2Point, g1_affine_compress, g1_affine_uncompressed,
  g2_affine_compress,
}
use plonk/preinputs.{PlonkPreInputs, plonk_prepare_preinputs}
use plonk/proofs.{PlonkProof, plonk_prepare_proof}
use plonk/transcript.{
  challenge_u, challenge_v, challenges_to_zeta, element, hashed_affine,
  hashed_bytes, hashed_compressed,
}
use plonk/verifier.{verify_plonk}

// ===========================================================================
// Test vectors
// ===========================================================================

// A proof from stock SnarkJS 0.8.0 for fixtures/plonk/multiplier.circom
// (c = a * b, public [c, b] = [63, 7]), converted by
// scripts/plonk_snarkjs_to_aiken.py. See docs/test-fixtures.md.

pub const test_plonk_vkey: PlonkPreInputs =
  PlonkPreInputs {
    n_public: 2,
    power: 3,
    k1: 2,
    k2: 3,
    q_m: G1Point {
      x: #"1848f777a8d7e05f53a3a3adc1546ad1d374e015031e3fbc417f685207724af170b2c1a3670ba245da27b58852cd587a",
      y: #"122cd19c1eaaa8993d17bc70d1ad503900c35f63a9fa9b685ce9f00f89b3c297b3986d692b8f2ad4d4f5f40fe5840869",
    },
    q_l: G1Point {
      x: #"05151cdb93c77ec41eabbdc7ba99426ae6850d9738edc176406d90d3eb25a4bbe25ae71e4c52a1b01f051933dcf18525",
      y: #"11992dfe6c586761426fe33ae7d29b0d8e6c84c3a23d48176b7653a6e6835454cf5a0e837b0f3b244550faf3fe698ac4",
    },
    q_r: G1Infinity,
    q_o: G1Point {
      x: #"1848f777a8d7e05f53a3a3adc1546ad1d374e015031e3fbc417f685207724af170b2c1a3670ba245da27b58852cd587a",
      y: #"07d4404e1ad53e010e03eb45719e5c9e63b3ec21498a77570a46e2916cfd338c6b13929585c4d52ae5090bf01a7ba242",
    },
    q_c: G1Infinity,
    s_sig1: G1Point {
      x: #"18a1b3626304237233dd3cceb75c93703e77a50e61640fbfed9c6e8a986cfa118dd41d27bb60735d49e305d251a138f2",
      y: #"19176023545952ec18ae16a94e2cfa9cf7b16f811cdff4671ad2959745db1552f995123402a7373e49785f2832909dc7",
    },
    s_sig2: G1Point {
      x: #"0b7222e9eb2be9a8e0dee36cbfca43f72f248f815f424dc798d9ea6969299ff0cd17eab63af332481c2c90ac799e067e",
      y: #"17bea373f07ce004b8226eaf5a068f013c8bf07bc3fa19544647871a759dd59c06b00cd379657f7ae6412f39b63a2c7f",
    },
    s_sig3: G1Point {
      x: #"081e8e7baf9ade5b75ce1a13fb5c846d283498fbcd0c3bd0f169f794f5c8b38518817f0e49df7b80859aa3e363026397",
      y: #"1096d54f25d7b605e542a902d32bb06a2dc917d3d707cfb732dfc6f6a7358ed0e1a142ca62e9583f423b95df6554fbb5",
    },
    x2: G2Point {
      x: (
        #"152d8ebc4ccec2809ef1eb3e3c4d3b8cc5be8a09ae4a3df7d459cdf9011d21d2bd8ee241e65996cd8bc8d08c79adcfe6",
        #"10fae91aaaa6f06e58bf4b9b489a8d82c7f45fa364f9e4a8f3ee417769f9fd4c2e3198c13833fe957ff79d499e093ca6",
      ),
      y: (
        #"154f0a80fe570677654572803040692f0ac8eb3784af59e29ae7a27ca61b57ab05847a318bdfbc49d6b0be1f9436d5c3",
        #"0822274751acf6863d1cebced66babbf901adb46e0ed9c216969eece66d4905a3d734f2ea1ff95697d1c84114d6cbc62",
      ),
    },
    w: 28761180743467419819834788392525162889723178799021384024940474588120723734663,
  }

pub const test_plonk_proof: PlonkProof =
  PlonkProof {
    commitment_a: G1Point {
      x: #"0802f75a04391b6524dd05420a5c51c861e1603261d98245f5fd343c876124f3df1f24871cc0071dd62ce44108c00c03",
      y: #"1748aa54dbc8619afb0898e37abe62f6c3f3ce77d1c45378f9e54ec95619fb1d92df78fa33790fce42086458771359d2",
    },
    commitment_b: G1Point {
      x: #"0c2705d48261b00740c0d9f812c88292716aaca791af0ad67666d32bca548f6dd84d918640d9aac2c8b417d011fee03c",
      y: #"05609a226bffc1a6f80deff00077e70da87ddf6ac44946db80db5fef6666cb0668d291a1ec799bd599e158032c480d5f",
    },
    commitment_c: G1Point {
      x: #"199369d7fb42deb17121dbe993c0d2a508c50ef37a9dd85867a1625e0d064245882a704c9a03522410bfa16ff49058ed",
      y: #"0237fff97046157f4804273b5f521f096e0b1ff19d3b7f408edf949e007735a749d1b0a82c2187bf83beecd3d6e73a54",
    },
    commitment_z: G1Point {
      x: #"0bad7855f2627a7649ad3318b73c41403b7790d75d7eb4d7a9972ce14059cb1d21888b9b99522da0baec01858603daea",
      y: #"19d86a6355e9db7b05eaf484d373c1bd9077dfe376fb9b20d4800b36018d3bd18061d03f3051a675d83da390f4d5c485",
    },
    t_low: G1Point {
      x: #"1057a8bf0ba2180953eadc7f169e77274b5925825489235c21f8aa43d636535dbb4cfb7b5db298a7de0e62579853038b",
      y: #"199d5d00393e3c0416af807ef308cd5a7b1a100b19627206d5227340bd786fc53716b15b98d3a04e8033c878dbe292a1",
    },
    t_mid: G1Point {
      x: #"0abfe8e83c2aedda50aea198b031b6cbe8e0e0170ede71bf0f509815ef39c91df3b92fd70cd95a4ef5fe4102bc8ec723",
      y: #"03a1f2a705db309f93ce5c6453b581f6924ce46b770a07face8bffeb720bcaf8904b63c76d589e03161b5587afbc7af0",
    },
    t_high: G1Point {
      x: #"13ab4b5437491a4eeca7eac6daedb947f19c77cd8243b3e759b3e653f40d246fb930e4ac067c60e99dab87f51ec1de4e",
      y: #"0bd7ba5831b2bd82309b3ce0363188ec4fd8943f61d81b8ac6111995287a1e4e06020076f19261150b58806e6ce61d9a",
    },
    w_omega: G1Point {
      x: #"10aba41a2eecabd79cf0ce29c680180dd81763039b03d0a218cfb41c46dfa935395fca23c55695d2de7a3a94da1ddbf1",
      y: #"0b3e98db2ea96a18d9c54007ace1b90e2b92d5af8fc3699ee7b4661b73d5249c030f8e70bbad7e5ad5602f4a8c81fff6",
    },
    w_omega_zeta: G1Point {
      x: #"0a553c351339ac64b78b7997d116c45ccfaa697c1d8ffa0612c58c728f0337b30122d3d32c3d6a2aba69dcb766364d95",
      y: #"0764e50c2f27551e2996ce6f251571260e04f95955f58de5824b118d4cf2af77709af59556f997bf94b228e858b1b03c",
    },
    a_eval: 21358619728607628304244446592750469274890353465111751465365465999617608014870,
    b_eval: 9994084817407981442552547755453068200761103551689861727882672761308477489507,
    c_eval: 18940569795711112031090350795283804184499008271585431905978304021510023893891,
    s_sig1_p: 24397733910405131114467315150803364292835075419294781187394156636184148148022,
    s_sig2_p: 29944668036942346754686377084008290503056933727064509471961370366135375499983,
    z_omega: 1396562954488445063383488668026437775067169570108792869227771596812452968251,
  }

pub const test_plonk_pub_inputs: List<Int> = [63, 7]

// ===========================================================================
// Vkey compression tests
// ===========================================================================

test test_vkey_g1_compression() {
  expect _compressed_q_m = g1_affine_compress(test_plonk_vkey.q_m)
  expect _compressed_q_l = g1_affine_compress(test_plonk_vkey.q_l)
  expect _compressed_q_r = g1_affine_compress(test_plonk_vkey.q_r)
  expect _compressed_q_o = g1_affine_compress(test_plonk_vkey.q_o)
  expect _compressed_q_c = g1_affine_compress(test_plonk_vkey.q_c)
  expect _compressed_s_sig1 = g1_affine_compress(test_plonk_vkey.s_sig1)
  expect _compressed_s_sig2 = g1_affine_compress(test_plonk_vkey.s_sig2)
  expect _compressed_s_sig3 = g1_affine_compress(test_plonk_vkey.s_sig3)
  True
}

test test_vkey_g2_compression() {
  expect _compressed_x2 = g2_affine_compress(test_plonk_vkey.x2)
  True
}

// ===========================================================================
// Key and proof preparation
// ===========================================================================

test test_plonk_prepare_preinputs() {
  expect _prepared = plonk_prepare_preinputs(test_plonk_vkey)
  True
}

test test_plonk_prepare_proof() {
  expect _prepared =
    plonk_prepare_proof(
      plonk_prepare_preinputs(test_plonk_vkey),
      test_plonk_pub_inputs,
      test_plonk_proof,
    )
  True
}

// ===========================================================================
// Transcript encoding
// ===========================================================================

// SnarkJS hashes a finite point as x then y, and the point at infinity as 96
// zero bytes, with no 0x40 flag.
test test_uncompressed_point_bytes() {
  expect G1Point { x, y } = test_plonk_vkey.q_m
  and {
    g1_affine_uncompressed(test_plonk_vkey.q_m) == bytearray.concat(x, y),
    g1_affine_uncompressed(G1Infinity) == bytearray.from_int_big_endian(0, 96),
  }
}

// Both ways of making a `HashedPoint` give the same point with its own bytes:
// `x` then `y`, or the compressed encoding.
test test_hashed_point_matches_its_encoding() {
  let point = test_plonk_proof.commitment_a
  let compressed = g1_affine_compress(point)
  let from_affine = hashed_affine(point)
  let from_compressed = hashed_compressed(compressed)
  and {
    g1.compress(element(from_affine)) == compressed,
    hashed_bytes(from_affine) == g1_affine_uncompressed(point),
    g1.compress(element(from_compressed)) == compressed,
    hashed_bytes(from_compressed) == compressed,
  }
}

// The hashed `y` must be the point's own. `y + 1` is on the same side of
// (p - 1) / 2, so the compressed bytes would be the same and only the curve
// check can reject it.
test test_hashed_point_rejects_wrong_y() fail {
  expect G1Point { x, y } = test_plonk_proof.commitment_a
  let wrong_y =
    bytearray.from_int_big_endian(bytearray.to_int_big_endian(y) + 1, 48)
  hashed_bytes(hashed_affine(G1Point { x, y: wrong_y })) != #""
}

// The key's eight points go into the transcript in SnarkJS's order, q_m to
// s_sig3, uncompressed. The fixture's q_r and q_c are at infinity.
test test_transcript_key_bytes() {
  let key = plonk_prepare_preinputs(test_plonk_vkey).transcript_key
  and {
    bytearray.length(key) == 768,
    bytearray.slice(key, 0, 95) == g1_affine_uncompressed(test_plonk_vkey.q_m),
    bytearray.slice(key, 192, 287) == bytearray.from_int_big_endian(0, 96),
    bytearray.slice(key, 672, 767) == g1_affine_uncompressed(
      test_plonk_vkey.s_sig3,
    ),
  }
}

// The six challenges for the fixture, against the values that
// `snarkjs plonk verify -v` prints (its `xi` is zeta). An honest proof verifies
// with any `u`, so only this test would catch a wrong one.
test test_challenges_match_snarkjs() {
  let key = plonk_prepare_preinputs(test_plonk_vkey)
  let proof = plonk_prepare_proof(key, test_plonk_pub_inputs, test_plonk_proof)
  let (beta, gamma, alpha, zeta) =
    challenges_to_zeta(
      key.transcript_key,
      test_plonk_pub_inputs,
      [proof.commitment_a, proof.commitment_b, proof.commitment_c],
      proof.commitment_z,
      [proof.t_low, proof.t_mid, proof.t_high],
    )
  let v =
    challenge_v(
      zeta,
      [
        proof.a_eval,
        proof.b_eval,
        proof.c_eval,
        proof.s_sig1_p,
        proof.s_sig2_p,
        proof.z_omega,
      ],
    )
  let u = challenge_u(proof.w_omega, proof.w_omega_zeta)
  and {
    scalar.to_int(beta) == 0x1c98795afba173ef77ddb6df907d8d0f386a1a1229a61247781f023ba819e28e,
    scalar.to_int(gamma) == 0x63d84639da531d1cb628cddf91ee6c6adbbebac1eb23268df28c2a9cc3cbdf6,
    scalar.to_int(alpha) == 0x2dbf36689b6c37e7af2a37f452033c47fc9ad899c3943089ef7018383708bc5b,
    scalar.to_int(zeta) == 0x1292aa12db53ad37b19e744cabae3e53504b7eff5b4b925da3a337d1496a1668,
    scalar.to_int(v) == 0x3e1ad52b86a17a3c80fc54a3c97f6e3dda4531660e5d635aff0b32c9fb201f4b,
    scalar.to_int(u) == 0x72f9e3b86cc8110ab62c09a5de86641fe50d738b72e01d6c2713d0b56db540ff,
  }
}

// ===========================================================================
// Scalar / generator value tests
// ===========================================================================

test test_generator_value() {
  let w = test_plonk_vkey.w
  expect _generator = scalar.from_int(w)
  True
}

test test_power_calculation() {
  let power = test_plonk_vkey.power
  let two = scalar.from_int(2)
  let result = scalar.scale(two, power)
  let n = scalar.to_int(result)
  n == 8
}

test test_generator_list_creation() {
  let generator = scalar.from_int(test_plonk_vkey.w)
  plonk_prepare_preinputs(test_plonk_vkey).generators == [
    scalar.scale(generator, 0),
    scalar.scale(generator, 1),
  ]
}

// ===========================================================================
// Full PLONK verification (expensive - may exceed test budget)
// ===========================================================================

test test_plonk_verification_snarkjs_proof() {
  let prepared_preinputs = plonk_prepare_preinputs(test_plonk_vkey)
  let prepared_proof =
    plonk_prepare_proof(
      prepared_preinputs,
      test_plonk_pub_inputs,
      test_plonk_proof,
    )
  verify_plonk(
    preinputs: prepared_preinputs,
    pub_inputs: test_plonk_pub_inputs,
    proof: prepared_proof,
  )
}

// Sanity check for the test above: a proof tampered with (wrong a_eval)
// must be rejected, so we know verify_plonk isn't vacuously returning True.
test test_plonk_verification_rejects_tampered_proof() fail {
  let tampered_proof =
    PlonkProof { ..test_plonk_proof, a_eval: test_plonk_proof.a_eval + 1 }
  let prepared_preinputs = plonk_prepare_preinputs(test_plonk_vkey)
  let prepared_proof =
    plonk_prepare_proof(
      prepared_preinputs,
      test_plonk_pub_inputs,
      tampered_proof,
    )
  verify_plonk(
    preinputs: prepared_preinputs,
    pub_inputs: test_plonk_pub_inputs,
    proof: prepared_proof,
  )
}

// Sanity check with wrong public inputs instead of a tampered proof element.
test test_plonk_verification_rejects_wrong_pub_inputs() fail {
  let wrong_pub_inputs = [64, 7]
  let prepared_preinputs = plonk_prepare_preinputs(test_plonk_vkey)
  let prepared_proof =
    plonk_prepare_proof(prepared_preinputs, wrong_pub_inputs, test_plonk_proof)
  verify_plonk(
    preinputs: prepared_preinputs,
    pub_inputs: wrong_pub_inputs,
    proof: prepared_proof,
  )
}

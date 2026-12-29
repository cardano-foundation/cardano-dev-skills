use groth/groth.{CompressedProof, CompressedVK, verify_compressed}

// The key and proofs in the first three tests come from Modulo-P's ak-381
// (circuit 3_fac.circom, made with SnarkJS), and the rest from
// fixtures/groth16. docs/test-fixtures.md has the circuits, inputs and setups.

test groth_verify_pass_1() {
  //  Template of VK
  let vk: CompressedVK =
    CompressedVK {
      alpha: #"8e3d9e248feda194cb6fa0a3b64fd2a380cb5e94836bf8148bf97ebcbb5819d9a78f63102f0293c104bcbb2f810d8eb4",
      beta: #"8cd68a7186a908212680a0234d8210c20328f8fb3ce1d69c9aec9330a5802d6cfaf6d7cf3176133221c19188590cb4141874ea7bbfcb9872931e115d882c46b90c3dcbcee10062d1c9b9b0a691d7bec7d2735f06495c7f71dea210e55b2782df",
      gamma: #"93e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8",
      delta: #"938231fcec443fbdeb1079ff126b8f69bd8579ffe82d39923214d4345395beee60200288fa20c97ae50f3212131b6f8802af2f9f515c65af6a9a6c294c738590104376a0af44731d6699db6a286608774243f7d1dddc4605eb340e65e15060a5",
      vkIC: [
        #"b5813c90d3455acb8608fdf66e8601f24ef048f3fdf9384862d77c72cb5cddfde2b307976b1b0319c42ba985f94be60a",
        #"a41a0e6370c054be0f9acce08e97f6d5702d9daa9e9a934e8a377f553593baa1c58062adc73d63558653422d54d6f50c",
        #"8e02a87c519c3145f984d25fdf769f74fbc36626c385d4554fb4bc1d7a12cbf669d40f257023b8b3c9a31e631aa8f981",
      ],
    }

  //  Template of Proof
  let pk: CompressedProof =
    CompressedProof {
      a: #"8b84d092731c653b1accdda79c51e3f5d289bed7311189d927deadef0470e437e6d1d400634726512a79a015867424e3",
      b: #"92cb1c125816e4b522c7f430a5d74a61116b6189de7b2341f040194c02f10d9ef0cf081f4029444a65ea74e69d98b1cf08d3864087d5d2dee2ed6ab102f9b78e65d341f0824341a9fc25d0ea9dacccc5d355b4eddb0057949370a19c47135b0e",
      c: #"a4ef633c858a3ff194db50eacdf715f7296fb3d1202c54b543284e9656b69aa90f33ac0e2572d3ab847b88268dcd1f7e",
    }
  // Template of public values
  let public_values: List<Int> = [561, 3]

  verify_compressed(vk, pk, public_values)
}

test groth_verify_fail_1() fail {
  //  Template of VK
  let vk: CompressedVK =
    CompressedVK {
      alpha: #"8e3d9e248feda194cb6fa0a3b64fd2a380cb5e94836bf8148bf97ebcbb5819d9a78f63102f0293c104bcbb2f810d8eb4",
      beta: #"8cd68a7186a908212680a0234d8210c20328f8fb3ce1d69c9aec9330a5802d6cfaf6d7cf3176133221c19188590cb4141874ea7bbfcb9872931e115d882c46b90c3dcbcee10062d1c9b9b0a691d7bec7d2735f06495c7f71dea210e55b2782df",
      gamma: #"93e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8",
      delta: #"938231fcec443fbdeb1079ff126b8f69bd8579ffe82d39923214d4345395beee60200288fa20c97ae50f3212131b6f8802af2f9f515c65af6a9a6c294c738590104376a0af44731d6699db6a286608774243f7d1dddc4605eb340e65e15060a5",
      vkIC: [
        #"b5813c90d3455acb8608fdf66e8601f24ef048f3fdf9384862d77c72cb5cddfde2b307976b1b0319c42ba985f94be60a",
        #"a41a0e6370c054be0f9acce08e97f6d5702d9daa9e9a934e8a377f553593baa1c58062adc73d63558653422d54d6f50c",
        #"8e02a87c519c3145f984d25fdf769f74fbc36626c385d4554fb4bc1d7a12cbf669d40f257023b8b3c9a31e631aa8f981",
      ],
    }

  //  Template of Proof
  let pk: CompressedProof =
    CompressedProof {
      a: #"a4ef633c858a3ff194db50eacdf715f7296fb3d1202c54b543284e9656b69aa90f33ac0e2572d3ab847b88268dcd1f7e",
      b: #"92cb1c125816e4b522c7f430a5d74a61116b6189de7b2341f040194c02f10d9ef0cf081f4029444a65ea74e69d98b1cf08d3864087d5d2dee2ed6ab102f9b78e65d341f0824341a9fc25d0ea9dacccc5d355b4eddb0057949370a19c47135b0e",
      c: #"8b84d092731c653b1accdda79c51e3f5d289bed7311189d927deadef0470e437e6d1d400634726512a79a015867424e3",
    }
  // Template of public values
  let public_values: List<Int> = [561, 3]

  verify_compressed(vk, pk, public_values)
}

test groth_verify_pass_2() {
  //  Template of VK
  let vk: CompressedVK =
    CompressedVK {
      alpha: #"8e3d9e248feda194cb6fa0a3b64fd2a380cb5e94836bf8148bf97ebcbb5819d9a78f63102f0293c104bcbb2f810d8eb4",
      beta: #"8cd68a7186a908212680a0234d8210c20328f8fb3ce1d69c9aec9330a5802d6cfaf6d7cf3176133221c19188590cb4141874ea7bbfcb9872931e115d882c46b90c3dcbcee10062d1c9b9b0a691d7bec7d2735f06495c7f71dea210e55b2782df",
      gamma: #"93e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8",
      delta: #"938231fcec443fbdeb1079ff126b8f69bd8579ffe82d39923214d4345395beee60200288fa20c97ae50f3212131b6f8802af2f9f515c65af6a9a6c294c738590104376a0af44731d6699db6a286608774243f7d1dddc4605eb340e65e15060a5",
      vkIC: [
        #"b5813c90d3455acb8608fdf66e8601f24ef048f3fdf9384862d77c72cb5cddfde2b307976b1b0319c42ba985f94be60a",
        #"a41a0e6370c054be0f9acce08e97f6d5702d9daa9e9a934e8a377f553593baa1c58062adc73d63558653422d54d6f50c",
        #"8e02a87c519c3145f984d25fdf769f74fbc36626c385d4554fb4bc1d7a12cbf669d40f257023b8b3c9a31e631aa8f981",
      ],
    }

  //  Template of Proof
  let pk: CompressedProof =
    CompressedProof {
      a: #"98ca847cc04a6f67ac85a628521450323d7aa5335d4c2c48e9780b659cf7ea8ece2d0b305c9ff9dcfb3e548d61bbaebe",
      b: #"a8e6ba4dbce6aa84de8ca1cd39d42353fcac89fe8cb800e728ada3ca4ae3b07baa68f76b9e4fa73eebf78cc609fa85d6166a3b69cd08cc59f2ff36e52dfdf231540a4212fdd4a142504c76066bddea342dd0183b2b11ed62cfc1497189a4db52",
      c: #"8bc8cc3f11483138cc55d5f0389e67231f9e8465e5cb4a5a668e6e298d5c4febb2a18e86881c84dd03c5d33db65af272",
    }
  // Template of public values
  let public_values: List<Int> = [8827, 7]

  verify_compressed(vk, pk, public_values)
}

/// The circuit, key and proof in fixtures/groth16, as printed by
/// scripts/groth16_snarkjs_to_aiken.py. CI checks that it still prints these.
pub const snarkjs_groth_vkey: CompressedVK =
  CompressedVK {
    alpha: #"afeb8d5f20260dbb569d26daa0024f41f6d6908511d90b5e85669247d1bf08bdcc4a49958c15925a9e8c6ff2eff0b2af",
    beta: #"8bc020213b066d8f238020dc2d0949604e52ff86b107a1f36da11458ca65616455ad0d5325187bbe598a00b8d705281901c5abab2dcb1a297ad1c4365fdf4c2513711c7d1e20b565ab44b528a67f8a71da51b455ce2a02704f6f2600d4b849aa",
    gamma: #"93e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8",
    delta: #"92b087b1b3cc3d472ba14300840b82a8e7c9be8a98fbaf96a2928fa17db6723337efe341842d4715dd346000a6d0bdd21008232958dfbc5e7ac0c9044305517fee542eaeb8584b59b7a095f37b2c11c40fcdcf7ef427fbd7a943ccc79c236fd3",
    vkIC: [
      #"aed0c914e6fd104dd47aae89e7ed9d38f7b28e1fafd8d6de19c31eb4a507e337d0a84b3041361ebce9598946f39fc876",
      #"85473f320b310328f3940812724d01f0ea31eb56b73e313ce1d44305a7f92240d8a9ef09b54117b948c69d1cca7a8660",
      #"8333c17ee81ddbf552a98d5f204ff93c5f273b4aef9c563196a1e606e6b3b3702596f4bf1a3263170d7654c0cbfdd8a9",
    ],
  }

pub const snarkjs_groth_proof: CompressedProof =
  CompressedProof {
    a: #"a4d14c5996fd66bdadd939d062238fca7d52a5a6b7fd6aed18a19430d6c6a7a16d5ae6d453105db805e1c4c383e18a83",
    b: #"b47808caf79b1558dbc4a59fafc86113c0907c08a12f1c825c877589846aef7c9427fe1b38ef591547666fd73c30d04318eba85075b1beafcfff860ac3b15310c7a95144b8923ac5dc4632ef02a30108c29d4c2dd504022ee206b4746a49eb5b",
    c: #"a16d1a8980f6b3412096d5990745201bf26538bd88b4df61464dced24e8f37f62f1c55c3f1a6982285f7f35b847cb96d",
  }

pub const snarkjs_groth_inputs: List<Int> = [63, 7]

test groth_verify_snarkjs() {
  verify_compressed(
    snarkjs_groth_vkey,
    snarkjs_groth_proof,
    snarkjs_groth_inputs,
  )
}

/// SnarkJS puts outputs before inputs: `[c, b]`, not `[b, c]`.
test groth_rejects_snarkjs_inputs_swapped() {
  !verify_compressed(snarkjs_groth_vkey, snarkjs_groth_proof, [7, 63])
}

test groth_rejects_snarkjs_wrong_output() {
  !verify_compressed(snarkjs_groth_vkey, snarkjs_groth_proof, [64, 7])
}

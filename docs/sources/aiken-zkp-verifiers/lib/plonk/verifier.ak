use aiken/collection/list
use aiken/crypto/bitwise.{State}
use aiken/crypto/bls12_381/g1
use aiken/crypto/bls12_381/g2
use aiken/crypto/bls12_381/pairing.{final_exponentiation, miller_loop}
use aiken/crypto/bls12_381/scalar.{Scalar, scale2}
use common/common.{g1_sum, scalar_sum}
use common/inputs.{check_public_inputs}
use plonk/preinputs.{PreparedPlonkPreInputs}
use plonk/proofs.{PreparedPlonkProof}
use plonk/transcript.{challenge_u, challenge_v, challenges_to_zeta, element}

/// Verify a PLONK proof. Returns `False` unless `pub_inputs` has exactly
/// `n_public` entries, each in `[0, r)`, and the proof carries exactly one
/// Lagrange inverse per generator. Without those checks an input could be
/// hashed into the transcript yet left out of the constraint.
pub fn verify_plonk(
  preinputs: PreparedPlonkPreInputs,
  pub_inputs: List<Int>,
  proof: PreparedPlonkProof,
) -> Bool {
  and {
    check_public_inputs(pub_inputs, preinputs.n_public),
    !list.is_empty(proof.lagrange_inverses),
    verify_checked(preinputs, pub_inputs, proof),
  }
}

/// The verifier proper. Assumes the public-input checks in `verify_plonk`
/// have passed and the proof has at least one Lagrange inverse. It checks
/// the inverse count itself, in the same walk that checks each inverse.
fn verify_checked(
  preinputs: PreparedPlonkPreInputs,
  pub_inputs: List<Int>,
  proof: PreparedPlonkProof,
) -> Bool {
  // prepare negated public inputs for polynomial evaluation
  let w_all: List<State<Scalar>> =
    list.map(pub_inputs, fn(x) { scalar.neg(scalar.from_int(x)) })

  // w (root of unity), used directly in the pairing check
  let gen_w = preinputs.generator

  // define scalar constants
  let scalar1: State<Scalar> = scalar.from_int(1)

  // Fiat-Shamir challenges, hashed as SnarkJS hashes them (plonk/transcript)
  let (beta, gamma, alpha, zeta) =
    challenges_to_zeta(
      preinputs.transcript_key,
      pub_inputs,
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

  // compute powers of zeta for polynomial evaluation
  let pow2_zeta_p: State<Scalar> = scale2(zeta, preinputs.power)
  let pow2_zeta_p_minus_1: State<Scalar> = scalar.sub(pow2_zeta_p, scalar1)

  // calculate lagrange polynomials
  let lagrange_polys: List<State<Scalar>> =
    list.map2(
      preinputs.generators,
      proof.lagrange_inverses,
      fn(x, y) { scalar.mul(scalar.mul(x, pow2_zeta_p_minus_1), y) },
    )
  expect Some(lagrange_poly_head) = list.head(lagrange_polys)

  // compute public input polynomial evaluation at zeta
  let pi_zeta: State<Scalar> =
    scalar_sum(
      list.map2(w_all, lagrange_polys, fn(w, lag) { scalar.mul(w, lag) }),
    )

  // compute derived scalars for verification equations
  let alpha_sq = scalar.mul(alpha, alpha)
  let alpha_z_omega = scalar.mul(alpha, proof.z_omega)
  let beta_zeta = scalar.mul(beta, zeta)
  // compute shifted witness polynomials
  let a_gamma = scalar.add(proof.a_eval, gamma)
  let b_gamma = scalar.add(proof.b_eval, gamma)
  let c_gamma = scalar.add(proof.c_eval, gamma)
  let beta_s1 = scalar.mul(beta, proof.s_sig1_p)
  let beta_s2 = scalar.mul(beta, proof.s_sig2_p)

  // compute linearization polynomial r(zeta)
  let r0 =
    scalar.sub(
      scalar.sub(pi_zeta, scalar.mul(lagrange_poly_head, alpha_sq)),
      scalar.mul(
        alpha_z_omega,
        scalar.mul(
          scalar.add(a_gamma, beta_s1),
          scalar.mul(scalar.add(b_gamma, beta_s2), c_gamma),
        ),
      ),
    )

  // batch constraint polynomial commitments
  let constraint_commitments =
    g1_sum(
      [
        g1.scale(preinputs.q_m, scalar.mul(proof.a_eval, proof.b_eval)),
        g1.scale(preinputs.q_l, proof.a_eval),
        g1.scale(preinputs.q_r, proof.b_eval),
        g1.scale(preinputs.q_o, proof.c_eval),
        preinputs.q_c,
        g1.scale(
          element(proof.commitment_z),
          {
            let product =
              scalar.add(a_gamma, beta_zeta)
                |> scalar.mul(
                    scalar.add(b_gamma, scalar.mul(beta_zeta, preinputs.k1)),
                  )
                |> scalar.mul(
                    scalar.add(c_gamma, scalar.mul(beta_zeta, preinputs.k2)),
                  )
                |> scalar.mul(alpha)
            scalar.add(
              scalar.add(product, scalar.mul(lagrange_poly_head, alpha_sq)),
              u,
            )
          },
        ),
        g1.scale(
          preinputs.s_sig3,
          scalar.neg(
            scalar.mul(
              scalar.mul(
                scalar.add(a_gamma, beta_s1),
                scalar.add(b_gamma, beta_s2),
              ),
              scalar.mul(alpha_z_omega, beta),
            ),
          ),
        ),
        g1.scale(
          g1.add(
            element(proof.t_low),
            g1.add(
              g1.scale(element(proof.t_mid), pow2_zeta_p),
              g1.scale(element(proof.t_high), scale2(pow2_zeta_p, 1)),
            ),
          ),
          scalar.neg(pow2_zeta_p_minus_1),
        ),
      ],
    )

  // combine batched polynomial commitments
  let batched_polynomial_commitments =
    g1.add(
      constraint_commitments,
      {
        let sigma_witness_commits =
          g1.add(preinputs.s_sig1, g1.scale(preinputs.s_sig2, v))
            |> g1.scale(v)
            |> g1.add(element(proof.commitment_c), _)
            |> g1.scale(v)
            |> g1.add(element(proof.commitment_b), _)
            |> g1.scale(v)
            |> g1.add(element(proof.commitment_a), _)
        g1.scale(sigma_witness_commits, v)
      },
    )

  // batch evaluations
  let group_encoded_batch_eval =
    g1.scale(
      g1.generator,
      {
        let sigma_witness_evals =
          scalar.add(proof.s_sig1_p, scalar.mul(v, proof.s_sig2_p))
            |> scalar.mul(v, _)
            |> scalar.add(proof.c_eval, _)
            |> scalar.mul(v, _)
            |> scalar.add(proof.b_eval, _)
            |> scalar.mul(v, _)
            |> scalar.add(proof.a_eval, _)
        scalar.add(
          scalar.add(scalar.neg(r0), scalar.mul(v, sigma_witness_evals)),
          scalar.mul(u, proof.z_omega),
        )
      },
    )

  // verify polynomial evaluations
  let miller_loop_1 =
    miller_loop(
      g1.add(element(proof.w_omega), g1.scale(element(proof.w_omega_zeta), u)),
      preinputs.x2,
    )

  // verify constraint satisfaction
  let miller_loop_2 =
    miller_loop(
      g1.add(
        g1.add(
          g1.scale(element(proof.w_omega), zeta),
          g1.scale(
            element(proof.w_omega_zeta),
            scalar.mul(u, scalar.mul(zeta, gen_w)),
          ),
        ),
        g1.sub(batched_polynomial_commitments, group_encoded_batch_eval),
      ),
      g2.generator,
    )

  let final_verification = final_exponentiation(miller_loop_1, miller_loop_2)

  // verify lagrange polynomial inverses
  let lagrange_check =
    inverses_ok(
      proof.lagrange_inverses,
      preinputs.generators,
      scalar.from_int(preinputs.n),
      zeta,
    )
  final_verification && lagrange_check
}

/// True when there is exactly one inverse per generator and each inverse is
/// `1 / (n * (zeta - gen))` for its generator. Checking the count in this walk
/// saves a separate `list.length` over each list.
fn inverses_ok(
  invs: List<State<Scalar>>,
  gens: List<State<Scalar>>,
  n: State<Scalar>,
  zeta: State<Scalar>,
) -> Bool {
  when invs is {
    [] ->
      when gens is {
        [] -> True
        _ -> False
      }
    [inv, ..invs] ->
      when gens is {
        [] -> False
        [gen, ..gens] ->
          scalar.mul(inv, scalar.mul(n, scalar.sub(zeta, gen))) == scalar.from_int(
            1,
          ) && inverses_ok(invs, gens, n, zeta)
      }
  }
}

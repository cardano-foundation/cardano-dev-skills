# Groth16 from first principles — Installment 2: Optimizations and the trusted-setup ceremony

> **Installment 2 of 5.** In the [Installment 1 blog post](https://cardanofoundation.org/blog/zkp-principles-to-production) we built the entire Groth16 pipeline from first principles: R1CS → QAP → trusted setup → proof → pairing check, walking a tiny 5-constraint `SumOfProducts` circuit through 16 printable binaries. Along the way we deliberately leaned on the *dev* ceremony — fixed, deterministic scalars — so that every intermediate value is reproducible.
>
> The dev pipeline is correct, but it is also **slow, memory-hungry, single-party, and capped at 14 constraints**. This installment replaces each bottleneck with a production technique, and it does so the way the codebase actually grew: **one implementation at a time**, from the monomial baseline (Implementation 1) through the FFT engine (2), Pippenger MSM (3), the Circom adapter (4), on-the-fly QAP (5), sparse matrices (6), and h-query compression (7). Each section explains the bottleneck in plain words, shows the fix, and then hands you the exact CLI commands to see the difference for yourself — with real before/after numbers.
>
> After the sprint we turn to the production **trusted-setup ceremony** — why the scalars must be secret, how a known `τ` becomes a forgery factory, and how a multi-party MPC ceremony keeps `τ` unknown forever — and we run the production-shaped Groth16 E2E.
>
> We then review **Nova** in this repo (NIFS folding + Groth16 compression, with a small trusted setup) and run it E2E. Finally, we run both **zkVMs** (OpenVM, Jolt) E2E and close with a solid comparison table.
>
> We're writing this document the same way we built the code: **section by section.** Right now you're reading through Implementations 2 through 7 in full. Each section is self-contained, so you can jump in anywhere.

---

## Table of Contents

**Part One — the optimization sprint**

- [How to follow along](#how-to-follow-along)
- [The baseline: Implementation 1 — dense monomial](#the-baseline-implementation-1-dense-monomial)
- [The optimization sprint](#the-optimization-sprint)
- [Implementation 2 — FFT: polynomial arithmetic, O(n²) → O(n log n)](#implementation-2-fft)
  - [A first real circuit: Poseidon](#a-first-real-circuit-poseidon)
  - [Try it on a slightly bigger circuit](#try-it-on-a-slightly-bigger-circuit)
- [Implementation 3 — Pippenger MSM](#implementation-3-pippenger-msm)
- [Implementation 4 — the Circom adapter](#implementation-4-the-circom-adapter)
- [Implementation 5 — Full proving key + on-the-fly QAP](#implementation-5-full-proving-key-on-the-fly-qap)
- [Implementation 6 — sparse matrices](#implementation-6-sparse-matrices)
- [Implementation 7 — h-query scalar compression + parallel proof assembly](#implementation-7-h-query-scalar-compression-parallel-proof-assembly)

**Part Two — the trusted-setup ceremony**

- [The trusted-setup ceremony](#the-trusted-setup-ceremony)
- [Why the scalars must be secret and random](#why-the-scalars-must-be-secret-and-random)
- [The scalars and who must not know them](#the-scalars-and-who-must-not-know-them)
- [The ceremony in our repository](#the-ceremony-in-our-repository)
- [E2E: production-shaped Groth16 (the sprint's end state)](#e2e-production-shaped-groth16-the-sprints-end-state)
- [`phase2` — the production MPC ceremony](#phase2-the-production-mpc-ceremony)

**Part Three — Nova (trusted setup)**

- [Nova vs Groth16 — the folding trick, up close](#nova-vs-groth16-the-folding-trick-up-close)
- [E2E: Nova Impl 9 (NIFS + Groth16 compression)](#e2e-nova-impl-9-nifs-groth16-compression)

**Part Four — zkVMs**

- [E2E: zkVMs (OpenVM and Jolt) — the no-circuit alternative](#e2e-zkvms-openvm-and-jolt-the-no-circuit-alternative)
- [The landscape beyond Groth16 — where Nova fits](#the-landscape-beyond-groth16-where-nova-fits)

**Farewell**

- [Farewell — and what's next](#farewell-and-whats-next)

---

## How to follow along

Everything runs from the existing repository. You need:

- **Rust** (stable) for the two CLIs and the `groth16-prover` binaries.
- **circom** and **snarkjs** — but only if you want to compile a circuit yourself. For most of this tutorial the circuit is already compiled, so this is optional.

Three crates, three jobs:

| Where | What it is | What you'll run |
|-------|-----------|-----------------|
| `groth16-prover/` | The library + the didactic binaries | `benchmark_provers`, `print_qap_engines`, and friends |
| `clis/trusted-setup/` | The ceremony CLI (`trusted-setup`) | `ceremony-dev`, later `phase2` |
| `clis/groth16/` | The proving CLI (`groth16`) | `prove`, `verify`, `export-vk` |

Build them once, up front (a few minutes with `--release`):

```bash
cd groth16-prover && cargo build --release --features bins
cd clis/trusted-setup   && cargo build --release
cd clis/groth16         && cargo build --release
```

The tutorial circuit is the same 5-constraint `SumOfProducts` we met in Installment 1 — you'll find it (already compiled, plus a ready witness) in the repo:

```bash
cd circom/SumOfProducts
ls           # input.json, sum_of_products.r1cs, witness.wtns, ...
```

From here on, "your terminal" means `cd`'d to the directory shown in each snippet. If you prefer to see every intermediate quantity, keep the `print_*` binaries from Installment 1 handy — do **not** delete that `groth16-prover/target` directory, or you'll have to rebuild it.

> **A note on numbers.** Times in this document come from two sources: the reference benchmark tables in `groth16-prover/README.md`, and measurements taken on a mid-range laptop. Absolute numbers will differ on your machine — what matters are the *shapes*: which configurations are faster, and *why*. We'll always tell you which is which.

> **A note on the format.** Every implementation section follows the same beat: a one-sentence **goal**, the **bottleneck** in plain words, **the idea** (with a diagram whenever a picture helps more than prose), the **code change**, a **try-it-yourself** drill you can run in a few minutes, and finally what the change buys you at scale. The figures are mermaid diagrams — they render inline here on GitHub, so what you read is what the code does.

---

## The baseline: Implementation 1 — dense monomial

Installment 1 shipped a working prover we here call **Implementation 1**: the `DenseQapEngine` (every polynomial is a plain coefficient vector, built by *Lagrange interpolation* at the constraint points) driving the `NaiveProver` (every group operation one point at a time). Nothing about it is wrong. It just doesn't *scale*.

Three things are expensive, and each bites harder as the circuit grows:

1. **QAP construction is O(n²).** To build a single `u_s(x)` we solve a Lagrange interpolation over `n` constraint points — and we do that for every one of the `m` wires. Building the whole QAP is `O(n · m)` field operations. For 5 constraints that's nothing. For 79,000 (a Blake2b-224 hash) it's billions. For 4 million (an Ed25519 signature) it's effectively impossible.

2. **Polynomial arithmetic is O(n²).** Multiplying `l(x) · r(x)` with schoolbook (dense) multiplication is quadratic in the degree. Dividing `l·r − o` by the target polynomial is long division — also quadratic. The quotient `h(x)` alone, for a 4-million-constraint circuit, would take roughly 16 *trillion* field multiplications.

3. **Proof assembly is O(n) scalar-multiplies.** Each commitment `A, B, C` is built by adding up hundreds of thousands of curve points, one scalar multiplication at a time — the `NaiveProver` never batches.

The first two are what Implementation 2 attacks. The third waits for Implementation 3.

There's a fourth, humiliating ceiling that makes the point without any math: **the dense engine refuses to build a QAP for more than 14 constraints.**

```rust
// clis/trusted-setup/src/engine.rs — DenseQapEngine::build_qap
assert!(n_constraints >= 1 && n_constraints <= 14,
    "DenseQapEngine supports 1-14 constraints, got {}", n_constraints);
```

Try it yourself — point the dense engine at a real circuit:

```bash
cd circom/PoseidonMerkle
groth16 prove --circuit poseidon_merkle_depth2.r1cs \
              --witness witness.wtns \
              --engine dense --out /tmp/x.proof
```

(That circuit has 1,911 constraints.) The output is a hard panic:

```
thread 'main' panicked at .../src/engine.rs:72:9:
DenseQapEngine supports 1-14 constraints, got 1911
```

The 14-constraint cap is not a lazy engineer's shortcut — it is an honest admission that the dense representation is a teaching tool. Lagrange interpolation at `{0, 1, …, n−1}` and schoolbook polynomial math are the *definition* of Groth16; they are just not an *implementation* of it that anyone can afford past a handful of gates. Keep that cap in mind — it's the reason the first real optimization exists at all.

So the shape of the fix is clear before we write any code: **stop doing polynomial algebra in coefficient form, and stop using `{0, 1, …, n−1}` as our playground.** That is exactly what the next section does.

---

## The optimization sprint

The codebase organizes its growth into a ladder of implementations. Each rung keeps the *same protocol* — the same R1CS, the same QAP identity `l(x)·r(x) − o(x) = h(x)·T(x)`, the same Groth16 proof shape, the same pairing check — and only swaps the machinery underneath. That is the whole trick: the cryptography never changes, so we are free to make it fast.

| Impl | Engine | Prover | What it fixes | Status |
|------|--------|--------|---------------|--------|
| 1 | `DenseQapEngine` | `NaiveProver` | Baseline: Lagrange + dense polynomials + scalar-by-scalar MSM | [Installment 1](#the-baseline-implementation-1-dense-monomial) |
| 2 | `FftQapEngine` | `NaiveProver` | Polynomial ops O(n²) → O(n log n); unlocks any circuit size | [Implementation 2 — FFT](#implementation-2-fft) |
| 3 | `FftQapEngine` | `PippengerProver` | Proof assembly O(n) → O(n log n) batched MSM | [Implementation 3 — Pippenger MSM](#implementation-3-pippenger-msm) |
| 4 | Circom adapter `.r1cs`/`.wtns` | `PippengerProver` | Consume real circuits instead of hard-coded matrices | [Implementation 4 — Circom adapter](#implementation-4-the-circom-adapter) |
| 5 | Full proving key + on-the-fly QAP | `PippengerProver` | Drops the per-proof QAP, makes a ceremony meaningful | [Implementation 5 — on-the-fly QAP](#implementation-5-full-proving-key-on-the-fly-qap) |
| 6 | Sparse matrices | `PippengerProver` | Memory O(n²) → O(#non-zero entries) | [Implementation 6 — sparse matrices](#implementation-6-sparse-matrices) |
| 7 | h-query scalar compression | `PippengerProver` | Cuts proving-key size & drops the h MSM | [Implementation 7 — h-query compression](#implementation-7-h-query-scalar-compression-parallel-proof-assembly) |

The same seven rungs, pictured as a ladder — every rung below feeds the one above:

```mermaid
flowchart TB
    R1["1 dense monomial<br/>baseline engine"] --> R2["2 FFT<br/>polynomial ops O n log n"]
    R2 --> R3["3 Pippenger<br/>batched multi scalar multiplication"]
    R3 --> R4["4 Circom adapter<br/>real r1cs and wtns inputs"]
    R4 --> R5["5 on the fly QAP<br/>drops per proof polynomial build"]
    R5 --> R6["6 sparse matrices<br/>memory O non zero entries"]
    R6 --> R7["7 h query scalar compression<br/>smaller key no h MSM"]
```

All seven rungs are built (green).

Every later rung builds on the one before it, and all of them keep Implementation 1's interface. Let's climb the first one.

---

## Implementation 2 — FFT

The goal, in one sentence: **replace the O(n²) polynomial bookkeeping of Implementation 1 with FFT, so that a circuit the dense engine could never even build becomes a routine proving job.**

> **What we're improving:** polynomial arithmetic — every `u_i(x)`, every product `l·r`, every quotient division paid O(n²) because the code walked monomials one by one.
> **The idea:** work in the Lagrange basis over a roots-of-unity domain so that evaluation, multiplication, and division all collapse to pointwise O(N) operations — each backed by an O(N log N) FFT or IFFT.
> **Why it's reasonable:** the DFT is the unique linear isomorphism between coefficient and evaluation forms, and roots-of-unity give it the butterfly structure that makes it O(N log N); no approximation, no new algebra, just a change of basis.

### The bottleneck, in plain words

Every Groth16 prover runs the same playbook:

1. build the QAP polynomials `u_s(x), v_s(x), w_s(x)` from the constraint matrices;
2. assemble `l(x) = Σ a_s·u_s(x)`, `r(x) = Σ a_s·v_s(x)`, `o(x) = Σ a_s·w_s(x)`;
3. compute the quotient `h(x) = (l·r − o) / T(x)`;
4. evaluate everything at the secret point τ, "in the exponent".

Steps 1–3 are pure polynomial arithmetic, and in Implementation 1 every one of them is implemented in the most literal, "schoolbook" way possible:

- interpolation — solving for `n` unknown coefficients from `n` points by brute force (O(n²));
- multiplication `l·r` — the nested loop you learned in middle school (O(n²));
- division `(l·r − o) / T` — long division, position by position (O(n²)).

Nothing is wrong with any of it. But "schoolbook" is the slowest valid recipe, and for a circuit with `n` constraints the cost of the whole polynomial section is quadratic in `n`. Quadratic is the wall: at 79,000 constraints the multiplication inside `h(x)` is already `~6·10⁹` field operations, and at 4 million it explodes beyond feasibility — before a single curve point is touched.

### The idea

There is a fundamentally better way to work with polynomials, and it has two ingredients.

**Ingredient 1: a polynomial is two interchangeable representations.** Any polynomial of degree < N can be written either as a list of `N` *coefficients* (`c₀ + c₁x + c₂x² + …`) or as a list of `N` *evaluations* (`P(x₀), P(x₁), …, P(x_{N−1})`). Same animal, two passports. The passport costs nothing to pick — you just have to be careful never to *mix* them.

Why does anyone care? Because some operations are cheap in one passport and expensive in the other:

- **Multiplying** two polynomials. In coefficient form this is the O(n²) schoolbook loop. But in evaluation form it's a **pointwise product** — multiply the two lists entry by entry, O(n), done. (A degree-(d) product is determined by its values at 2d+1 points; if we agreed to work below that, the pointwise product *is* the product.)
- **Evaluating** at a point, or **interpolating** back to coefficients: in coefficient form these are also O(n²) for us. But there's a pair of algorithms — the **FFT** and its inverse — that converts between the two passports in **O(n log n)**.

So the grand bargain is: *do the arithmetic in evaluation form (cheap), and use the FFT only to convert in and out (still cheap).*

The same polynomial, two passports, and the price of each operation in each one:

```mermaid
flowchart LR
    subgraph coef["coefficient form"]
        C["P x = c0 plus c1 x plus c2 x2 plus etc"]
    end
    subgraph eval["evaluation form"]
        E["values P x0 P x1 etc P xN 1"]
    end
    C <-->|"FFT or inverse FFT"| E
    C -->|"schoolbook multiply"| SLOW["cost O n squared"]
    E -->|"pointwise multiply"| FAST["cost O n"]
```

Note the price difference on the bottom two rows — *that* is the win Implementation 2 harvests.

**Ingredient 2: pick the right points.** The FFT is fast specifically because it evaluates at very special points: the **N-th roots of unity** — the N numbers `ω⁰, ω¹, …, ω^{N−1}` in our field with the property that `ω^N = 1`. Their beauty is algebra: because they close under multiplication (`ω^i · ω^j = ω^{i+j mod N}`), evaluating a polynomial at all of them can be shared and reused — that sharing is precisely where the log factor comes from. (Rest assured: over BLS12-381's scalar field there are roots of unity of every power-of-two size we will ever need, up to 2³² — the scalar field's full 2-adicity.)

For a circuit with `n` constraints we:

1. choose `N = next power of two ≥ n` (that's our evaluation domain size);
2. stick the constraints on the points `ω⁰, …, ω^{n−1}` instead of `0, 1, …, n−1`;
3. zero-pad the constraint matrices up to `N` rows (the last few evaluation slots just say "constraint value 0").

Everything downstream now falls out of these two choices:

- **QAP construction becomes one IFFT per column.** A column of the padded matrix (with a 1 in row `j`, elsewhere 0) is, by definition, the evaluation form of Lagrange basis polynomial `ℓ_j(x)` — the *unique* degree-<N polynomial that is 1 at `ωʲ` and 0 at the other `N−1` points. So instead of *solving* for `u_s(x)` by Lagrange's formula, we **inverse-FFT** the column into coefficient form. Same polynomial, O(N log N) instead of O(n²).

- **The target polynomial becomes trivial.** `T(x) = x^N − 1` — the monic polynomial with exactly the roots of unity as its roots. No `(x−0)(x−1)…(x−n+1)` product needed; it's two non-zero coefficients.

- **The quotient uses a vanishing-poly division.** `T(x) = x^N − 1` is a "vanishing polynomial" over our domain, and dividing by it has a dedicated fast routine (`divide_by_vanishing_poly`). Combined with the FFT-based product `l·r` (pointwise, O(N)), the whole quotient step drops from quadratic to O(N log N).

That's the whole optimization. Nothing about the *proof system* changes — same witness, same QAP identity, same `A/B/C` shape, same pairing check. We only changed *where we stand* (the evaluation domain, so the concrete proof bytes differ) and *how we compute*. It deserves emphasis:

> **Implementation 2 is not a different proof system. It is the same proof system with cheaper machinery.** Swapping the engine does not change the statements the system can prove — it changes the coordinate domain (hence the proof bytes) and the price of producing them.

### The code change is one word

Because both engines back the same trait, the switch is embarrassingly small:

```rust
// Before (Implementation 1)
let engine = DenseQapEngine::new();

// After (Implementation 2)
let engine = FftQapEngine::new();
```

Both satisfy the `QapEngine` trait (`build_qap`, `target_poly`, `compute_quotient`, `evaluate_qap_at_tau`, and friends in `clis/trusted-setup/src/engine.rs`), and the prover — the thing that turns the QAP into a proof — never looks at which engine it is holding. This trait is the architectural bet the whole sprint relies on: **optimizations are experiment swap**, not protocol surgery. The CLI exposes exactly this knob:

```bash
groth16 prove ... --engine dense   # Implementation 1 machinery
groth16 prove ... --engine fft     # Implementation 2 machinery
```

### Wait — the two engines produce *different* proofs. Is that a bug?

Great question, and no. The dense engine anchors its constraints at `{0, 1, …, n−1}`; the FFT engine anchors them at the `N`-th roots of unity. Those are *different points*, so the QAP polynomials — and hence the concrete values of `A, B, C` — come out different.

Think of it like two survey teams mapping the same square mile: one uses metric coordinates, the other imperial. Both maps are internally consistent; a route planned on one map simply cannot be overlaid on the other. In Groth16 the "units" are baked into the ceremony (the target polynomial `T`, and every SRS point): a proof built against the roots-of-unity `T(x) = x^N − 1` only verifies against a ceremony that committed to *that* `T`. The pairing check knows nothing about engines — it just verifies the algebra `A·B = α·β · V·γ · C·δ` — and that algebra passes exactly when the proof and the ceremony speak the same coordinate system, regardless of which one it is.

The corollary is something you can *demonstrate* in one command (and enjoy doing so): use an FFT ceremony's proving key but ask the dense engine to produce the proof. It is a perfectly reasonable proof — fed to the *right* verifier. Fed to this one, it's garbage, and the verifier says so.

### Try it yourself

**1. See both engines build the same toy circuit.**

```bash
cd groth16-prover
cargo run --release --features bins --bin print_qap_engines
```

This prints the dense QAP (constraint points `{0,1,2}`) and the FFT QAP (domain size 4, roots of unity) for the 3-constraint multiplier circuit, then the two target polynomials. It closes with a parity section that will (correctly) report mismatches — the two engines interpolate over *different* domains, as the "different proofs" subsection above explains. Note the shapes:

- dense: `T(x)` printed with degree 3, coefficients `["", "2", "…510", "1"]` — a real product `(x)(x−1)(x−2)`, ending in `1`;
- FFT: `T(x)` printed with degree 4, coefficients `["…512", "", "", "", "1"]` — read as `x⁴ − 1`, two non-zero terms (the silent `"…512"` entry is `-1`, the empty strings are `0`, both printed as field elements).

Two different `T`, two different worlds — both perfectly fine.

**2. Benchmark the switch (Implementation 1 vs 2 in the scalar path).**

```bash
cd groth16-prover
cargo run --release --features bins --bin benchmark_provers   # ~5–7 minutes, 10,000 proofs each
```

On the reference machine from `README.md` (3-constraint multiplier, single core):

| Implementation | Engine | Prover | Per-proof | vs. Impl 1 |
|----------------|--------|--------|-----------|------------|
| 1 (dense) | `DenseQapEngine` | `NaiveProver` | 3.99 ms | — |
| 2 (FFT) | `FftQapEngine` | `NaiveProver` | 5.56 ms | 0.72× |

Let's be honest about what this shows: **on a 3-constraint toy, the FFT path is a bit *slower*.** The padding overhead (N = 4, plus extra IFFT steps) outweighs the O(n log n) win at this size. Nothing is broken — quadratic beats `n log n` for tiny `n`. The tables turn the moment the circuit stops being toy-sized, which is exactly what the numbers in [What it achieves](#what-it-achieves-at-scale) show. Benchmark runs on your machine will produce different absolutes but the same story.

**3. Prove the same statement through both engines end-to-end.**

Use the deterministic dev toxic waste (no proving key) — each engine uses the *same* fixed scalars, so the comparison is apples-to-apples:

```bash
cd circom/SumOfProducts
G=../../clis/groth16/target/release/groth16

# Implementation 1 machinery — dense engine, naive prover, scalar QAP path
$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
         --engine dense --prover naive --qap-not-on-fly --out /tmp/sop_dense.proof
$G verify --proof /tmp/sop_dense.proof --public /tmp/sop_dense.pub
# → Verification result: VALID

# Implementation 2 machinery — FFT engine, naive prover, scalar QAP path
$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
         --engine fft --prover naive --qap-not-on-fly --out /tmp/sop_fft.proof
$G verify --proof /tmp/sop_fft.proof --public /tmp/sop_fft.pub
# → Verification result: VALID

# Same statement, same witness, same scalars — but different proof bytes:
cmp /tmp/sop_dense.proof /tmp/sop_fft.proof && echo "same" || echo "different"
# → different
```

Both verify. The bytes differ. Same system, different coordinates — just as promised.

> **A note on `--prover naive --qap-not-on-fly`.** The CLI's *default* prover is already Pippenger, and you will meet it in the next section. Since Pippenger produces bit-for-bit identical proofs, the choice between naive and Pippenger does not change this comparison — we only pinned the flags here so the labels match the rungs on the ladder honestly.

**4. Watch the coordinate systems collide.**

Now run a proper FFT ceremony (the real thing, via `ceremony-dev`), then ask the *dense* engine to prove against it:

```bash
TS=../../clis/trusted-setup/target/release/trusted-setup
G=../../clis/groth16/target/release/groth16
cd circom/SumOfProducts

# FFT ceremony → /tmp/sop.pk (and a matching verifying key)
$TS ceremony-dev --circuit sum_of_products.r1cs \
                 --proving-key /tmp/sop.pk --verifying-key /tmp/sop.vk

# Dense-engine proof against the FFT ceremony's key — square peg, round hole:
$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
         --proving-key /tmp/sop.pk --engine dense --out /tmp/sop_mix.proof
$G verify --proof /tmp/sop_mix.proof --public /tmp/sop_mix.pub \
          --verifying-key /tmp/sop.vk
# → Error: "Verification result: INVALID — pairing equation does not hold"

# Same ceremony key, FFT engine → fine:
$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
         --proving-key /tmp/sop.pk --engine fft --out /tmp/sop_match.proof
$G verify --proof /tmp/sop_match.proof --public /tmp/sop_match.pub \
          --verifying-key /tmp/sop.vk
# → Verification result: VALID
```

The moral: engines aren't interchangeable at the ceremony level — they each define their own QAP `T`. Pick one when you run the ceremony, and stay with it. In this repo, the ceremony always uses FFT.

> **What you just achieved.** You ran Implementation 2 back-to-back with Implementation 1, saw both produce valid proofs for the same statement, saw the two coordinate systems collide when mixed, and confirmed the FFT engine certifies proofs for the multi-thousand-constraint circuits the dense engine refuses to touch. Don't worry about the toy-speed being "slower" — that's the O(n²) curve briefly winning a race it always loses. Now watch Implementation 2 earn its keep on a real circuit.

### A first real circuit: Poseidon

The toy is lovely, and useless. Our first "real" circuit is a **Merkle-tree membership proof** built on the **Poseidon hash** — it lives in `circom/PoseidonMerkle/`. It plays the same role (a privacy gadget) as circuits we'll revisit in later installments: prove *"I know a secret commitment that sits inside this public Merkle tree whose root is `digest`"* — without revealing which leaf you mean, or any of the path.

**What is Poseidon, and why was it invented?** Poseidon is a hash function introduced in 2019 by Grassi, Rechberger, Rotaru, Scholl, and Smart, with a single design goal: *be cheap to compute inside a zero-knowledge circuit.* The problem it attacks is that classic hashes are built for the wrong machine:

- **SHA-256 is a chip hash.** Its ANDs, XORs, and rotates are free on a CPU but brutal in an arithmetic circuit over a large prime field — every bit of every word has to be turned into constraints. A SHA-256 hash inside a circuit costs roughly **27,000 constraints**.
- **Poseidon is a field hash.** Its only operations are field additions and field multiplications — precisely the one thing an R1CS constraint already is. No bit-slicing, no integer emulation, no overhead.

Mechanically, Poseidon is a **sponge built on a permutation** over the field, arranged as an SPN: rounds of a tiny S-box (`x → x⁵`, chosen so it permutes the field), a linear diffusion layer (an MDS matrix), and round constants. To keep constraints low it uses the **Hades** round structure — most rounds are *partial* (only one S-box fires) with a few *full* rounds providing the security. The payoff: **a complete 2-to-1 Poseidon compression costs on the order of ~250 constraints** — about a *hundredth* of SHA-256 — and an entire Merkle *path*, the whole membership circuit above, fits in roughly 2,000.

Why is this our "slightly bigger" circuit? Because Poseidon is instantiated **over the exact scalar field we already prove in** (`PoseidonBLS12_381`): the hash field and the proof field are the same field, so hashing inside the circuit costs native field multiplications — no cross-field plumbing. That one property is what lets the stack ship real, on-chain-verifiable membership logic at all, and it's why a "slightly bigger" circuit means **1,911 constraints** here instead of hundreds of thousands. (For context, the earlier field-hash standard *MiMC* was even cheaper per level — the README notes ~38 vs ~250 constraints — but Poseidon carries far better security margins against the algebraic attacks that field hashes attract, and it is already the hash used everywhere else in this BLS12-381 stack.)

### Try it on a slightly bigger circuit

Now the payoff. Point the two engines at the membership circuit and watch:

```bash
cd circom/PoseidonMerkle
G=../../clis/groth16/target/release/groth16

# Implementation 2 machinery (FFT, naive scalar path) on a real circuit:
$G prove --circuit poseidon_merkle_depth2.r1cs \
              --witness witness.wtns \
              --engine fft --prover naive --qap-not-on-fly \
              --out /tmp/pm.proof
$G verify --proof /tmp/pm.proof --public /tmp/pm.pub
# → Verification result: VALID

# Now retry the same statement with the dense engine:
$G prove --circuit poseidon_merkle_depth2.r1cs \
              --witness witness.wtns \
              --engine dense --out /tmp/x.proof
# → thread 'main' panicked ... DenseQapEngine supports 1-14 constraints, got 1911
```

(`--qap-not-on-fly` keeps us strictly on Implementation 2's machinery — the Impl 1/2 scalar path — rather than the on-the-fly shortcut we'll meet as Implementation 5.)

On this tutorial's machine (single core, `--release`), one run looked like this:

| | toy (drill 2's multiplier) | PoseidonMerkle depth-2 |
|---|---|---|
| constraints / wires | 3 / 8 | 1,911 / 1,914 |
| dense engine (Impl 1) | works — ~14 ms/proof | **refuses** (14-constraint cap) |
| FFT engine, scalar path (Impl 2) | works — ~15 ms/proof | works — ~27 s, proof VALID |
| ceremony `ceremony-dev --sparse` | instant | ~2 s |

(The toy rows come from `benchmark_provers` in drill 2 — its hard-coded 3-gate multiplier. Our 5-gate `SumOfProducts` sits in the same millisecond band, and drills 3–4 prove it round-trips to `VALID`.)

Read that table like a story. At toy scale the FFT engine is a hair slower than dense, and nobody cares. At two thousand constraints the dense engine is not slower — it has **stopped existing** — while the FFT engine calmly produces a valid proof in ~27 s on this laptop. The reference machine in the README clocks the same shape at a friendlier ~7 s for the comparable 1,107-constraint circuit, and by the time we've climbed Implementations 5–7 the same 1.9K-constraint proof drops to well under a second there. That gap — "impossible" on the left side of the table, "routine" on the right — is precisely the O(n²) → O(n log n) curve we sketched in [The idea](#the-idea), showing up in the real world.

> **What this section achieves.** You watched the FFT engine cross the line the dense engine can never cross: a non-toy circuit, thousands of constraints, produced and verified end-to-end on implementation 2's own machinery. The ~27 s is the last time we pay the naive-tax at this scale on purpose — Implementations 3–7 exist to break exactly that cost, and we get to dismantle it one wall at a time.

### What it achieves, at scale

The dense engine's 14-constraint cap means the comparison can't even be run head-to-head on real circuits — that's the point. Here is what the FFT path buys relative to the implementation we left behind (`groth16-prover/README.md`):

- **~1000× faster QAP construction at 10⁴ gates.** Per the reference benchmarks, the dense Lagrange path is O(n²) while the FFT path is O(N log N); at ten thousand gates the ratio is on the order of a thousand-fold, and it grows from there.
- **Multi-million-constraint circuits become provable.** The Ed25519 signature circuit in this repo has ~4M constraints / ~4M wires. The dense engine cannot even *start*. With the FFT engine the same circuit proves end-to-end on commodity hardware.
- **The quotient step alone went from >30 min to ~48 s** on the ~79K-constraint Blake2b-224 circuit once `l·r` switched from schoolbook to FFT-based multiplication (`README.md`, Implementation 6 notes).

None of that is magic — it's the textbook O(n²) → O(n log n) curve, applied to a pipeline where `n` routinely reaches tens of thousands. The next implementations don't change the polynomial math; they attack the *other* walls: the O(n) scalar-multiplication loop in proof assembly (Implementation 3), and the O(n²) *memory* of dense matrices (Implementations 6, 7).

---

## Implementation 3 — Pippenger MSM

The goal, in one sentence: **replace the O(n) scalar-multiplication loop in proof assembly with a batched multi-scalar multiplication, so that the prover can handle circuits where proof assembly would otherwise take thousands of independent curve-point multiplications.**

> **What we're improving:** proof assembly — the prover was doing one curve-point multiplication per R1CS variable (or constraint), and that O(n) loop became the bottleneck once FFT eliminated the polynomial work.
> **The idea:** sort the input scalars into buckets by their leading bits, accumulate each bucket sum with free additions, then pay for one final addition per bucket — turning n independent scalar multiplications into O(n / log n) work.
> **Why it's reasonable:** bucket decomposition is exact (no approximation or loss of precision); each bucket sum uses only point additions, and the final reconstruction is a handful of additions and doublings (one running sum per window) rather than one scalar multiplication per point. The trade of n full scalar-mul ladders for n window-additions plus a small fixed overhead is strictly cheaper, both asymptotically and in practice.

### The bottleneck, in plain words

Implementation 2 fixed the polynomial math. But once the QAP polynomials are evaluated at τ, the proof is still *assembled* one point at a time:

- `C = Σ_private a_i·Ψ_i + h(τ)·T(τ)/δ·G1` — one scalar multiplication per private wire;
- `V = Σ_public a_i·Ψ_i` — one per public wire;
- `A` and `B` — two more (small constants).

Each of those scalar multiplications is a full "double-and-add" ladder: roughly 255 doublings and 128 additions for a 256-bit scalar, all independent. With thousands of wires, that's thousands of separate ladders. The code is clear about this — it is a `for` loop calling `generator * (psi * witness)` in each iteration (`clis/trusted-setup/src/prover.rs`, lines 289–291):

```rust
// C = sum_{private} a_i·Psi_P_G1 + h(tau)·T(tau)/delta·G1
let mut c_proj = G1Projective::zero();
for i in 2..witness.len() {
    let psi_scalar = (vs_tau[i] * alpha + us_tau[i] * beta + ws_tau[i]) * delta_inv;
    c_proj += g1_proj * (psi_scalar * witness[i]);
}
```

Every iteration does an independent full scalar multiplication — roughly 255 doublings and 128 additions, repeated for every wire. No sharing. That is the last O(n) wall left from Implementation 1.

### The idea: Pippenger's bucket algorithm

The insight is simple: each scalar-multiplication ladder independently goes through ~255 doublings to reach its power of the generator, even though *all the points share the same base* and differ only in their scalar. If you could somehow share that ladder across points, you would save massively.

That is exactly what **Pippenger's bucket MSM** (multi-scalar multiplication) does, introduced in 1987:

1. **Split each scalar into fixed-width windows.** With `c` bits per window, a 256-bit scalar yields roughly `256/c` digit positions. Pick `c = 4` — that gives 64 windows, each with 16 possible digits (0–15).

2. **One pass over all the points per window.** For each window position, sort the points into `2^c` buckets by their scalar's digit at that position — a point whose digit is `d` at window position `w` lands in bucket `d`. Each point gets added to exactly one bucket per window. Cost: `n` point-additions per window.

3. **Combine each bucket with a running sum.** Within a window position, the buckets share a "place value" (the `w·c` doublings needed to shift to that position). So instead of combining them independently, add them once from the highest bucket down, accumulating into a running total. That is `2^c` additions, not `2^c` scalar multiplications.

4. **Shift the accumulator across windows.** Moving from one window position to the next means shifting the place value up by `c` bits — a batch of `c` doublings. Combine the window accumulator into the final result.

The cost arithmetic is now: `n × (256/c)` point-additions (filling buckets across windows) + `(256/c) × 2^c` additions (combining buckets within windows). That is roughly **`n × 64` additions** instead of **`n × ~383` operations** — about a **6× reduction in group operations** for `c = 4`, and the per-point cost drops from "full double-and-add ladder" to "one addition per window."

The whole pipeline, in one picture:

```mermaid
flowchart TD
    IN["n points P i each with a 256 bit scalar a i"] --> SPLIT["split each scalar into 4 bit windows<br/>64 window positions"]
    SPLIT --> PASS["for each window position w<br/>read digit d of every scalar"]
    PASS --> BUCKET["drop each point into bucket d<br/>1 point add per point per window"]
    BUCKET --> RUNSUM["combine the 16 buckets with a running sum<br/>16 adds per window not 16 ladders"]
    RUNSUM --> SHIFT["shift the place value up by c bits<br/>and fold into the result"]
    SHIFT --> OUT["one batched result sum of a i x P i"]
```

Every window adds each point to exactly one bucket, and the windows quickly shift together — no point ever walks a full 255-step ladder alone.

> **A shopkeeper analogy.** Pippenger is the difference between counting a pile of coins one at a time and sorting them into denomination piles first — once sorted, you count each pile once instead of once per coin.

In code, the switch is from the for-loop `c_proj += g1_proj * scalar` to `G1Projective::msm(bases, scalars)` — a single library call to arkworks' Pippenger implementation (`clis/trusted-setup/src/prover.rs`, line 483):

```rust
// Before (NaiveProver) — one scalar mul per wire
c_proj += g1_proj * (psi_scalar * witness[i]);

// After (PippengerProver) — batched MSM over all wires
c_proj = G1Projective::msm(&c_bases, &c_scalars).expect("MSM length mismatch");
```

### The code change is one struct name

Like the engine swap, the prover swap is trait-based — the `Prover` trait has `prove`, `prove_with_full_pk`, `prove_with_full_pk_sparse`, and the prover's job is only the *group arithmetic* of proof assembly:

```rust
// Before (Implementation 2)
let prover = NaiveProver::new();

// After (Implementation 3)
let prover = PippengerProver::new();
```

Both `NaiveProver` and `PippengerProver` live in `clis/trusted-setup/src/prover.rs` and implement the same `Prover` trait. The engine, the witness, the QAP — none of that changes. You just hand the same inputs to a prover that batches its group arithmetic.

The CLI exposes exactly this knob:

```bash
groth16 prove ... --prover naive      # Implementation 2 prover
groth16 prove ... --prover pippenger  # Implementation 3 prover (default)
```

> **The CLI's default prover is already Pippenger.** Every drill in the Implementation 2 section that omitted `--prover` was *already* running the Implementation 3 prover — the QAP step differs, so the *engine* label was correct, but the proof assembly used Pippenger all along. We only added `--prover naive` in drill 3 and the Poseidon drill so the labels matched the rungs on the ladder honestly.

### Different proof? No — byte-identical

This is the sharpest contrast to the FFT switch. Implementation 2 changed the *coordinate system* (roots of unity vs `0…n−1`), so the proof bytes changed. Implementation 3 changes only *how the group arithmetic is batched* — same scalars, same bases, same group elements, just computed in a different order. The result is **bit-for-bit identical**.

You can prove it:

```bash
cd groth16-prover
cargo run --release --features bins --bin print_proof_pippenger
```

This binary proves the toy 3-constraint circuit twice — once with `NaiveProver`, once with `PippengerProver` — and asserts that `A`, `B`, `C`, and `V` are element-equal (`groth16-prover/src/bin/print_proof_pippenger.rs`, lines 56–59):

```rust
assert_eq!(proof_naive.a, proof_pip.a, "A must match");
assert_eq!(proof_naive.b, proof_pip.b, "B must match");
assert_eq!(proof_naive.c, proof_pip.c, "C must match");
assert_eq!(public_naive.v, public_pip.v, "V must match");
```

Output (bit-for-bit parity and pairing check):

```
✓ Pippenger proof matches naive proof bit-for-bit.
✓ Pairing check PASSED.
✓ Step 3.1 printouts complete.
```

### Try it yourself

**1. Toy: byte parity and the benchmark.**

The benchmark binary (`groth16-prover/src/bin/benchmark_provers.rs`) runs all three implementation paths on the 3-constraint multiplier, 10,000 proofs each:

```bash
cd groth16-prover
cargo run --release --features bins --bin benchmark_provers   # ~5–7 minutes
```

On this laptop (fresh release build, single core):

| Impl | Per-proof | vs Impl 1 | vs Impl 2 |
|------|-----------|-----------|-----------|
| 1 (dense, naive) | ~13.86 ms | — | 1.06× (dense a hair faster) |
| 2 (FFT, naive) | ~14.68 ms | 0.94× | — |
| 3 (FFT, Pippenger) | ~11.42 ms | 1.21× | **1.29×** |

Reference machine from `README.md` (same circuit, same 10k proofs):

| Impl | Per-proof | vs Impl 1 | vs Impl 2 |
|------|-----------|-----------|-----------|
| 1 (dense, naive) | 3.99 ms | — | 1.39× |
| 2 (FFT, naive) | 5.56 ms | 0.72× | — |
| 3 (FFT, Pippenger) | 3.76 ms | 1.06× | **1.48×** |

Ratios are speedups (higher = faster) against the named implementation, matching the convention in `README.md`.

At toy scale the FFT path is a hair slower than dense (padded overhead outweighs polynomial savings at 3 constraints), and Pippenger barely squeezes past naive — there are only a handful of scalar multiplications, and the MSM machinery has some fixed overhead. The real story is at scale, where the MSM overhead is dwarfed by the savings. Next drill.

**2. Poseidon 1,911 constraints: the FullProvingKey path.**

The scalar path's QAP construction is so expensive relative to the MSMs that it drowns out Pippenger's advantage. The *FullProvingKey* path — used when you supply a `.pk` file from the ceremony — is where Pippenger shines: the QAP is already baked into the proving key, and per-proof time is dominated by MSMs over the full key vectors.

```bash
cd circom/PoseidonMerkle
TS=../../clis/trusted-setup/target/release/trusted-setup
G=../../clis/groth16/target/release/groth16

# Build a full proving key (uses Impl 2/3 machinery already — production shape):
$TS ceremony-dev --circuit poseidon_merkle_depth2.r1cs \
                 --proving-key /tmp/pm.pk --verifying-key /tmp/pm.vk \
                 --sparse

# Prove with naive prover (Implementation 5 machinery, naive assembly):
$G prove --circuit poseidon_merkle_depth2.r1cs --witness witness.wtns \
         --proving-key /tmp/pm.pk --prover naive --out /tmp/pm_n.proof

# Prove with Pippenger prover — same key, same witness, one struct swap:
$G prove --circuit poseidon_merkle_depth2.r1cs --witness witness.wtns \
         --proving-key /tmp/pm.pk --prover pippenger --out /tmp/pm_p.proof

# Verify both:
$G verify --proof /tmp/pm_n.proof --public /tmp/pm_n.pub --verifying-key /tmp/pm.vk
# → Verification result: VALID
$G verify --proof /tmp/pm_p.proof --public /tmp/pm_p.pub --verifying-key /tmp/pm.vk
# → Verification result: VALID

# Proof bytes — bit-for-bit identical:
cmp /tmp/pm_n.proof /tmp/pm_p.proof && echo "IDENTICAL" || echo "different"
# → IDENTICAL
```

On this laptop (fresh release build, single core):

| | naive | Pippenger | ratio |
|---|---|---|---|
| Poseidon FPK (1,911 constraints) | ~25.2 s | ~19.9 s | **1.26×** |

The proof bytes are bit-for-bit identical; the difference is purely a speedup on the same group arithmetic.

**3. Scalar-path warning: why Pippenger helps little here.**

If you run the same circuit on the *scalar* path (no `.pk`, `--qap-not-on-fly`):

```bash
$G prove --circuit poseidon_merkle_depth2.r1cs --witness witness.wtns \
         --engine fft --prover naive --qap-not-on-fly --out /tmp/pm_scalar_n.proof
$G prove --circuit poseidon_merkle_depth2.r1cs --witness witness.wtns \
         --engine fft --prover pippenger --qap-not-on-fly --out /tmp/pm_scalar_p.proof
```

The results are only ~1.06× (27.0 s → 25.4 s) — the MSMs are a small slice of scalar-path time, because the QAP construction (`build_qap` + per-wire polynomial evaluation) dominates. **This is precisely why Implementations 5–7 exist:** once the ceremony bakes the QAP into a full proving key, the per-proof cost collapses to just the MSMs, and Pippenger's savings are no longer buried under the QAP tax. On the FullProvingKey path at 1.9K constraints, Pippenger delivers a credible 1.26× improvement; on larger circuits the gain is larger still.

> **What this section achieves.** You swapped one struct name, and the proof assembly changed from O(n) independent scalar multiplications to a batched Pippenger MSM — the single most important optimization for proving at scale. The proof did not change bytes (unlike the FFT switch), confirming that this is purely a speed optimization, not a protocol change. You measured the gain on a real 1,911-constraint circuit and saw it land: modest on the scalar path (where QAP build dominates), solid on the FullProvingKey path (where MSMs are the game), and waiting to grow as circuits scale up.

### What it achieves, at scale

Pippenger's advantage compounds as circuits grow, because the MSM share of prove time grows — and it is already large on production circuits:

- **At ~1.9K constraints:** 1.26× on the FullProvingKey path (the drill above).
- **At ~79K constraints (Blake2b-224):** proof assembly MSMs are a major slice of the already-improved post-Impl-5 times, and Pippenger reduces them substantially.
- **At ~4M constraints (Ed25519):** even with batched MSMs, the `h_query` MSM *alone* consumed ~55% of prove time (~163 s out of ~295 s). Pippenger is what makes that MSM finish in minutes rather than hours — it cuts the assembly from O(n) scalar muls to O(n/log n) additions. (Implementation 7 later removes this MSM entirely by collapsing it to a single scalar mul.)

The key: as circuits grow, the fraction of prove time spent in MSMs *grows*, and Pippenger's O(n/log n) scales better with n than naive's O(n) — the window width can increase with n to flatten the overhead further.

---

## Implementation 4 — the Circom adapter

The goal, in one sentence: **replace the hard-coded Rust matrices with a parser for circom's standard `.r1cs` / `.wtns` binary formats, so that any circuit you can compile with circom becomes a circuit you can prove — without touching Rust.**

> **What we're improving:** the input layer — all R1CS matrices were hard-coded Rust `const` arrays, capping us at 14 constraints and two toy circuits; no real circuit could be proven.
> **The idea:** parse circom's binary `.r1cs` and `.wtns` files directly with a `nom` parser, filling the same `L`/`R`/`O` matrix and witness vector the prover already consumes — zero structural changes to the engine, the prover, or the ceremony.
> **Why it's reasonable:** the R1CS binary format is public, simple, and sectioned (magic/version, then a constraints section of triplets, then a header, then labels); each constraint's `(wire_id, coeff)` triplet maps directly to one non-zero entry in the matrix the prover already knows. No algebraic subtlety — just format conversion.

### The bottleneck, in plain words

Until now, every R1CS reached the prover as hard-coded Rust `const` arrays: `L`, `R`, `O`, `WITNESS` carved into `clis/trusted-setup/src/r1cs.rs`, with a `select_circuit(name)` helper that knows exactly two circuits (`"multiplier"`, `"sumofproducts"`) and fixed-size matrices like `[[u64; 8]; 3]`, typed by hand.

That is a teaching scaffold. It cannot survive contact with the real world: production circuits are written in **circom**, compiled to binary files, and shipped. Real R1CS files are 260 KB, not 900 bytes, and their matrices are far too large to put in source by hand. Implementation 4 is the *input layer* that closes that gap: a parser for the two file formats circom writes.

### The file formats: what circom actually writes

Two files matter: the circuit `.r1cs` and the witness `.wtns`. Both are small, versioned binary formats. You can read them with the same tool we use for any binary — here is the first 28 bytes of the tutorial's toy (run from the repository root):

```bash
xxd -l 28 circom/SumOfProducts/sum_of_products.r1cs
```

```
00000000: 7231 6373 0100 0000 0300 0000 0200 0000  r1cs............
00000010: a002 0000 0000 0000 0100 0000 0200 0000  ................
```

Reading it:

- **bytes 0–3** — magic `"r1cs"`;
- **bytes 4–7** — file-format version (1);
- **bytes 8–11** — number of sections (3);
- **bytes 12–23** — first section header: type 2 (constraints) and a 64-bit size of 672 bytes;
- **byte 24 onward** — the constraints payload: constraint 0's `L` row starts with `1` term, wire `2`, coefficient `−1` (stored as `p − 1`), and so on.

The three sections of a `.r1cs`:

| Type | Content | Toy size | Note |
|------|---------|----------|------|
| 1 | **Header** — field size (32 bytes), the field prime, `n_wires`, `n_pub_out`, `n_pub_in`, `n_prv_in`, `n_labels`, `n_constraints` | 64 B | Always 64 bytes on BLS12-381 |
| 2 | **Constraints** — one per constraint: three sparse vectors, each a list of `(wire, coefficient)` pairs | 672 B | The bulk of the file |
| 3 | **Wire labels** — human-readable signal names | 112 B | The adapter ignores them |

And how the sections actually sit inside the toy file — a serial run of three variable-length chunks, each prefixed by a 12-byte (type `u32` + size `u64`) header:

```mermaid
flowchart LR
    M["r1cs version 1 3 sections<br/>bytes 0 to 11"] --> S2["type 2 header bytes 12 to 23<br/>672 B constraints bytes 24 to 695"]
    S2 --> S1["type 1 header bytes 696 to 707<br/>64 B header payload bytes 708 to 771"]
    S1 --> S3["type 3 header bytes 772 to 783<br/>112 B labels bytes 784 to 895"]
```

The `.wtns` is the same idea with two sections: a header (field size, prime, `n_wires`) and the raw witness values (one 32-byte little-endian field element per wire). Sections may appear in any order — in this file the constraints come first, the header second, the labels last — and the adapter reads them whichever way they arrive.

The parser also explains the memory math you'll meet again in Implementation 6: `CircomCircuit` keeps the matrices **densely** (`Vec<Vec<Fr>>`, constraints × wires). The toy's 896-byte file becomes a 5×14 dense matrix; the Poseidon circuit's 260 KB file becomes **1911 × 1914 × 3 ≈ 351 MB** of field elements in RAM. That number will matter two sections from now.

### The code change: a parser behind the same traits

```rust
use groth16_prover::circom_adapter::CircomCircuit;

let mut circuit = CircomCircuit::from_r1cs("multiplier.r1cs")?; // parse .r1cs
circuit.load_witness("witness.wtns")?;                          // parse .wtns

// The SAME traits as before — only the input source changed:
let engine = FftQapEngine::new();
let prover = PippengerProver::new();
let (proof, public) = prover.prove(
    &engine, &circuit.l, &circuit.r, &circuit.o,
    &circuit.witness, tau, alpha, beta, gamma, delta,
);
```

`clis/trusted-setup/src/circom_adapter.rs` is a hand-rolled `nom` parser — no external `ark-circom` dependency. Both `QapEngine` and `Prover` were already generic over the matrix type (`T: Copy + Into<Fr>`), so parsed `Vec<Vec<Fr>>` matrices and the hard-coded `[[u64; 8]; 3]` constants flow through the same code paths with zero conversion.

### Same input, identical proof

The parity guarantee: the parsed toy matrices are bit-for-bit the hard-coded Rust arrays, so the downstream proof is identical until an *optimization* changes it. Two demonstrations:

- `cargo run --release --features bins --bin print_circom_proof` (from `groth16-prover/`) — proves the parsed multiplier with `DenseQapEngine` + `NaiveProver`, `FftQapEngine` + `NaiveProver`, and `DenseQapEngine` + `PippengerProver`; asserts the dense and Pippenger proofs match the hard-coded circuit's proof exactly, and verifies the FFT proof separately (different bytes, still valid — as we know from Implementation 2);
- `cd clis/trusted-setup && cargo test circom_adapter` — the parser's unit suite builds synthetic `.r1cs` / `.wtns` byte streams and asserts every parsed entry matches `L`, `R`, `O`, `WITNESS` (plus dense-vs-sparse parity).

### Try it yourself — your own circuit, zero Rust edits

This is the rung that changes your workflow. The repo ships a tiny circuit we haven't compiled yet: `circom/SimpleExample/multiplier.circom`, proving `a = x1·x2·x3·x4` with four secrets. Build it, witness it, prove it:

```bash
cd circom/SimpleExample
G=../../clis/groth16/target/release/groth16

# 1. A tiny input file (constraint: a = 2·2·3·4 = 48):
printf '{"x1":"2","x2":"2","x3":"3","x4":"4"}' > input.json

# 2. Compile with circom (R1CS + WASM witness calculator; MUST be bls12381):
circom multiplier.circom --r1cs --wasm --sym --prime bls12381
# → wires: 8, labels: 8

# 3. Generate the witness with snarkjs:
snarkjs wtns calculate multiplier_js/multiplier.wasm input.json witness.wtns

# 4. Prove and verify with the all-Rust stack:
$G prove  --circuit multiplier.r1cs --witness witness.wtns --out /tmp/me.proof
$G verify --proof /tmp/me.proof --public /tmp/me.pub
# → Verification result: VALID
```

The CLI reports what it loaded:

```txt
Loaded circuit: 8 wires, 3 constraints
Using on-the-fly QAP construction (Implementation 5)
Proof generated successfully.
```

Now point the other machinery at these same two files: the scalar path (`--qap-not-on-fly`, either engine, no key), or a `ceremony-dev` key (optionally `--sparse`) proved against with the default FFT engine. Every *coherent* configuration verifies. The one rule, straight from Implementation 2: a ceremony key is always built with the FFT QAP, so pair it with `--engine fft` (the default) — `--engine dense` against a ceremony key is a coordinate mismatch and fails the pairing check. That is the point: **one compile, one witness, and every implementation in this document consumes the result unchanged.** Before this rung, adding that circuit meant hand-typing three matrices into Rust and recompiling.

> **A note on numbering.** The CLI prints "legacy scalar-based QAP construction (Implementation 4)" for the `--qap-not-on-fly` path. In the README's bundled view, "Implementation 4" is the adapter *plus* the scalar QAP path. In this document we separate the two concerns — where the R1CS comes from (this section) and how the QAP is consumed (Implementation 5). Same code, same history, two ways of slicing it; the sprint table at the top is our slice.

### What the parser checks — and what it doesn't

Two failure modes are worth seeing with your own eyes, because they behave very differently.

**It checks: witness length.** Hand the adapter a witness from a *different* circuit:

```bash
cd circom/SumOfProducts
G=../../clis/groth16/target/release/groth16
$G prove --circuit sum_of_products.r1cs \
         --witness ../PoseidonMerkle/witness.wtns --out /tmp/x.proof
# → Error: "failed to load witness: Witness length 1914 does not match n_wires 14"
```

A clean, immediate failure: the parse succeeds, but the sanity check on sizes catches the mix-up before any cryptography runs.

**It does not check: the field.** Coefficients are decoded with `Fr::from_le_bytes_mod_order`, which reduces modulo the BLS12-381 scalar order — and the file's declared prime is stored but never compared. Here is the destructive demonstration: **forget the `--prime bls12381` flag.** Circom's default field is *not* BLS12-381 — `--prime` is required to opt out of it — so the compile silently yields a `.r1cs` for a different curve, and our adapter accepts it all the way through to a *valid* proof:

```bash
cd circom/SimpleExample
G=../../clis/groth16/target/release/groth16
mkdir -p /tmp/wrongfield

circom multiplier.circom --r1cs --wasm -o /tmp/wrongfield     # ← no --prime flag!
snarkjs wtns calculate /tmp/wrongfield/multiplier_js/multiplier.wasm input.json /tmp/wrongfield/witness.wtns
$G prove  --circuit /tmp/wrongfield/multiplier.r1cs --witness /tmp/wrongfield/witness.wtns --out /tmp/wrongfield/wrong.proof
$G verify --proof /tmp/wrongfield/wrong.proof --public /tmp/wrongfield/wrong.pub
# → Verification result: VALID
```

You can see the divergence with your own eyes: with `--prime bls12381` the r1cs header's prime field begins `01 00 00 00 ff ff ff ff …`, while without the flag it begins `01 00 00 f0 93 f5 e1 43 …` — two entirely different numbers, and the parser reads both happily.

It parses, it proves, it *verifies* — silently. The lesson is not "the check is missing", it's *why* it matters. Groth16 is pure algebra: it never asks which prime the file claims. For tiny values like these, the two fields agree, so the proof is honestly valid. The hazard appears the moment coefficients or witnesses step past the boundary of the smaller prime — the adapter silently reinterprets them, and a "valid" proof then attests to a different statement than the circuit intended. And because this rack is **BLS12-381-only**, that must never happen: the stack's ceremonies, pairings, and constants all speak BLS12-381, so the circuit must too. The file's header is not a substitute for the flag — if `--prime bls12381` is ever forgotten, the proof still comes out "VALID", and every one of those checks is lying.

### What it achieves, and what comes next

Implementation 4 turns the prover into a consumer of the standard circom ecosystem: every circuit cross-compiled with `--prime bls12381` is provable with zero Rust changes. It is the input layer that makes the remaining rungs meaningful — dense matrix blow-up (fixed by Implementation 6) and the per-proof QAP construction (fixed by Implementation 5) stop being theoretical the moment you load a real R1CS file.

Still, this rung hasn't made anything *faster*. The QAP is still rebuilt per proof (scalar path) or from ceremony group elements (on-the-fly path), and the matrix memory is still quadratic in the circuit size. Implementation 5 attacks the per-proof QAP.

---

## Implementation 5 — Full proving key + on-the-fly QAP

The goal, in one sentence: **stop rebuilding the QAP on every proof. Bake the per-variable evaluations into a one-time ceremony output — a `FullProvingKey` of group elements with no scalars in it — and let the prover spend each proof doing fast MSMs over that key instead of re-doing polynomial arithmetic.**

> **What we're improving:** the prover's per-proof QAP work — `evaluate_qap_at_tau` + `build_qap` ran O(n²) from scratch on every proof, and the five toxic-waste scalars sat in the proving key, making the file a forgery toolkit.
> **The idea:** let the ceremony compute every `u_i(τ)·G1`, `v_i(τ)·G2`, etc. once, publish them as group elements (no scalars survive), and have the prover reconstruct the proof points via MSMs alone; build `l(x)`, `r(x)`, `o(x)` on the fly (one IFFT per column, O(domain_size) memory) instead of materializing all `u_i(x)` polynomials.
> **Why it's reasonable:** each `u_i(τ)·G1` is a fixed curve point the ceremony computes from public circuit data; MSMing them with the witness reproduces the exact Groth16 algebra without ever touching `τ, α, β, γ, δ`. The on-the-fly accumulation is mathematically identical to building every `u_i(x)` first — same IFFT, same sums — just without the O(n_vars × domain_size) intermediate storage.

### The bottleneck, in plain words

Look at what the scalar path (`--qap-not-on-fly`, the machinery of Implementations 1–4) did *per proof* — even with the FFT engine, even with Pippenger:

1. `engine.evaluate_qap_at_tau(l, r, o, tau)` — compute the Lagrange coefficients `L_c(τ)` at the secret point, then for **every variable** the double loop `Σ_c L[c][s]·L_c(τ)` for `u`, `v`, *and* `w`. That is `O(n_vars × n_constraints)` scalar operations, done from scratch on **every single proof**;
2. `engine.build_qap(l, r, o)` — materialise every `u_i(x)`, `v_i(x)`, `w_i(x)`: `3 × n_vars` polynomials of `domain_size` coefficients. For our 1,911-constraint Poseidon circuit that is about **376 MB** of intermediate field data (`1914 × 2048 × 32 B × 3`), allocated and freed again without the proof changing by a byte;
3. only *then* — assemble `A`, `B`, `C`, `V` and run the MSMs.

Everything in steps 1–2 depends only on the circuit and `τ, α, β, γ, δ`. The witness changes, the **evaluations do not**. And yet the scalar path recomputes them every single time. Worse: it carries the five scalars *itself*. On the legacy key path, the scalars literally sit in the `.pk` file — anyone who gets the proving key can forge every proof undetected.

Two complaints, one fix:

- **it's wasteful** — the per-proof QAP rebuild is the same O(n²)-shaped wall the dense engine hit, just hiding in scalar field arithmetic;
- **it's fragile** — a prover that holds `τ` (in RAM or on disk) is a prover that can be turned into a forger.

### The idea

Move the QAP evaluation **back into the ceremony**, where it belongs, and hand the prover only the *results*: one group element per variable, per query. The ceremony computes — once, then throws the scalars away:

```rust
pub struct FullProvingKey {
    pub vk: VerifyingKey,          // alpha·G1, beta·G2, gamma·G2, delta·G2
    // query vectors the prover MSMs against:
    pub a_query:    Vec<G1Affine>, // u_i(τ)·G1                     → drives A
    pub b_g2_query: Vec<G2Affine>, // v_i(τ)·G2                     → drives B
    pub c_query:    Vec<G1Affine>, // δ⁻¹(β·u_i + α·v_i + w_i)(τ)·G1 → drives C
    pub h_query:    Vec<G1Affine>, // δ⁻¹·τʲ·T(τ)·G1                → drives h·G1
    pub l_query:    Vec<G1Affine>, // public-input part of c_query   → drives V
    // (b_g1_query = v_i(τ)·G1 is kept for phase2; β·G1 and δ·G1 for
    //  arkworks layout parity; Implementation 7 adds optional h_scalar /
    //  h_scalar_tau fields so the prover can skip the h_query MSM on dev keys)
}
```

No scalars. The secret `τ, α, β, γ, δ` are consumed by the ceremony (`ToxicWaste::random`, then dropped) and never survive into the key, the CLI, or the prover. The proof elements become pure multi-scalar multiplications:

```rust
A = MSM(a_query,    witness)   + alpha_g1
B = MSM(b_g2_query, witness)   + beta_g2
C = MSM(c_query[private..], witness[private..])  + MSM(h_query, h.coeffs)
V = MSM(l_query[..n_public],  witness[..n_public])
```

The "on-the-fly" half is about the polynomial side. Instead of `build_qap()` materialising every `u_i(x)` and *then* summing `w_i·u_i(x)` into `l(x)` (O(n_vars × domain_size) memory), the prover walks the variables one at a time, runs one IFFT per matrix column (three per variable), and folds `w_i·column_i` straight into `l(x)` (and likewise into `r(x)`, `o(x)`) — it never holds more than the growing witness polynomials plus one O(domain_size) buffer. Same arithmetic, a fraction of the memory.

```mermaid
flowchart LR
    subgraph ONCE["one time ceremony"]
        TW["toxic waste<br/>tau alpha beta gamma delta"] -->|"evaluate QAP at tau"| G["FullProvingKey<br/>group elements only"]
        TW -->|"erased"| ASH["scalars destroyed"]
    end
    subgraph EVERY["every proof no scalars in sight"]
        CIR["R1CS plus witness"] --> H["l r o built on the fly<br/>one IFFT per column"]
        H --> MSM["MSMs over the key<br/>a b c query points"]
        MSM --> PROOF["proof A B C V"]
    end
    G --> MSM
```

The ceremony is what the previous part of this document called the **trusted setup** — this is precisely the artifact it produces. `ceremony-dev` (dev) and `phase2 finalize` (production MPC) both emit this key format; the file contains **no secrets**, so it can be published, mirrored, and reused with zero security cost.

### The code change

The `Prover` trait gains a second entry point. Implementations 1–4 used the first; Implementation 5 uses the second:

```rust
// Before (Implementations 1–4) — the prover needs the five scalars,
// and rebuilds the whole QAP at tau on every proof:
let (proof, pub) = prover.prove(&engine, &l, &r, &o, &witness,
    tau, alpha, beta, gamma, delta);

// After (Implementation 5, now the default) — the prover needs only a key
// of group elements, and spends the whole proof doing MSMs:
let (proof, pub) = prover.prove_with_full_pk(&engine, &full_pk, &l, &r, &o, &witness);
```

On the CLI, this is now the **default** — you have been using it since Implementation 3's drills! The scalar path is opt-in:

```bash
groth16 prove ...                       # Implementation 5: on-the-fly FPK path
groth16 prove ... --qap-not-on-fly      # Implementation 4: legacy scalar path
```

(The stderr echoes your choice: `Using on-the-fly QAP construction (Implementation 5)` vs `Using legacy scalar-based QAP construction (Implementation 4)`.)

### Same proof, byte for byte

This is the best part. The scalar path and the FPK path are the *same mathematics* — identical `u_i(τ)`, identical `h(τ)`, identical proof formula. Only the computational machinery differs. So with the same deterministic toxic waste, they must emit **the exact same proof bytes**:

```bash
cd circom/SumOfProducts
G=../../clis/groth16/target/release/groth16

# Implementation 4's machinery — scalar path
$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
         --engine fft --prover pippenger --qap-not-on-fly --out /tmp/i4.proof
# Implementation 5's machinery — on-the-fly (default), no proving key
$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
         --engine fft --prover pippenger --out /tmp/i5.proof

cmp /tmp/i4.proof /tmp/i5.proof   # silent = identical
$G verify --proof /tmp/i4.proof --public /tmp/i4.pub   # VALID
$G verify --proof /tmp/i5.proof --public /tmp/i5.pub   # VALID
```

And the same trick at 1,911 constraints (each Poseidon run takes ~20–30 s, but the comparison is the point):

```bash
cd circom/PoseidonMerkle
$G prove --circuit poseidon_merkle_depth2.r1cs --witness witness.wtns \
         --engine fft --prover pippenger --qap-not-on-fly --out /tmp/pm4.proof
$G prove --circuit poseidon_merkle_depth2.r1cs --witness witness.wtns \
         --engine fft --prover pippenger --out /tmp/pm5.proof
cmp /tmp/pm4.proof /tmp/pm5.proof   # silent = identical, at scale too
```

Both verifications report `VALID`. Where the engine swap (Implementation 2) honestly changed the proof bytes because it changed the QAP *domain*, Implementation 5 changes nothing at all — for a fixed engine, the same statement is proven by the same numbers, priced differently. That gives **two** byte-identical pairs: dense/scalar = dense/FPK and FFT/scalar = FFT/FPK. The engine choice still splits the bytes (dense ≠ FFT, as Implementation 2 showed); the scalar-vs-FPK choice no longer does.

### Try it yourself — a ceremony key, and a bit of honesty about sizes

`ceremony-dev` builds a real `FullProvingKey` (dev randomness, same shape as the production MPC output) and the prover happily consumes it:

```bash
cd circom/SumOfProducts
T=../../clis/trusted-setup/target/release/trusted-setup
G=../../clis/groth16/target/release/groth16

$T ceremony-dev --circuit sum_of_products.r1cs \
   --proving-key /tmp/spk.pk --verifying-key /tmp/spk.vk

$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
         --proving-key /tmp/spk.pk --out /tmp/spk.proof
# → Loaded FullProvingKey from /tmp/spk.pk (group elements only, no scalars)

$G verify --proof /tmp/spk.proof --public /tmp/spk.pub --verifying-key /tmp/spk.vk
# → Verification result: VALID
```

Notice what the driver line says: *group elements only, no scalars.* The key is bigger than the legacy one — it stores every `a_query`/`c_query`/`h_query` point — but it stores **no secrets**. That trade is the whole point: a key that has nothing to steal is a key that can live in the open.

The CLI is also defensive about the two formats, and its errors teach you which flag you forgot:

```bash
# Feed the FullProvingKey to the scalar path:
$G prove ... --proving-key /tmp/spk.pk --qap-not-on-fly --out /tmp/x.proof
# → Error: "failed to deserialize legacy ProvingKey: ... If your proving key is a
#   FullProvingKey, use --qap-on-fly (or omit the flag)."

# Feed a legacy scalar key to the on-the-fly path:
$T ceremony --circuit sum_of_products.r1cs --proving-key /tmp/legacy.pk --verifying-key /tmp/legacy.vk
$G prove ... --proving-key /tmp/legacy.pk --out /tmp/x.proof
# → Error: "failed to deserialize FullProvingKey: ... If your proving key is a
#   legacy scalar-based key, use --qap-not-on-fly."
```

(The legacy `ceremony` command exists only for diagnostics; its help text marks it **deprecated**, precisely because it writes the scalars into a file.)

### Per-proof time at 1,911 constraints — measured

The speed story requires one discipline: build the key **once**, outside the timed loop, because the key build is the very thing we're amortising. On this tutorial's machine (single core, `--release`):

```bash
cd circom/PoseidonMerkle
T=../../clis/trusted-setup/target/release/trusted-setup
G=../../clis/groth16/target/release/groth16

# 1. The key, once (this includes the QAP evaluation — one-time tax):
time $T ceremony-dev --circuit poseidon_merkle_depth2.r1cs \
       --proving-key /tmp/pm.pk --verifying-key /tmp/pm.vk
# → real 6.8s

# 2. Per-proof, Implementation 5, key already built:
time $G prove --circuit poseidon_merkle_depth2.r1cs --witness witness.wtns \
       --engine fft --prover pippenger --proving-key /tmp/pm.pk --out /tmp/pm.proof
# → real 18.6s

# 3. The same circuit through the scalar path (Implementation 4):
time $G prove --circuit poseidon_merkle_depth2.r1cs --witness witness.wtns \
       --engine fft --prover pippenger --qap-not-on-fly --out /tmp/pm_s.proof
# → real 26.0s
```

| | Scalar path (Impl 4) | FullProvingKey path (Impl 5) |
|---|---|---|
| one-time ceremony | — | ~6.8 s |
| per-proof, Poseidon 1,911 constraints | ~26.0 s | ~18.6 s |
| ratio | — | **≈ 1.4×** |
| per-proof, README reference toy | 4.00 ms (impl 4c) | 1.72 ms (impl 5b) — **≈ 2.3×** |

The toy's gap is larger because the on-the-fly overhead is negligible for 8 wires while the scalar path still re-evaluates the QAP; at 1,911 constraints the FPK path still rebuilds the witness polynomials `l, r, o` and the quotient `h` (that part remains per-proof — it depends on the witness), so the ~1.4× is the honest saving from dropping exactly the `build_qap` + `evaluate_qap_at_tau` tax.

> **Amortisation is the message.** The ceremony is a one-time, circuit-lifetime cost — its ~7 s buys every proof for that circuit. The more proofs you produce, the cheaper each one's share of the key becomes; the scalar path pays its QAP tax *every single time*, forever.

### What it achieves, at scale

- **It removes a quadratic wall from the per-proof path.** The scalar path's `evaluate_qap_at_tau` is `O(n_vars × n_constraints)`; at Blake2b-224 scale (~79K wires) that alone swamps everything else, and at Ed25519 scale (~4M constraints) it is infeasible to repeat per proof. The FPK ceremony pays that evaluation exactly once, then batch-computes the query points with fixed-base MSMs; every proof after that is just MSMs over the key.
- **It makes the certificate safe to store and ship.** No `τ, α, β, γ, δ` anywhere: the key's silence about the scalars is what makes the MPC ceremony (Part Two of this document) meaningful, and the on-chain verifier compatible with the on-disk artifacts.
- **It sets the table for what's left.** With the QAP tax gone, per-proof time is now dominated by the h-MSM and the matrix memory — which is precisely what Implementations 6 and 7 dismantle next.

### What comes next

Both remaining bottlenecks are now visible in the open:

- **Memory is still dense.** The `CircomCircuit` matrices are `n_constraints × n_wires` — 351 MB for Poseidon, ~558 GiB for Blake2b-224. On-the-fly fixed the *QAP* blow-up; Implementation 6 keeps the `.r1cs` sparsity and fixes the *matrix* blow-up, and it's why the 79K-constraint circuit becomes practically provable.
- **The h-MSM is still the biggest single point cost.** `h_query` is one group element per coefficient of `h`; at Ed25519 scale that MSM alone was ~55% of prove time. Implementation 7 collapses it to a single scalar multiplication.

Implementation 6 attacks the memory; Implementation 7 attacks the h-MSM.

---

## Implementation 6 — sparse matrices

The goal, in one sentence: **stop inflating circom's native sparse constraint vectors into dense `n_constraints × n_wires` matrices, so that memory drops from O(n²) to O(#non-zero entries) and circuits like Blake2b-224 and Ed25519 become provable on commodity hardware.**

> **What we're improving:** the matrix memory — Implementation 5's `CircomCircuit` stored `L`, `R`, `O` as dense `Vec<Vec<Fr>>` of shape `n_constraints × n_wires`, consuming 335 MiB for Poseidon, ~558 GiB for Blake2b-224, and ~1.4 PiB for Ed25519 — all before a single proof computation began.
> **The idea:** keep the `.r1cs` native sparse triplet format `(wire_id, coeff)` per constraint and fill the witness-polynomial *evaluations* directly from it: for each constraint `j`, `l(ωʲ) = Σ coeff · witness[wire_id]` over that row's non-zeros, and likewise `r(ωʲ)`, `o(ωʲ)`. One pass over the non-zeros (O(#non_zero) instead of O(n_constraints × n_wires)), then a single IFFT per matrix — three IFFTs total, versus Implementation 5's three *per variable* — recovers `l(x)`, `r(x)`, `o(x)`.
> **Why it's reasonable:** each non-zero entry `(constraint_id, wire_id, coeff)` contributes exactly `coeff × witness[wire_id]` to the evaluation `l(ω^constraint_id)` (and analogously for `r` and `o`); every absent entry contributes zero. Summing the non-zeros and running the IFFT therefore gives the same `l(x)`, `r(x)`, `o(x)` as the dense path, so the quotient `h(x)` and the final proof are bit-for-bit identical.

### The bottleneck, in plain words

Implementation 5 eliminated the per-proof QAP rebuild and made the proving key safe to publish. But it still loaded the R1CS into dense matrices:

```rust
// CircomCircuit (dense, Impl 5) — n_constraints rows × n_wires columns
let L: Vec<Vec<Fr>> = vec![vec![Fr::zero(); n_wires]; n_constraints];
let R: Vec<Vec<Fr>> = vec![vec![Fr::zero(); n_wires]; n_constraints];
let O: Vec<Vec<Fr>> = vec![vec![Fr::zero(); n_wires]; n_constraints];
```

For Poseidon (1,911 constraints × 1,914 wires) that is 335 MiB of zero-filled RAM. For Blake2b-224 (79,371 × 78,605) it is ~558 GiB. For Ed25519 (4,047,021 × 4,000,207) it is ~1.4 PiB. The dense format stores *every* entry — including the zeros that correspond to wires that do not appear in a given constraint. Circom's `.r1cs` format does not do this: it stores only the non-zero `(wire_id, coeff)` pairs per constraint, typically 2–10 entries out of thousands. The dense adapter was a convenience; it is now the wall.

### The idea

Keep the sparse representation and accumulate witness polynomials directly from it:

```mermaid
flowchart LR
    subgraph DENSE["dense path Impl 5"]
        D_R1CS["r1cs sparse triplets"] -->|inflate| D_MAT["n constraints x n wires<br/>zero filled matrices"]
        D_MAT --> D_LOOP["for every variable<br/>for every constraint<br/>add term"]
    end
    subgraph SPARSE["sparse path Impl 6"]
        S_R1CS["r1cs sparse triplets"] -->|keep sparse| S_LOOP["for every constraint<br/>for every non zero entry<br/>add term"]
    end
    D_LOOP --> WITNESS["l x r x o x<br/>identical dense polynomials"]
    S_LOOP --> WITNESS
```

The dense path walks `n_constraints × n_wires` positions (most of them zero). The sparse path walks only the positions where `coeff ≠ 0` — typically a few thousand per circuit, not millions. Both produce the same `l(x)`, `r(x)`, `o(x)` polynomials.

The sparse adapter (`SparseCircomCircuit`) lives in `circom_adapter.rs` and parses the `.r1cs` constraint sections directly into per-constraint triplet vectors without expanding them:

```rust
pub struct SparseCircomCircuit {
    pub n_wires: u32,
    pub n_constraints: u32,
    pub l: Vec<Vec<(u32, Fr)>>,  // per-constraint: (wire_id, coeff)
    pub r: Vec<Vec<(u32, Fr)>>,
    pub o: Vec<Vec<(u32, Fr)>>,
    pub witness: Vec<Fr>,
}
```

Each row stores exactly the non-zero `(wire_id, coeff)` pairs from the `.r1cs` binary — the same data the file contains, nothing expanded.

The CLI makes sparse a flag, not a new engine:

```bash
groth16 prove ... --sparse               # sparse path, on-the-fly QAP
trusted-setup ceremony-dev ... --sparse  # sparse key build
```

`--sparse` always uses the FFT engine internally (`FftQapEngine`) and rejects `--qap-not-on-fly` — the sparse path is only implemented for the on-the-fly FPK flow (Implementation 5's machinery). This keeps the code simple: sparse changes the *input representation and accumulation order*, not the engine, the quotient, or the MSMs.

### Memory formula

The dense path's constraint-matrix memory scales as the product of constraints and wires:

```
dense matrix = n_constraints × n_wires × 32 B × 3   (for L, R, O)
```

The sparse path's constraint-matrix memory scales with the number of non-zero entries:

```
sparse matrix = #non_zero_entries × 40 B
```

(The 40 B per entry is a `(u32, Fr)` pair — 4 bytes for the wire ID and 32 bytes for the coefficient, plus 4 bytes padding.) On top of the constraint matrix, both paths hold three `domain_size`-length evaluation vectors (`domain_size × 3 × 32 B`) while they run their IFFTs; that working set is the same in both paths, so the tables below compare the matrix figures only.

### Per-proof time and memory — measured on this machine

The `benchmark_sparse` binary on this laptop (`--release`, single core):

**PoseidonMerkle depth-2 (1,914 wires, 1,911 constraints, 2 public):**

| | Dense (Impl 5) | Sparse (Impl 6) | Reduction |
|---|---|---|---|
| Matrix memory | 335 MiB | 0.2 MiB | **1,389×** |
| Per-proof (pippenger) | 18.8 s | 991 ms | **19.0×** |

**Toy multiplier (8 wires, 3 constraints):**

| | Dense (Impl 5) | Sparse (Impl 6) |
|---|---|---|
| Per-proof (pippenger) | 5.94 ms | 5.68 ms |

At toy scale the sparse path is about the same speed — the overhead of iterating triplets instead of dense columns is lost in the noise. At 1,911 constraints the dense path runs `3 × 1,914` IFFTs of length 2,048 (one per column, per matrix), while the sparse path does a single pass over 6,319 non-zeros and just three IFFTs. The **19× speedup** comes from that avoided transform work.

### Try it yourself — sparse and dense on the same circuit

```bash
cd circom/SumOfProducts
G=../../clis/groth16/target/release/groth16

# Dense (Impl 5 default):
$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
         --engine fft --prover pippenger --out /tmp/dense.proof

# Sparse (Impl 6):
$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
         --engine fft --prover pippenger --sparse --out /tmp/sparse.proof

cmp /tmp/dense.proof /tmp/sparse.proof   # silent = identical
$G verify --proof /tmp/dense.proof  --public /tmp/dense.pub   # VALID
$G verify --proof /tmp/sparse.proof --public /tmp/sparse.pub  # VALID
```

Same proof bytes. Same verification. The only difference is how much memory was allocated to get there.

### What it achieves, at scale

This is the rung where the memory story changes from "works on a laptop" to "works on production circuits":

| Circuit | Wires | Constraints | Dense matrix | Sparse matrix | Reduction |
|---------|-------|-------------|-------------|---------------|-----------|
| Poseidon depth-2 | 1,914 | 1,911 | 335 MiB | 0.2 MiB | 1,389× |
| Blake2b-224 | 78,605 | 79,371 | ~558 GiB | ~15 MiB | ~38,000× |
| Ed25519 | 4,000,207 | 4,047,021 | ~1.4 PiB | ~506 MiB | ~2,900,000× |

(Computed from the `.r1cs` headers in `circom/`: dense = `3 × n_constraints × n_wires × 32 B`, sparse = `#non-zero entries × 40 B`, matching `benchmark_sparse`'s memory metric. End-to-end process memory is larger — the proving key, MSM buckets and IFFT buffers bring a real Blake2b-224 run to a few hundred MiB.)

The proof does not change — the same Groth16 formulas, the same MSM vectors, the same pairing check. What changes is that the prover no longer needs to allocate a zero-filled matrix whose size is the product of two circuit dimensions, most of which are zero. At Blake2b-224 scale, the dense path OOMs before a single proof is computed; the sparse path's constraint matrix is ~15 MiB (peak process memory ~280 MiB) and proves in ~5 s on the reference machine (ceremony ~18 s, end-to-end ~26 s). At Ed25519 scale the dense path is physically impossible on any existing hardware; the sparse path fits in ~3 GiB of process memory.

### What comes next

Sparse matrices fix the memory wall. The last remaining bottleneck is the h-MSM: `h_query` is one group element per coefficient of the quotient polynomial, and at Ed25519 scale that MSM alone was ~55% of prove time. Implementation 7 collapses it to a single scalar multiplication.

---

## Implementation 7 — h-query scalar compression + parallel proof assembly

The goal, in one sentence: **collapse the million-point `h_query` MSM — the single most expensive operation at Ed25519 scale — into one scalar multiplication, and overlap the remaining MSMs in parallel.**

> **What we're improving:** the h-commitment — `MSM(h_query, h_coeffs)` was one group element per quotient polynomial degree (~4M points at Ed25519 scale), consuming ~55% of prove time (~163 s out of ~295 s); the remaining proof assembly was sequential.
> **The idea:** the h MSM has a closed-form collapse: `Σ_j h_j · δ⁻¹·τʲ·T(τ)·G1 = δ⁻¹·T(τ) · h(τ) · G1`. Replace the entire vector MSM with one scalar multiplication `g · (δ⁻¹·T(τ) · h(τ))`, and run the three remaining independent MSMs (A, B, C_private) in parallel via `rayon::join`.
> **Why it's reasonable:** this is an exact algebraic identity — no approximation, no rounding, no loss. For the same circuit and the same toxic waste it yields the same proof points as the MSM path (asserted by four unit tests across all prover variants), and the parallel join is a correct reordering of independent computations.

### The bottleneck, in plain words

Implementation 6 made the prover *fit* in memory. Implementation 7 makes it *fast at the top end*. Here is where Ed25519-scale proving time went before Impl 7:

| Step | Time | % of total |
|------|------|-----------|
| Quotient construction `(l·r − o) / T` | ~48 s | ~16% |
| `h_query` MSM (4M points × `h_coeffs`) | ~163 s | **55%** |
| A, B, C, V MSMs (sequential) | ~84 s | 28% |
| Pairing check | ~0.1 s | <1% |

That h MSM dominates because it is a *dense* MSM — 4 million G1 points, each multiplied by one h coefficient, then summed. At Ed25519 scale the `h_query` vector alone is ~384 MB of uncompressed G1 points.

### The idea

The h MSM has a closed-form collapse that makes the entire vector unnecessary at prove time. Look at what each `h_query` point *is*:

```
h_query[j] = δ⁻¹ · τʲ · T(τ) · G1
```

The prover computes:

```
C_h = Σ_j h_j · h_query[j]
    = Σ_j h_j · δ⁻¹ · τʲ · T(τ) · G1
    = δ⁻¹ · T(τ) · (Σ_j h_j · τʲ) · G1
    = δ⁻¹ · T(τ) · h(τ) · G1
```

The sum `Σ_j h_j · τʲ` is exactly `h(τ)` — the quotient polynomial evaluated at τ. So the whole million-point MSM collapses to one scalar multiplication:

```rust
// One scalar multiply, replaces a million-point MSM:
let h_tau = h.evaluate(&tau);                    // h(τ) as a single field element
let h_commitment = G1Affine::generator() * (h_scalar * h_tau);
// where h_scalar = δ⁻¹ · T(τ), precomputed by the ceremony
```

```mermaid
flowchart LR
    subgraph MSM_PATH["legacy full h query MSM"]
        H_COEFFS["h coeffs 0 to 4 million"] --> MSM["MSM over h query and h coeffs<br/>about 163 s at Ed25519"]
    end
    subgraph SCALAR_PATH["fast path one scalar mul"]
        H_POLY["h x polynomial"] --> EVAL["evaluate h at tau"]
        EVAL --> MUL["g1 times h scalar times h at tau<br/>microseconds"]
    end
```

Both produce the same curve point. The fast path just gets there by a shorter algebraic road.

**Parallel assembly.** The three remaining MSMs — A, B, and C_private — are independent. The Pippenger prover runs them in parallel via nested `rayon::join`:

```rust
// A, B, and C_private are independent — compute them in parallel:
let (a, (b, c_private)) = rayon::join(
    || G1Projective::msm(&a_query, witness),                    // A
    || rayon::join(
        || G2Projective::msm(&b_g2_query, witness),             // B
        || G1Projective::msm(&c_query[priv..], &witness[priv..]), // C_private
    ),
);
let c = c_private + h_c;  // C = C_private + h_commitment
```

On a single core this is a no-op; on multi-core it gives ~1.5–2× for the assembly step.

### The security subtlety: h_scalar_tau

Here is the part the tutorial has been building toward, and why Implementation 7 *must* be understood alongside the trusted-setup ceremony.

The fast path needs `h(τ)` — the quotient polynomial evaluated at the secret τ. To compute this, the prover needs τ. The dev ceremony writes τ into the proving key as `h_scalar_tau`:

```rust
// clis/trusted-setup/src/ceremony.rs — dev path
h_scalar:     Some(h_scalar_base),   // δ⁻¹·T(τ)
h_scalar_tau: Some(tw.tau),          // τ itself
```

**This is a scalar in the proving key.** The tutorial's repeated rule — "scalars must never survive into the key" — is violated here, and that is deliberate: it is a dev-only convenience, not a production path. The `--h-scalar` flag is opt-in on `ceremony-dev`, not the default, precisely because it writes τ into the key.

In a real MPC ceremony, `phase2 finalize` hardcodes both fields to `None`:

```rust
// clis/trusted-setup/src/phase2.rs — production MPC path
h_scalar: None,     // the prover must use the full h_query MSM
h_scalar_tau: None, // tau was never retained by any participant
```

No participant in the MPC ever knew the accumulated τ; it cannot be written into the key. So the production prover falls back to the `h_query` MSM — the same MSM that Implementation 6 left untouched (it fixed memory, not the h-commitment), and that parallel assembly (also in Impl 7) runs on multi-core. The dev fast path is a performance shortcut for testing, not a security model.

### The code change

The `FullProvingKey` gains two optional scalar fields:

```rust
pub struct FullProvingKey {
    // ... a_query, b_g2_query, c_query, h_query, l_query (unchanged) ...
    pub h_scalar: Option<Fr>,      // δ⁻¹·T(tau), set by --h-scalar
    pub h_scalar_tau: Option<Fr>,  // tau itself, dev-only, None in production
}
```

The prover auto-detects which path to use — no CLI flag, no option, just a property of the key:

```rust
let h_c = if let (Some(h_scalar), Some(tau)) = (full_pk.h_scalar, full_pk.h_scalar_tau) {
    // Fast path (Impl 7): one scalar multiplication
    let h_tau = h.evaluate(&tau);
    G1Projective::from(G1Affine::generator()) * (h_scalar * h_tau)
} else {
    // Legacy path (Impl 6): full h_query MSM
    G1Projective::msm(&full_pk.h_query[..h_len], &h.coeffs[..h_len])
};
```

On the CLI, no new flags appear on `groth16 prove` — the fast path is a property of the key, not the command:

```bash
# Build a key with h-scalar compression (ceremony-dev only):
trusted-setup ceremony-dev --circuit X.r1cs --sparse --h-scalar \
  --proving-key X.pk --verifying-key X.vk

# Prove — the prover auto-detects the fast path:
groth16 prove --circuit X.r1cs --witness X.wtns --sparse --proving-key X.pk --out X.proof
# (stderr: "Loaded FullProvingKey from X.pk (group elements only, no scalars)")
```

### Same proof points (same circuit + same toxic waste)

The fast path is an algebraic identity, not an approximation. Four unit tests assert this for every prover variant:

```bash
cd clis/trusted-setup
cargo test h_scalar --release
# → test_h_scalar_matches_h_query_naive_dense ... ok
# → test_h_scalar_matches_h_query_pippenger_fft ... ok
# → test_h_scalar_matches_h_query_pippenger_sparse ... ok
# → test_h_scalar_produces_valid_proof ... ok
# + 1 CLI round-trip test (full_ceremony_dev_h_scalar_prove_verify_roundtrip)
```

Each test builds the same circuit with deterministic toxic waste, one key *with* `h_scalar` and one *without*, and asserts that all four proof elements — `A`, `B`, `C`, `V` — are point-equal. (A proof is not byte-identical across different key types in general, but it is valid and — for the same circuit and toxic waste — identical at the group-element level.)

### Try it yourself — h-scalar key end-to-end

```bash
cd circom/SumOfProducts
T=../../clis/trusted-setup/target/release/trusted-setup
G=../../clis/groth16/target/release/groth16

# Build a sparse key with h-scalar compression:
$T ceremony-dev --circuit sum_of_products.r1cs --sparse --h-scalar \
  --proving-key /tmp/pk7.pk --verifying-key /tmp/pk7.vk

# Prove:
$G prove --circuit sum_of_products.r1cs --witness witness.wtns \
  --sparse --proving-key /tmp/pk7.pk --out /tmp/pk7.proof

$G verify --proof /tmp/pk7.proof --public /tmp/pk7.pub --verifying-key /tmp/pk7.vk
# → Verification result: VALID
```

On the toy circuit the h-scalar key is *slightly larger* (two 32-byte scalars appended), because `h_query` is only 4 entries — the MSM was never the bottleneck here. The benefit appears at scale.

### Per-proof time — measured on this machine

The `benchmark_sparse` binary on this laptop (`--release`, single core):

**PoseidonMerkle depth-2 (1,914 wires, 1,911 constraints):**

| Path | Per-proof | Speedup |
|------|-----------|---------|
| Sparse legacy (Impl 6, h_query MSM) | 991 ms | — |
| Sparse h-scalar (Impl 7, scalar mul) | 624 ms | **1.59×** |

**Toy multiplier (8 wires, 3 constraints):**

| Path | Per-proof | Speedup |
|------|-----------|---------|
| Sparse naive legacy | 5.62 ms | — |
| Sparse naive h-scalar | 1.95 ms | **2.88×** |
| Sparse pippenger legacy | 5.68 ms | — |
| Sparse pippenger h-scalar | 4.01 ms | **1.42×** |

At toy scale the `h_query` MSM is only 4 points — trivial for both scalar and Pippenger paths — so the speedup is modest. The NaiveProver shows the cleanest picture: the h-scalar path eliminates a scalar-by-scalar loop entirely, giving ~3× even at 8 wires. The PippengerProver's overhead on tiny MSMs absorbs most of the savings.

At Poseidon scale (1,911 constraints), the h_query MSM is 2,048 points — still small enough that the ~1.6× improvement is noticeable but not dramatic. The real payoff is at Ed25519 scale.

### What it achieves, at scale

| Circuit | Per-proof time (Impl 6) | Per-proof time (Impl 7) | Speedup |
|---------|------------------------|------------------------|---------|
| Poseidon (1,911 constraints) | 991 ms | 624 ms | **1.59×** |
| Blake2b-224 (~79K constraints) | ~5 s | ~4.5 s | ~1.1× |
| Synthetic 20K | 82.75 s | 15.28 s | **5.4×** |
| Synthetic 40K | 371.69 s | 48.35 s | **7.7×** |
| Ed25519 (~4M constraints) | ~5 min | ~2 min | **>2×** |

(Blake2b-224, Ed25519, and synthetic numbers from the README benchmark table, measured on a separate reference machine.)

The speedup grows with circuit size because the h_query MSM is O(n_constraints) — at Ed25519 scale it alone was ~55% of prove time. Eliminating it does not just save time; it reshapes the cost profile so that no single step dominates.

The parallel `rayon::join` on the remaining MSMs gives an additional ~1.5–2× on multi-core — visible on the Ed25519 numbers but not on a single-core laptop. Together, the two Impl 7 optimizations bring Ed25519 proving from ~5 minutes down to ~2 minutes, and the 20K synthetic circuit from 83 seconds to 15 seconds.

> **On key size.** The `h_query` vector is still serialized in the current `.pk` file (for production MPC fallback compatibility — the production key sets `h_scalar: None` and must carry the full vector). Eliminating `h_query` from the on-disk format when `h_scalar` is present is a straightforward serialization follow-up; the prover never touches it in the fast path. The runtime benefit is the point; the file-size optimization is a separate release.


## The trusted-setup ceremony

The engineering sprint makes Groth16 *fast*; the ceremony makes it *secure*. It is the one production concern we must get right before any of the speed matters — a fast prover for a broken system is just a fast way to forge. We first build the foundations (who must not know what, and why), then run both ceremonies this repository ships: the single-party `ceremony-dev` end to end, and the multi-party `phase2` workflow that is the production shape.

### Why the scalars must be secret and random

The five scalars `τ, α, β, γ, δ` are the *cryptographic heart* of Groth16. If any party knows them, the entire proof system collapses. This is not an exaggeration — it is a mathematical theorem. Let us see why.

> **Recap from Installment 1.** The prover evaluates polynomials at a single secret point `τ` "in the exponent": proof element `A` encodes `l(τ) + α`, element `B` encodes `r(τ) + β`, and element `C` locks the witness to the circuit through `α`, `β`, `γ`, `δ`. The verifier never sees `τ` — it only sees the curve points `τⁱ·G1`, `τⁱ·G2` produced by the ceremony. The entire protocol rests on `τ` (and its friends) staying secret forever.

#### The forgery attack if τ is known

Suppose an attacker learns `τ = 6`. They can now compute `T(τ) = 720` directly. They can pick *any* fake witness they want — say, `a = 100, b = 100, c = 100, d = 100, e = 100, f = 100, g = 100, h = 100` — which gives intermediates `p1 = 10000, p2 = 10000, p3 = 10000, p4 = 10000, p5 = 10000, p6 = 10000`. This witness does not need to satisfy the R1CS constraints in the polynomial sense; the attacker can simply compute `l(τ), r(τ), o(τ)` and then *choose* `h(τ)` to make the equation balance:

```
h(τ) = (l(τ)·r(τ) − o(τ)) / T(τ)
```

Because the attacker knows `τ`, they can compute this quotient even when the witness is garbage. They then build proof elements `A, B, C` using the *legitimate* SRS points (which are public) and their chosen `h(τ)`. The verifier's pairing check will pass — because the equation is algebraically satisfied at `τ` — even though the witness violates the actual circuit constraints at every other point.

In other words, **knowledge of `τ` lets the attacker "cheat" the single-point check without ever satisfying the multiplicative constraints.** The same logic applies to `α, β, γ, δ`: if any of them are known, the attacker can separate the public and private parts of the proof arbitrarily, forging a valid-looking proof for any statement.

#### Why randomness matters

You might ask: why not just hard-code `τ = 42` and publish it? Everyone would know it, but at least the system would be transparent.

That fails immediately: a published `τ` is exactly what the forgery attack above needs. Anyone could pick a garbage witness and balance the equation at `τ` directly — no precomputation, no ceremony knowledge required. Secrecy of `τ` is not an operational detail; it *is* the soundness assumption. Transparency has to come from the *process* that produces `τ` (the MPC ceremony below), never from publishing the value.

Secrecy alone is not enough either — `τ` must also be **unpredictable**. If the scalars came from a small or guessable space, an attacker could enumerate candidates and test each one against the public SRS point `τ·G1` until it matches. One match recovers `τ`, and the forgery attack applies again. Cryptographically secure randomness, contributed independently by every ceremony participant, is what keeps that search out of reach.

Moreover, `α, β, γ, δ` must be *independent* random values. If `α = β`, the proof element `C` loses its binding between the left and right witness polynomials, and an attacker can swap `l(τ)` and `r(τ)` without detection. If `γ = δ`, the wall between the public-input commitment and the private-input part of `C` disappears, and an attacker can forge by shifting terms across it. (This is not hypothetical hygiene: `ToxicWaste::random` in `clis/trusted-setup/src/ceremony.rs` rejection-samples until all five scalars are non-zero and pairwise distinct.)

#### The ceremony intuition: 1-of-N trust

Groth16 solves this with a **trusted setup ceremony**: multiple participants jointly generate the scalars, each contributing their own randomness. The security guarantee is simple and powerful:

> **As long as at least one participant was honest and truly destroyed their randomness, the final `τ` remains unknown forever.**

Even if every other participant colluded and shared their secrets, they cannot reconstruct `τ` without the missing contribution. This is why the ceremony needs many independent participants — the probability that *everyone* is dishonest and keeps a backup decreases as the participant count grows.

#### Dev values vs. dev ceremony vs. production ceremony

The word "dev" hides two different things in this stack, so let us separate all three rows explicitly:

| Purpose | Scalars | Security | Why we use it |
|---------|---------|----------|---------------|
| **Learning & debugging** (Installment 1's `print_*` binaries) | Fixed small primes (`α=5, β=7, γ=11, δ=13`, with `τ=6` for `SumOfProducts`, `τ=3` for the multiplier), printed in the source | **None** — anyone can forge | Every value is printable and reproducible bit-for-bit. You can add a `println!` and see exactly what the code does. |
| **Dev testing & CI** (`ceremony-dev`) | Fresh local randomness, drawn by one party in one process | **None** — that one party knows all five scalars | Fast (milliseconds), and produces the *same* `.pk` format as production, so tests and CI exercise the real pipeline cheaply. |
| **Production** (`phase2`) | Large random field elements, contributed by many parties in an MPC ceremony | Secure if at least one ceremony participant was honest | The scalars are never assembled in one place. Only the curve points `τ^i·G1`, `τ^i·G2`, etc. are published. |

The first row is insecure because the scalars are printed in the source — anyone can forge — and that is precisely what made it invaluable for learning: Installment 1 used those fixed values at every step so that every printout reproduces exactly. The second row is insecure for a different reason: the scalars *are* random, but a single party generated all of them, so that party can forge. Only the third row is safe for real-world deployment, and it is what the rest of this part builds toward.

> **The bottom line.** Groth16's speed and compactness come from a *single* secret evaluation point `τ`. That point must remain secret forever, or the proof system becomes a forgery factory. The trusted setup ceremony is the mechanism that creates `τ`, embeds it into curve points, and then destroys it — provided at least one participant was honest. This is the fundamental trade-off of Groth16: you get the smallest and fastest proofs in cryptography, but you must trust the ceremony once.

### The scalars and who must not know them

All five scalars must be unknown to every party after the ceremony — the prover, the verifier, and any third party. The ceremony is run by a dedicated group of **organizers** who are independent of both the prover and the verifier: they generate the scalars jointly, embed them into curve points (the SRS), and then destroy the raw scalars. The prover and verifier never participate in the ceremony and never see the raw scalars — they interact only with the curve points. The prover uses the full SRS (power tables + proving key), and the verifier uses only a small subset (the verifying key). This is why the setup is "trusted": the security guarantee is that at least one organizer honestly destroyed their contribution, making it impossible to reconstruct any of the five scalars.

| Parameter | Dev value (Installment 1) | Role | Risk if leaked |
|-----------|-------------|------|----------------|
| `τ` (tau)   | 6   | Secret evaluation point — encodes the SRS power tables `τⁱ·G1`, `τⁱ·G2` | Attacker computes `h(τ)` for any fake witness, forging proofs for false statements |
| `α` (alpha) | 5   | Binds proof element `A` to proof element `C` — prevents the prover from decoupling the left and right witness polynomials | Attacker can swap `l(τ)` and `r(τ)` without detection, breaking the binding between proof elements |
| `β` (beta)  | 7   | Binds proof element `B` to proof element `C` — ties the right witness polynomial into the same commitment as the quotient | Same as `α`: attacker can separate `B` from `C`, breaking soundness |
| `γ` (gamma) | 11  | Denominator for **public-input** CRS elements — separates the public-input commitment `V` from the private-input part of `C` | Public and private input commitments collapse; attacker can forge proofs by manipulating the public-input split |
| `δ` (delta) | 13  | Denominator for **private-input** CRS elements — ensures the prover cannot tamper with the private-input commitment in `C` without `δ`'s knowledge | Attacker can fabricate the private-input part of `C`, forging proofs without a valid witness |

Note the dev values in the table are deterministic and printed in the source — fine for learning, useless for production. They come from Installment 1's dense-engine printouts: there the 5-constraint `SumOfProducts` sits on the points `{0, 1, 2, 3, 4}`, so `τ = 3` or `τ = 4` would make `T(τ) = 0` and collapse the quotient column of the SRS to zero — the ceremony degenerates. Any value outside the constraint points works; 6 is simply small and printable. In production the same five roles are filled by large random field elements (and, on the FFT engine used throughout this installment, the constraint points are roots of unity instead of `{0, …, n−1}` — but the rule is the same: `τ` must not land on the domain).

> **The CRS vs. the SRS.** The SRS is the *power table* (`τ^i·G1`, `τ^i·G2`) — it lets the prover evaluate arbitrary polynomials at `τ`. The CRS *fixed points* are the *anchor points* (`α·G1`, `β·G2`, `γ·G2`, `δ·G2`) — they encode the mixed scalars that tie the proof to the specific circuit. In a production trusted setup, the SRS is universal (can be reused for many circuits), while the CRS fixed points are circuit-specific because they depend on `α`, `β`, `γ`, `δ`.

### The ceremony in our repository

The trusted-setup ceremony lives in the standalone [`clis/trusted-setup`](https://github.com/cardano-foundation/bls/blob/main/clis/trusted-setup/) crate (the `trusted_setup` library plus the `trusted-setup` CLI). Proof generation, verification, and verifying-key export live in the separate `groth16` CLI (`clis/groth16`). This split is deliberate: the ceremony is a one-time, circuit-lifecycle operation, while proving/verifying is what happens at runtime. The crate exposes the ceremony core as a reusable library with the modules `r1cs`, `qap`, `engine`, `lagrange`, `ceremony`, `phase2`, `ptau`, `circom_adapter`, `prover`, and `cmd`; the `groth16-prover` library re-exports the proof-system modules (`r1cs`, `qap`, `engine`, `ceremony`, `phase2`, `ptau`, `circom_adapter`, `prover`) so downstream crates need only one dependency.

#### `ceremony-dev` — the single-party dev ceremony

```bash
cd clis/trusted-setup
cargo build --release   # binary: ./target/release/trusted-setup

./target/release/trusted-setup ceremony-dev \
  --circuit ../../circom/SumOfProducts/sum_of_products.r1cs \
  --proving-key /tmp/circuit.pk \
  --verifying-key /tmp/circuit.vk
```

A single-party ceremony: it draws the five scalars from fresh local randomness (so two runs produce different keys), evaluates the QAP polynomials at `τ`, embeds everything in curve points, and writes a `FullProvingKey` (group elements only — no scalars survive serialization). It is fast (~0.1 s on the toy circuit) and insecure — one machine held all five scalars — which is exactly what tests and CI need for cheap roundtrips through the real key format. (For bit-for-bit reproducible printouts, Installment 1's `print_*` binaries use the fixed scalars from the table above instead.)

Two flags matter when we move to production-sized circuits:

- `--sparse` — use the sparse constraint representation (Implementation 6). Avoids dense matrix allocation for large circuits (e.g. Blake2b-224, Ed25519).
- `--h-scalar` — use h-query scalar compression (Implementation 7). Stores a single scalar `delta_inv * T(tau)` instead of the full `h_query` G1 vector, cutting proving-key size and eliminating the h MSM.

```bash
./target/release/trusted-setup ceremony-dev \
  --circuit ../../circom/SumOfProducts/sum_of_products.r1cs \
  --proving-key /tmp/circuit.pk \
  --verifying-key /tmp/circuit.vk \
  --sparse \
  --h-scalar
```

### E2E: production-shaped Groth16 (the sprint's end state)

This is the full pipeline on a real `.r1cs`/`.wtns` (the 5-constraint `SumOfProducts` from Installment 1), using the Impl-7-shaped defaults (FFT/sparse/on-the-fly QAP, Pippenger, no scalars in the key):

```bash
TS=clis/trusted-setup/target/release/trusted-setup
G=clis/groth16/target/release/groth16
CIR=circom/SumOfProducts/sum_of_products.r1cs
WIT=circom/SumOfProducts/witness.wtns

# 1. One-time dev ceremony (group elements only, no scalars stored)
$TS ceremony-dev --circuit $CIR --proving-key /tmp/sop.pk --verifying-key /tmp/sop.vk

# 2. Prove (on-the-fly QAP + Pippenger by default)
$G prove --circuit $CIR --witness $WIT --proving-key /tmp/sop.pk --out /tmp/sop.proof

# 3. Verify (one pairing check)
$G verify --proof /tmp/sop.proof --public /tmp/sop.pub --verifying-key /tmp/sop.vk
# -> Verification result: VALID
```

Observed (release binaries, this machine): `14 wires / 5 constraints`, proving key `9.8K` (uncompressed), verifying key `2.0K`, proof `192 B`, public input `48 B`, verify `VALID`. (The `ceremony-dev` scalars are dev-only; production uses `phase2` below.)

### `phase2` — the production MPC ceremony

The production ceremony is a **multi-party Phase-2 ceremony** that reuses a publicly verified Phase-1 SRS (e.g. the **Perpetual Powers of Tau**). Each participant contributes randomness locally; the coordinator is just a passive file host. The workflow is split into four subcommands:

| Subcommand | Purpose |
|------------|---------|
| `new` | Create initial accumulator from `.ptau` SRS + `.r1cs` |
| `contribute` | Add your randomness contribution |
| `verify` | Check all contributions are valid |
| `finalize` | Convert accumulator to `.pk` / `.vk` |

**Serious-ceremony checklist (minimum):** independent participants; verifiable transcript (`phase2 verify`); a final beacon/randomness source; published hashes of contributions; a circuit-specific Phase 2 bound to the audited `.r1cs`; the proving key contains group elements only (no scalars). The `groth16-prover`/`trusted-setup` code enforces the no-scalars-in-PK invariant.

The full workflow, and the story it tells: the coordinator never sees randomness, only files shuffling between hands:

```mermaid
flowchart LR
    P["Phase 1 SRS<br/>Perpetual Powers of Tau"] --> N["phase2 new<br/>accumulator 0000 zkey"]
    N --> A["Alice contributes<br/>0001 zkey"]
    A --> B["Bob contributes<br/>0002 zkey"]
    B --> MORE["more contributors"]
    MORE --> V["phase2 verify<br/>anyone can check"]
    V --> FIN["phase2 finalize<br/>circuit pk and circuit vk"]
```

You need a Phase-1 `.ptau` to start from. A real ceremony downloads a Perpetual Powers of Tau transcript; for trying the workflow locally, this repository ships a small test SRS at `clis/trusted-setup/test_data/pot4_final.ptau` (2⁴ powers — enough for the toy circuits in this repo), which is what the commands below use. Run from the repository root:

```bash
TS=clis/trusted-setup/target/release/trusted-setup
CIR=circom/SumOfProducts/sum_of_products.r1cs
SRS=clis/trusted-setup/test_data/pot4_final.ptau   # test-only Phase-1 SRS

# 1. Initialize from the universal SRS
$TS phase2 new --circuit $CIR --srs $SRS --zkey /tmp/circuit_0000.zkey

# 2. Participants contribute sequentially (each independently, in turn)
$TS phase2 contribute --zkey-in /tmp/circuit_0000.zkey \
  --zkey-out /tmp/circuit_0001.zkey --name "Alice"

$TS phase2 contribute --zkey-in /tmp/circuit_0001.zkey \
  --zkey-out /tmp/circuit_final.zkey --name "Bob"

# 3. Verify the accumulator (anyone can check)
$TS phase2 verify --zkey /tmp/circuit_final.zkey
# -> Accumulator is valid. All 2 contribution(s) passed verification.

# 4. Finalize to .pk / .vk
$TS phase2 finalize --zkey /tmp/circuit_final.zkey \
  --proving-key /tmp/circuit.pk --verifying-key /tmp/circuit.vk
```

Observed on this machine: `new` reports `Loaded SRS: power 4 (max 31 G1 points, 16 G2 points)` and `Variables: 14 (public: 2), Constraints: 8` — the FFT engine pads the 5 constraints to a domain of 8. The finalized `circuit.pk` is the same `FullProvingKey` format the dev ceremony produced, so the loop closes: `groth16 prove` + `groth16 verify` against it return `VALID`.

**Why this is secure.** The power table `τⁱ·G1`, `τⁱ·G2` is a Phase-1 (universal) artifact produced by a public ceremony such as PPoT, where `τ` cannot be reconstructed as long as one contributor was honest. Phase 2 then *locks* that universal SRS to a specific circuit's QAP. The scalars never exist in one place at one time: `new` seeds the accumulator under fresh local randomness, each `contribute` multiplies the circuit-specific `δ` by the participant's own fresh random scalar and attaches a Schnorr-like *ratio proof* that the update was performed correctly, and `verify` re-checks every ratio proof in the chain without learning any secret. The final `δ` is the product of all contributions — unknowable as long as at least one participant honestly destroyed their scalar — which is exactly the 1-of-N guarantee from [The ceremony intuition](#the-ceremony-intuition-1-of-n-trust).

The `.pk` / `.vk` files produced by `ceremony-dev` or `phase2 finalize` are consumed by the `groth16` CLI (`prove` / `verify` / `export-vk`) and by the on-chain Aiken verifiers; both key formats are auto-detected on load (`FullProvingKey` uses the fast MSM prover path; the deprecated legacy `ProvingKey`, from the old `ceremony` command, falls back to the scalar-based prover path).

> **The legacy `ceremony` command is deprecated.** It produces a `ProvingKey` that contains scalar toxic waste — unsuitable for production. Use `ceremony-dev` for dev/testing and `phase2` for production.

---

## Nova vs Groth16 — the folding trick, up close

The table at the end of this section is the one-minute summary. Before you get there, here is the *why* behind each row — because Nova is not a tweak on Groth16, it is a genuinely different way to package the same math. The clearest way to see it is to take one real computation and prove it twice: once with the Groth16 sprint we just built, once with Nova.

### The same computation, two packages

Our concrete example is Cardano Ed25519 key ownership — "prove I know the private key behind this public key" — which needs ~1.97M constraints when written as one circuit. Both implementations in this repo prove the *same* ownership statement, and both end up touching the same ~1.97M constraints (`255 × 7,724 ≈ 1.97M`):

- **Package 1 — Groth16 (this sprint's Impl 7):** one monolithic circuit `cardano_ed25519_ownership`, proven all at once. This is the whole POV of Part One: make one big instance fast.
- **Package 2 — Nova (Impl 9, NIFS + Groth16 compression, in `nova-prover/`):** the same signature check split into **255 identical step circuits** of 7,724 constraints each (`cardano_ed25519_ownership_nova`), each wrapping one "limb" of the Ed25519 arithmetic and threading a running state. Steps are folded together, then the final folded instance is compressed with **one Groth16 proof** (one small, reusable trusted setup).

Same math, same total constraint count. The difference is the word **when** — when the constraints are processed, when the setup happens, and when the verifier pays.

### Diagram A — Groth16: one big circuit, one big blow-up

```mermaid
flowchart TB
    subgraph SETUP1["Step 1 Setup one MPC ceremony for this circuit"]
        A1["Monolithic circuit cardano ed25519 ownership<br/>about 1 point 97 million constraints and 1 point 94 million wires"]
        A2["Ceremony with toxic waste scalars<br/>produces proving and verifying keys"]
        A1 --> A2
    end

    subgraph PROVE1["Step 2 Prove Impl 7 pipeline"]
        P1["Witness satisfies all constraint rows"]
        P2["On the fly QAP plus sparse matrices"]
        P3["h scalar plus batched MSMs"]
        P4["Proof 192 bytes points A B C"]
        P1 --> P2 --> P3 --> P4
    end

    subgraph VERIFY1["Step 3 Verify"]
        V1["Public inputs plus one pairing check"]
    end

    SETUP1 --> PROVE1 --> VERIFY1
```

### Diagram B — Nova (Impl 9): fold, then one Groth16 compression

```mermaid
flowchart TB
    subgraph SETUP2["Step 1 Setup one time ceremony for compression circuit"]
        B1["Step circuit repeated 255 times<br/>7724 constraints each same total work"]
        B2["Compression circuit plus one time trusted setup<br/>small reusable per step shape"]
        B1 --> B2
    end

    subgraph FOLD2["Step 2 Fold NIFS no per step proof"]
        F0["Running relaxed instance U"]
        F1["For each step witness derive challenge r"]
        F2["Fold step into U two MSMs absorb cross term"]
        F3["After 255 folds one final instance U N"]
        F0 --> F1 --> F2 --> F3
    end

    subgraph VER2["Step 3 Compress plus verify"]
        C2["Groth16 proof of the final folded instance"]
        V2["Re derive fold challenges plus one pairing check"]
        C2 --> V2
    end

    SETUP2 --> FOLD2 --> VER2
```

### The trick: fold, don't re-prove

Here is the intuition. Suppose you must prove the computation `state_0 -> state_255` one step at a time.

- **The Groth16 way (diagram A):** the whole function becomes one giant circuit, and you prove it in one shot. Elegant, but setup, memory, and proving scale with the *entire* computation.
- **The naive step-wise way:** prove each step with its own Groth16 proof and chain them. That works, but degenerates into N proofs, N pairings, N ceremonies.
- **The Nova way (diagram B):** don't prove each step separately. Keep a **running instance** `U` (a running subtotal). Each new step is folded into `U` using a random Fiat–Shamir challenge `r`. Because `r` is unpredictable, a cheating step cannot hide inside the combined instance. At the end, compress **one** final instance with Groth16.

Why this is practical:

- **No verifier inside a circuit.** Folding is prover-side algebra on commitments (two MSMs per step), not recursive proof verification.
- **Relaxed R1CS absorbs cross-terms.** The folded instance uses `(A*Z)o(B*Z) = u*(C*Z) + E` (with slack `u` and error `E`) so step-to-step cross-terms are captured cleanly instead of breaking the equation.

### Nova with a trusted setup (Impl 9)

In this repo, Nova's trusted-setup variant is **Implementation 9**: fold the steps transparently (NIFS), then compress the final folded instance with **one Groth16 proof**.

- **Fold (transparent):** keep a running relaxed-R1CS instance and fold each step into it with a Fiat–Shamir challenge (`r`) and two Pedersen MSMs. No per-step proof, no verifier-in-circuit.
- **Compress (trusted setup):** build a small compression circuit (reusing the step circuit's matrices) that checks the final relaxed equation, then prove it with Groth16. This needs a **one-time ceremony for that compression circuit** (reusable per step shape) — the same toxic-waste trust model as Groth16, but much smaller than proving every step.
- **Verify:** re-derive fold challenges (O(1) per step) + **one pairing check** on the compression proof.

For the 255-step Ed25519 step shape (reference numbers): bundle ~312.9 KiB (O(step), final `Z`/`E` public), on-chain verification = 1 pairing + commitment/state checks, fold ~185 ms/step; the compression circuit is ~2× the step constraints.

This is the Nova path we cover here: it keeps the Groth16/pairing verifier shape, but pays setup once for a small compression circuit instead of once per step proof.

The trade-off ledger, stated as honestly as the sprint's:

- **You must linearize your computation.** Nova works on one *identical step shape* repeated N times, with a public state inflow and outflow (`n_pub_in == n_pub_out`). A Merkle path or an Ed25519 limb loop linearizes beautifully; an arbitrary R1CS circuit does not — you must restructure it into a state machine, and that is author work in circom, not an implementation decision.
- **Prover work is still there.** You still touch every constraint — folding is O(step) per step, so N folds are O(N·step) (comparable total work to a monolithic proof). The wins are structure and setup: O(step) memory instead of one huge circuit, per-step folding, and only a small compression-circuit ceremony.
- **Proofs are larger than Groth16.** For the 255×7724 reference shape the bundle is ~312.9 KiB (O(step), final `Z`/`E` public) vs Groth16's 192 B — the price of carrying the IVC/fold data.
- **Verification cost moves.** The verifier re-derives one challenge per fold and then runs **one pairing check** on the compression proof (plus commitment/state checks) — much cheaper than N step proofs, but not "free".

### E2E: Nova Impl 9 (NIFS + Groth16 compression)

This is the concrete review point: transparent NIFS folding, then a **Groth16-compressed** final proof (so: one small ceremony). Same 3-step `SumOfProducts` shape as above (`state_out = state_in + a*b`, `n_pub_in == n_pub_out`).

```bash
NOVA=clis/nova/target/release/nova
TS=clis/trusted-setup/target/release/trusted-setup

# compile the step circuit once (circom --prime bls12381 ... -> .r1cs/.wasm)
# prepare step_0000.wtns ... (inputs: state_in,a,b = 0,2,3 / 6,6,6 / 42,6,8)

# 1. Fold (transparent NIFS, no proving key) + emit the compression circuit
$NOVA fold --nifs \
  --circuit /tmp/nova-demo/sum_of_products_nova.r1cs \
  --steps /tmp/steps --out /tmp/bundle.ivc.json \
  --compression-r1cs /tmp/compression.r1cs

# 2. ONE-TIME trusted setup for the compression circuit (the Impl 9 trust point)
$TS ceremony-dev --sparse --circuit /tmp/compression.r1cs \
  --proving-key /tmp/compression.pk --verifying-key /tmp/compression.vk

# 3. Compress to one Groth16 proof
$NOVA compress \
  --circuit /tmp/nova-demo/sum_of_products_nova.r1cs \
  --steps /tmp/steps --proving-key /tmp/compression.pk \
  --out /tmp/compression.proof.json

# 4. Verify (one pairing + commitment/state checks)
$NOVA verify --ivc /tmp/bundle.ivc.json \
  --compression-proof /tmp/compression.proof.json \
  --compression-vk /tmp/compression.vk
# -> Verified 3 steps: compression proof OK, commitments OK, state chain OK
```

Observed (this machine): step circuit `5 wires / 1 constraint`; compression circuit `9 wires / 2 constraints / 8 public`; compression pk/vk `7.0K/1.6K` (dev, sparse); compression proof `1.8K` (json); NIFS bundle `875 B`; verify `compression proof OK, commitments OK, state chain OK`.

### At a glance

| Angle | Groth16 Impl 7 (this sprint) | Nova Impl 9 (NIFS + Groth16 compression) |
|-------|-------------------------------|------------------------------------------|
| **Trusted setup** | Per-circuit MPC ceremony — the toxic-waste dance | **One-time, compression circuit only** (reusable per step shape) |
| **Proof / bundle size** | 192 B (`A,B,C`) + public inputs, constant | Groth16 compression proof + NIFS bundle (O(step)); ~312 KiB bundle for 255×7724 |
| **On-chain verification** | One pairing check (~20% script CPU) | **1 pairing** + commitment/state checks |
| **Recursive composition** | Not native | **Native IVC** (NIFS fold) |
| **ZK** | No (public inputs visible) | No |
| **Soundness model** | KEA + ceremony trust | KEA + ceremony trust (smaller surface) |
| **Post-quantum** | No | No |

Which do you reach for? For a **one-shot statement** — "I own this key" and nothing more — Groth16 stays the right tool: smallest proof, one pairing. For a **step-by-step computation** that must keep a pairing verifier, Nova Impl 9 gives the IVC fold with a *single, small* ceremony.

The stacks share their foundation on purpose: `nova-prover` reuses the R1CS/QAP engine, ceremony, and circom adapter of `groth16-prover` / `trusted-setup` and adds the IVC layer on top — the same `.r1cs` computation can be packaged either way, and the choice is a workflow one, not a rewrite.

---

## E2E: zkVMs (OpenVM and Jolt) — the no-circuit alternative

The systems above all start from an R1CS/circuit. zkVMs flip that: you write a normal Rust program (a high-level language), run it inside a VM, and prove that execution. No hand-written circuit, no R1CS constraint authoring, no witness generator, no ceremony — the "circuit" is the VM itself.

The trade-off is visible in the numbers below: setup is simpler for developers, but proofs are larger and proving is heavier than Groth16 for the same statement.

> **Prereqs:** OpenVM examples need `cargo-openvm` (`cargo openvm --version`, v2.x) and the OpenVM toolchain; Jolt examples use the pinned Rust toolchain from each project (`rust-toolchain.toml`). See [`zkVM/README.md`](../zkVM/README.md) for setup.

> **What each command means (so the logs make sense):**
> - `cargo run` (host execution) — runs the guest logic as a normal program to sanity-check the answer. It does **not** produce a proof.
> - `cargo openvm build && cargo openvm keygen` — compiles the guest to the OpenVM target and generates proving/verifying keys for that compiled program.
> - `cargo openvm prove app ...` — executes the guest and produces an app proof.
> - `cargo openvm verify app` — verifies that proof against the app verifying key.
> - Jolt's single `cargo run --release` does the whole flow in one binary: preprocess, prove, verify, and (in our examples) check the expected output.

### The code: no circuit, just Rust

This is the main ergonomic win. The SumOfProducts statement is plain arithmetic — no R1CS, no witness generation, no trusted-setup artifacts.

**OpenVM** (`zkVM/openvm/sum-of-products/src/main.rs`) — read private bytes, compute, reveal the public output:

```rust
let bytes = openvm::io::read_vec(); // 8 x little-endian u64 factors (private input)
let mut f = [0u64; 8];
for (i, chunk) in bytes.chunks_exact(8).enumerate() {
    f[i] = u64::from_le_bytes(chunk.try_into().unwrap());
}
let out = f[0] * f[1] + f[2] * f[3] + f[4] * f[5] + f[6] * f[7];
let mut output = [0u8; 32];
output[..8].copy_from_slice(&out.to_le_bytes());
openvm::io::reveal_bytes32(output); // public output
```

**Jolt** (`zkVM/jolt/sum-of-products/guest/src/lib.rs`) — the whole guest is one annotated function; `UntrustedAdvice` keeps the factors private:

```rust
#[jolt::provable(heap_size = 32768, max_trace_length = 65536)]
fn sum_of_products(factors: jolt::UntrustedAdvice<[u64; 8]>) -> u64 {
    let f = *factors;
    f[0] * f[1] + f[2] * f[3] + f[4] * f[5] + f[6] * f[7]
}
```

Compare that with the Groth16 path for the same statement: write/compile a Circom circuit (`.circom` -> `.r1cs`/`.wasm`), generate a witness, run a ceremony to get `.pk`/`.vk`, then prove. The zkVM trades proof size/prover cost for this developer simplicity.

### 1) Same statement as Groth16: SumOfProducts

To compare apples to apples, both zkVMs prove the same statement as the tutorial circuit (`circom/SumOfProducts`): the prover knows secret factors `[1,2,3,4,5,6,7,8]` whose sum of products is `100`.

- **Private input:** the 8 factors.
- **Public output:** `100` (the value the verifier learns/checks).

#### OpenVM (RV32IM)

Project: [`zkVM/openvm/sum-of-products/`](../zkVM/openvm/sum-of-products). The guest reads 64 bytes (eight `u64` values, little-endian) and reveals the result as 32 bytes.

```bash
cd zkVM/openvm/sum-of-products

# 1. Host execution only (no proof) — quick sanity check
printf '{"input":["0101000000000000000200000000000000030000000000000004000000000000000500000000000000060000000000000007000000000000000800000000000000"]}' > /tmp/sop_openvm.json
cargo openvm run --input /tmp/sop_openvm.json
# out = 100

# 2. Build + keygen, then prove + verify
cargo openvm build && cargo openvm keygen
cargo openvm prove app --input /tmp/sop_openvm.json
cargo openvm verify app
```

OpenVM expects the input as JSON: `{"input":["01<hex>"]}`. The `01` prefix means "raw bytes" (the 64-byte little-endian encoding of `[1,2,3,4,5,6,7,8]`).

Measured on this machine: proof verifies (`Proof verified successfully!`), app proof **~524 KiB** (`536634` bytes).

#### Jolt (RV64IMAC, Dory/BN254)

Project: [`zkVM/jolt/sum-of-products/`](../zkVM/jolt/sum-of-products). The factors are passed as `jolt::UntrustedAdvice<[u64; 8]>` (private advice — not part of the public statement), and the function returns `100` as the public output.

```bash
cd zkVM/jolt/sum-of-products
cargo run --release    # preprocess + prove + verify + fixture check
```

Measured on this machine: preprocessing **~5.6 s**, prove **~6.0 s**, verify **~0.55 s**, proof **~63.8 KiB** (`/tmp/jolt-sop.proof`), output `out = 100 (fixture OK)`.

#### What the comparison shows

| | Groth16 (this tutorial) | OpenVM (SumOfProducts) | Jolt (SumOfProducts) |
|---|---:|---:|---:|
| Private / public | factors private, `out` public | factors in guest input, `out` revealed | factors = private advice, `out` = public output |
| Proof size | **192 B** (+ public inputs) | **~524 KiB** | **~63.8 KiB** |
| Setup / ceremony | circuit-specific trusted setup | program keys (`keygen`) | preprocessing (transparent) |
| Proving | ms-scale for this toy | app prove+verify succeeded on this machine | ~6 s prove on this machine |

The point is not that zkVMs are "worse" — it is that they buy a different thing: you wrote Rust instead of a circuit. For tiny statements, Groth16's proof size wins by orders of magnitude; for arbitrary programs, zkVMs win on developer effort.

### 2) Larger example: Cardano key ownership

Both in-tree zkVMs also prove the Cardano ownership statement — knowledge of a 96-byte master `XPrv` that derives the payment public key at `m/1852H/1815H/0H/0/0` (BIP32-Ed25519 / CIP-1852). Public output (both): `63658c2ec89f2fc978bd99c4ee00c6057d6a5b0baa29dc9d62beb4c5e511862c`.

#### OpenVM (RV32IM, STARK + Halo2/BN254 app proof)

Project: [`zkVM/openvm/cardano-key-ownership-strong/`](../zkVM/openvm/cardano-key-ownership-strong).

```bash
cd zkVM/openvm/cardano-key-ownership-strong
cargo run                              # host execution / fixture check (no proof)
cargo openvm build && cargo openvm keygen

# 96-byte master XPrv as raw bytes (01 prefix), passed as JSON:
echo '{"input":["01000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f"]}' > /tmp/strong_master.json
cargo openvm prove app --input /tmp/strong_master.json
cargo openvm verify app
```

Measured (README, AMD Ryzen 9 9950X3D): build ~26 s, prove **~20.8 min**, **~702 KiB** app proof, 3,255,938 instructions, output matches fixture.

#### Jolt (RV64IMAC, Dory/BN254)

Project: [`zkVM/jolt/cardano-key-ownership-strong/`](../zkVM/jolt/cardano-key-ownership-strong).

```bash
cd zkVM/jolt/cardano-key-ownership-strong
cargo run --release    # preprocess + prove + verify + fixture check
```

Measured (README, same host): preprocessing **~80 s**, prove **~267 s**, verify **~1.05 s**, proof **~88.9 KiB**, total **~4.5 min**, output matches fixture.

### 3) Aiken/UPLC inside a zkVM (both)

`zkVM/` also runs real Aiken-compiled `.flat` UPLC programs inside the guest (a `no_std` evaluator). This means the thing being proved is an actual on-chain program's execution — see [`zkVM/E2E_DEMO.md`](../zkVM/E2E_DEMO.md) and [`zkVM/e2e-examples/`](../zkVM/e2e-examples/).

```bash
# OpenVM (hello_hash UPLC) — host run only, prints the resulting hash
cd zkVM/openvm/hello-aiken
cargo run --bin uplc -- ../../hello-world/hello_hash.flat --data-bytes 48656c6c6f2c20776f726c6421
# UPLC output sha256 = 315f5bdb76d078c43b8ac0064e4a0164612b1fce77c869345bfc94c75894edd3

# Jolt (hello_hash UPLC) — full preprocess + prove + verify
cd zkVM/jolt/hello-aiken
cargo run --release --bin uplc -- ../../hello-world/hello_hash.flat --data-bytes 48656c6c6f2c20776f726c6421
# output (hex): 315f5bdb76d078c43b8ac0064e4a0164612b1fce77c869345bfc94c75894edd3
```

The Jolt command proves the UPLC evaluation (not just a host run): expect preprocessing/proving time on the order of minutes, and a proof written to `/tmp/jolt-uplc-hello-aiken.proof`.

Trade-off: no circuit/ceremony and you can prove arbitrary Rust/UPLC, but proofs are much larger than Groth16 and (today) there is no native Cardano verifier — a BN254→BLS12-381 wrap is needed for on-chain use (`zkVM/onchain/`).

---

## The landscape beyond Groth16 — where Nova fits

Everything so far lives in the *pairing family*: proofs measured in bytes, verification settled by one pairing check. The rest of the ZKP zoo trades parts of that foundation for other guarantees. Below, each major alternative's **essence** — the single idea it hangs on — then a comparison table with the systems we have built, and the axes that decide between them.

### PLONK

**Essence:** a *universal* circuit. One shared, updatable SRS is big enough for any circuit up to a size, and each individual circuit supplies only its wiring — custom gates plus a permutation argument proving the wires connect as described. The setup is still trusted, but you run it once, globally, instead of once per circuit.

### Bulletproofs / Bulletproofs++

**Essence:** *no setup and no pairings*. Proof size shrinks logarithmically through a recursive inner-product argument: the verifier walks a binary tree of commitment products instead of evaluating a pairing. Transparent, but the commitment generators are still discrete-log based, so it is not post-quantum.

### STARKs (FRI)

**Essence:** commit to the computation's *trace* with hashing rather than curves, then prove the committed polynomial is low-degree by many random spot-checks (the FRI protocol). Hash-based end to end, so transparent **and post-quantum** — at the price of proof size: the spot-check commitments are large.

### JOLT

**Essence:** a *lookup-based* zkVM. Rather than encoding a whole program as one circuit, JOLT commits to the execution *trace* and uses lookup arguments to certify that every accessed row really is in the instruction table. Adding instructions becomes cheap, the verifier stays fast, and being hash-committed it is transparent and post-quantum.

### VM approaches (RISC Zero, zkVMs)

**Essence:** *don't hand-write a circuit at all* — compile a program to a virtual-machine tape, prove the whole tape, and use recursive composition so one small proof stands for an entire run. Transparent and post-quantum, but proofs run into the hundreds of KB and the toolchain is heavy.

### Quantum-era folding (HyperNova, LatticeFold, Lova, …)

**Essence:** replace the discrete-log assumption (which Shor's algorithm destroys) with *module-lattice* hardness — the same family the post-quantum world standardized on. HyperNova / LatticeFold / Lova generalize folding to lattice commitments; this is the post-quantum direction for folding-style systems (out of scope for this installment).

### The comparison table

> **Reading the numbers.** Groth16/Nova rows are measured/documented in this repo (or stated refs). OpenVM/Jolt rows include the SumOfProducts numbers measured on this machine (same statement as the tutorial circuit) plus the larger key-ownership numbers from the zkVM READMEs (AMD Ryzen 9 9950X3D). Other rows are representative published ranges for a comparable (~1.97M-constraint) statement — orders of magnitude, not benchmarks.

| Approach | Trusted setup | Proof / artifact size | Verification (shape) | Prover cost (reported / measured) | ZK | Post-quantum | Cardano on-chain path |
|---|---|---:|---|---:|---|---|---|
| **Groth16 (Impl 7)** | MPC ceremony, per circuit | **192 B** + public inputs | **1 pairing** (constant) | SumOfProducts: ms-scale; key-ownership: ~1.7 min (1.97M-constraint, ref) | No | No | Native (Aiken Groth16) |
| **Nova Impl 9 (NIFS + Groth16 compression)** | **one-time, compression circuit only** | Groth16 proof + NIFS bundle (O(step); ~312 KiB / 255×7724) | **1 pairing** + commitment/state checks | ~185 ms/step fold (7.7K) + 1 Groth16 compress | No | No | Native pairing path |
| **OpenVM zkVM (RV32IM, STARK+Halo2/BN254)** | none (program keygen) | **~524 KiB** (SumOfProducts, this machine) / **~702 KiB** (key-ownership, ref) | `verify app` / STARK verify; no native Aiken verifier | SumOfProducts: app prove+verify OK (this machine); key-ownership: **~20.8 min** prove (3.26M instr, ref) | program-dependent (outputs revealed) | partial (STARK) / depends | needs BN254→BLS12-381 wrap |
| **Jolt zkVM (RV64IMAC, Dory/BN254)** | none (preprocessing) | **~63.8 KiB** (SumOfProducts, this machine) / **~88.9 KiB** (key-ownership, ref) | ~0.55 s verify (SumOfProducts, this machine) / ~1.05 s (key-ownership); no native Aiken verifier | SumOfProducts: 5.6 s preprocess + **6.0 s prove** (this machine); key-ownership: **267 s prove** (~4.5 min total, ref) | private advice supported (`UntrustedAdvice`) | No (BN254/Dory) | needs BN254→BLS12-381 wrap |
| **PLONK** | universal updatable SRS (once) | ~400–600 B | 1 pairing + MSM | (circuit-dependent) | Yes (variants) | No | pairing (if SRS-compatible) |
| **Bulletproofs++** | none | ~1–3 KiB | inner-product walk, no pairing | (circuit-dependent) | Yes | No | no pairing, but DL + size |
| **STARKs (FRI)** | none | ~45 KiB–1 MB | hash spot-checks, ~ms | fast prover | can be | **Yes** | no pairing; large proof |
| **zkVMs (RISC Zero class)** | none | ~70 KB–1 MB | recursive STARK verify, ~ms | (program-dependent) | program-dependent | **Yes** | no pairing; large proof |

Three axes decide between the rows. **Proof size and trust go together**: the pairing family (Groth16/PLONK) delivers sub-KB proofs and pays with a ceremony; transparent families trade size for no setup. **Post-quantum is a hard divide**: only hash/lattice lines (STARKs, some zkVMs, lattice-folding lines) survive Shor; Groth16/PLONK/Bulletproofs and the in-tree Pedersen-Nova/Jolt-BN254 do not. For Nova in this repo we focus on the trusted-setup variant (Impl 9): one small compression-circuit ceremony, one pairing check.

### Other ZKP projects in the Cardano ecosystem

This tutorial focuses on the engines in this repo, but there are other ZK efforts in Cardano worth knowing:

- **[zkFold](https://zkfold.io/)** — ZK rollup / smart-contract tooling (Symbolic, UPLC-to-circuit tooling) aimed at scaling and privacy on Cardano. ([IOG layer-2 panel](https://www.iog.io/news/layer-2-expansion-beyond-hydra), [Project Catalyst](https://projectcatalyst.io/funds/11/cardano-open-developers/zkfold-zero-knowledge-prover-backend))
- **[Midnight](https://midnight.network/)** (IOG) — a privacy-focused Cardano partner chain using zero-knowledge proofs for selective disclosure / programmable privacy. ([IOG announcement](https://www.iog.io/news/iog-announces-new-blockchain-to-protect-data-and-safeguard-technology-freedoms))
- **[Halo2-Plutus verifier](https://github.com/input-output-hk/plutus-halo2-verifier-gen)** (IOG) — open-source tooling to verify Halo2 proofs inside Plutus smart contracts (e.g. ZK-bridge use cases). ([IOG blog](https://www.iog.io/en/blog/posts/2025/08/26/unlocking-zero-knowledge-proofs-for-cardano-the-halo2-plutus-verifier))
- **[zeroj](https://github.com/bloxbean/zeroj)** (Java, bloxbean) — pure-Java Groth16 prover / trusted-setup / on-chain verifier toolkit for Cardano (BLS12-381).

---

## Farewell — and what's next

**Where this installment left us.** We took the installment-1 pipeline — dense monomial, long division, scalar-by-scalar proof assembly, fixed dev scalars — and climbed seven rungs to a production-grade prover. The same Poseidon proof that took ~26 s at the bottom runs in **624 ms** at the top, from a real Circom `.r1cs`/`.wtns` circuit, with matrix memory down **1,389×**; the h-commitment that was a multi-thousand-point MSM is a single scalar; and a ceremony once fixed to printable primes (`τ = 6`) is now understood as the system's heartbeat — the five scalars `τ, α, β, γ, δ` held secret and random by an MPC, because knowing `τ` is the ability to forge. We also reviewed Nova (trusted-setup Impl 9: fold steps, then one Groth16 compression) and compared Groth16, Nova, and zkVMs against the wider landscape.

> **Honesty caveat — what this installment left at the trailhead.** The **real multi-party ceremony** is explained and we ran the local `phase2` workflow, but the full production PPoT coordination (independent operators, public transcript/beacon, operational hardening) is not demonstrated end to end here.

### Installment 3 — practical use cases, end to end

Which brings us to the point of this whole exercise. The next installment stops optimizing the engine and starts *using* it. We will cover several interesting, practical applications where these methods act as the ZKP engine (and compare which engine fits which shape): **proving Cardano key ownership** on-chain (the ~1.97M-constraint `cardano_ed25519_ownership` circuit — a 192 B Groth16 proof / one pairing check, vs a folded Nova proof for the step-shaped variant), **selective disclosure** over credentials, and other real-world flows where you prove a fact without revealing the secret behind it. The “choose your package” question — Groth16 vs Nova vs zkVM — gets answered by the shape of the computation.

The code for all installments lives in the [cardano-foundation/bls](https://github.com/cardano-foundation/bls) repository.

Stay tuned for the next ZKP installment!

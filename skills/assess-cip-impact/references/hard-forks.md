# Hard forks: assembling the CIP set and assessing interactions

A hard fork is a set of CIPs that activate together, plus the effects they have on each other.
The interactions are where a hard-fork report earns its keep: two CIPs that each look
manageable can combine into a change that a decoder or a tool must handle in one go.

## 1. Gather candidate CIPs

Search the corpus for the era name (for example "Dijkstra"), in either capitalisation:

- `../../docs/sources/cips/`: each CIP that names the era. Read where the name appears.
- `../../docs/sources/cardano-ledger/` and `../../docs/sources/cardano-node-wiki/`: ledger
  and node docs that name the era, its CDDL, or the CIPs it carries.

Also include CIPs the user names, and the companion CIPs that candidates depend on.

## 2. Label inclusion

| Label | Evidence required |
|---|---|
| Committed | Ledger or node docs list the CIP, or its change, as part of the era |
| Targeted | The CIP names the era as its goal, typically in the acceptance criteria or implementation plan |
| Mentioned | The era appears in the text without a commitment (an example, a comparison, a future idea) |

Naming an era in acceptance criteria is a target, not a commitment. A Proposed CIP that
targets an era can still slip to a later one.

## 3. Confirm the list with the user

Show the candidate list, with CIP number, title, status, and inclusion label, before
analysing. The user may know the real scope better than the corpus, especially close to a hard
fork. Analyse the confirmed list; record any CIP the user added or removed, and why, in the
report's basis.

If the user cannot confirm, proceed with Committed and Targeted CIPs, list the Mentioned ones
separately as "may also be in scope", and say so in the headline.

## 4. Assess each CIP

Run Steps 2–5 of the skill for each CIP. Write one detailed report per CIP.

## 5. Analyse interactions

Look for these, and write them into `interactions.md`:

| Interaction | Question to ask | Example |
|---|---|---|
| Dependency | Does one CIP only make sense with another? | CIP-167 removes the validity flag from standalone transactions; CIP-176 places it at the end of in-block transactions. Decoders must handle both formats correctly together. |
| Shared surface | Do several CIPs change the same structure? | Two CIPs that both change the transaction or block encoding mean one decoder rewrite, not two. Plan them as one piece of work. |
| Conflict | Do two CIPs make incompatible assumptions? | Two CIPs that each claim the same field position or the same metadata label. |
| Compound impact | Does a role receive several changes at once? | A wallet that must handle a new encoding and a new Plutus version in the same release. Raise its overall effort, even if each change is small. |
| Ordering | Must something be done before something else? | A serializer upgrade before the indexer that depends on it. |

## 6. Roll up per role

For the index, combine the per-CIP ratings for each role: the worst rating wins, and the
effort grows with the number of changes. This is the table a business reader acts on:

| Role | Overall rating | Changes that apply | Main action |
|---|---|---|---|
| Wallets | 🔴 Breaking | CIP-167, CIP-176, … | Upgrade the serialization library; regression-test signing |

## 7. Timeline triggers

A hard fork has a shared timeline. Express it as triggers, not dates:

1. The ledger and node releases implementing the era are published.
2. The era activates on the public testnets.
3. The hard fork activates on mainnet, after its on-chain approval.
4. The following era removes any transitional format.

Give a date only where the corpus states a scheduled one, and name the source.

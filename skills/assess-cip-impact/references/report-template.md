# Report formats

Every report has the same layers, in this order. A business reader can stop after the
business view; an engineer reads on. Both see the same ratings.

1. **Headline**: one sentence on what changes and whether anyone has to act.
2. **Business view**: who must act, the rating, what they need to do, and by when. Any
   opportunity. No unexplained jargon.
3. **Technical view**: the exact change, findings per component with confidence and
   evidence, roles with no impact, transition rules.
4. **Timeline**: now, before activation, after activation.
5. **Basis and caveats**: CIP status, corpus snapshot, what the corpus could not tell.
6. **Next steps**: the skills that do the follow-up work.

## Writing the business view

- Lead with consequence: "wallets that do not update will fail to read transactions", not
  "the CDDL array arity changes".
- Define any technical term in a short clause the first time it appears: "CBOR (the binary
  format Cardano uses for transactions)", "hard fork (a scheduled protocol upgrade every node
  must adopt)".
- Say who decides and who pays attention: engineering, operations, customer support,
  communications. A change that customers notice needs a communication plan, not only code.
- Keep effort qualitative (small, moderate, large) and say what it depends on. Do not invent
  person-day estimates.

## Chat report (one CIP)

```markdown
## Impact of CIP-NNNN: <title>

**Headline:** <one sentence>

### Who needs to act

| Who | Rating | What to do | When |
|---|---|---|---|
| <role> | 🔴 Breaking | <plain action> | <trigger> |
| <role> | ⚪ No impact | <reason> | — |

**Opportunity:** <if any, or omit>

### Technical detail

**The change:** <before → after, exact>

**Transition rules:** <grace period, backward compatibility, removal>

| Component | Role | Rating | Confidence | Evidence |
|---|---|---|---|---|
| <source or group> | <role> | 🟠 | Evidenced | `<bundled path>` |
| <role without registry entry> | <role> | 🔴 | Inferred | <reasoning> |

**Not affected:** <roles and why>

### Timeline

- **Now:** …
- **Before activation:** …
- **After activation:** …

### Basis

CIP-NNNN is <status>; <what still has to happen>. Analysed against the CIPs corpus at commit
<short hash from registry/pins.yaml>. The corpus cannot tell <gaps>; check <where>.

**Next steps:** <skills>
```

For project mode, add a **Your project** section after "Who needs to act" with the findings
table from the project-scan reference, and put its headline first: the user asked about their
own code.

## File reports (several CIPs, hard forks, large scans)

Write into the folder the user approved, by default `cip-impact/<subject>/`:

```text
cip-impact/<subject>/
  README.md          headline, summary table, per-role roll-up, links, basis
  CIP-NNNN.md        one full chat-format report per CIP
  interactions.md    cross-CIP effects (hard forks only)
  project.md         project-mode findings (when run)
```

`README.md` stays short enough to read in a minute:

```markdown
# <Subject> impact report

**Headline:** <one sentence>

| CIP | What changes | Who is affected | Rating | Inclusion | When | Details |
|---|---|---|---|---|---|---|
| 167 | Standalone transactions lose the validity flag | SDKs, wallets, exchanges, indexers | 🔴 for decoders | Targeted | Dijkstra hard fork | [CIP-0167.md](CIP-0167.md) |

## By role

| Role | Overall rating | Changes | Main action |
|---|---|---|---|

## Your project

<one line with the worst rating and a link to project.md, when project mode ran>

See [interactions.md](interactions.md) for how these changes combine.

## Basis

<statuses, corpus commit, confirmed CIP list and any user changes, gaps>
```

## Worked example: CIP-167 in chat

The rows below show the shape and the reasoning. They are not findings; a real report gathers
its own evidence in Step 4.

> ## Impact of CIP-167: Remove isValid from transactions
>
> **Headline:** Software that reads or writes raw Cardano transactions must handle a new,
> shorter transaction format; nothing changes for on-chain scripts or for people using an
> up-to-date wallet.
>
> ### Who needs to act
>
> | Who | Rating | What to do | When |
> |---|---|---|---|
> | Wallet vendors, including hardware wallets | 🔴 Breaking | Update transaction reading and writing; test signing | Before the hard fork activates |
> | SDK and library maintainers | 🔴 Breaking for decoders, 🟠 for encoders | Read both formats; write only the new one | Before activation |
> | Exchanges and custodians with their own transaction handling | 🔴 Breaking (Inferred) | Check in-house decoders; upgrade libraries | Before activation |
> | Indexers and explorers | 🟠 Action required | Accept both formats; follow the in-block change in CIP-176 | Before activation |
> | dApp teams using an SDK | 🟠 Action required | Upgrade the SDK when it supports the new era | Before activation |
> | Validator authors | ⚪ No impact | The script context does not change | — |
> | End users | ⚪ No impact | An updated wallet handles it | — |
>
> **Opportunity:** smaller transactions on the wire, and one less field that relays could
> tamper with.
>
> ### Technical detail
>
> **The change:** standalone transactions go from
> `[body, witness_set, bool, aux_data / nil]` to `[body, witness_set, aux_data / nil]`.
> Inside blocks, the flag moves to the end: `[body, witness_set, aux_data / nil, bool]`
> (CIP-176).
>
> **Transition rules:** during the adopting era, decoders accept the old four-element form
> only when the flag is `true`; encoders must always produce three elements. The legacy form
> is removed in the following era.
>
> **Not affected:** on-chain scripts, the transaction ID (the flag was never part of it), and
> ledger semantics.
>
> ### Basis
>
> CIP-167 is Proposed; its ledger and node acceptance criteria are open. It targets the
> Dijkstra hard fork. The corpus cannot tell which SDK releases already support the new
> format; check each library's release notes.

# Layers, roles, and where to look

Classify each CIP by the layer it changes, then use the matching section to list affected
and unaffected roles and to search the corpus. A CIP can change more than one layer; assess
each separately and combine the ratings per role (the worst rating wins).

Registry sources are listed in `../../registry/sources.yaml`. Their bundled docs sit under
`../../docs/sources/<slug>/`, where the slug is the source name in lowercase with runs of
other characters replaced by `-`. Read each source's `description` to decide which role it
plays; the `category` field is only a coarse hint.

Business roles have no registry entries. Rate them from the role and mark them *Inferred*.

## Contents

1. Wire format (transaction, block, and certificate encoding)
2. Ledger rules (validation, fees, deposits, collateral)
3. Plutus (script context, language version, builtins, cost model)
4. Wallet and dApp API
5. Metadata and off-chain conventions
6. Network and consensus protocol
7. Governance
8. Addresses, keys, and derivation

---

## 1. Wire format

**Signals in the CIP:** CDDL changes, "serialization", "encoding", new or removed fields in
`transaction`, `transaction_body`, `block`, certificates, or witness sets.

**Affected roles**

| Role | Why | Typical rating |
|---|---|---|
| SDK and serialization libraries | They encode and decode the changed structure | 🔴 for decoders that assume the old shape; 🟠 if a transition window accepts both |
| Wallets, including hardware wallets | They decode transactions to show users and encode them to sign | 🔴 / 🟠 |
| Chain followers and node clients | They decode blocks and mempool transactions | 🔴 / 🟠 |
| Indexers and query APIs | They store and serve decoded data; schemas may change | 🟠 |
| Block explorers | They display the changed structure | 🟠 |
| Exchanges and custodians (business) | Many run their own decoding and signing pipelines | 🔴 / 🟠, *Inferred* |
| Transaction inspection and debugging tools | They decode raw CBOR (the binary encoding Cardano uses) | 🟠 |

**Usually unaffected:** validator authors and on-chain code (the script context is a
separate structure; check the CIP to confirm), end users who rely on an up-to-date wallet.

**Search terms:** the changed CDDL rule names, the field names in both spellings
(`is_valid`, `isValid`), `cbor`, `deserialize`, `decode`, `fromCbor`, `serialize`, the era
names involved.

**Watch for:** transition rules. A change whose decoders accept the old format for an era is
🟠 for encoders until the legacy format is removed, and 🔴 only for decoders that cannot
read the new format.

## 2. Ledger rules

**Signals:** new or changed validation rules, fee formula, deposits, minimum UTxO value,
collateral, reference inputs, new transaction fields with semantic meaning.

| Role | Why | Typical rating |
|---|---|---|
| Transaction builders in SDKs | Fee estimation, balancing, minimum UTxO logic | 🔴 / 🟠 |
| Wallets | Same logic for user transactions | 🔴 / 🟠 |
| Emulators, devnets, test frameworks | They reimplement or wrap ledger rules | 🟠 |
| dApps with hard-coded fee or deposit values | Hand-rolled cost logic goes stale | 🔴 when values are hard-coded |
| Businesses paying fees at volume (business) | Cost per transaction can change | 🟢 / 🟠, *Inferred* |

**Usually unaffected:** read-only consumers that never build transactions.

**Search terms:** the rule or parameter names, `minFee`, `min_fee`, `coinsPerUTxOByte`,
`collateral`, `deposit`, `protocolParameters`.

## 3. Plutus

**Signals:** script context fields, a new Plutus language version, new builtins, cost-model
changes, script size or budget limits.

| Role | Why | Typical rating |
|---|---|---|
| On-chain language compilers | They target the language version and expose builtins | 🟠, 🟢 for new builtins |
| Validator authors and auditors | Context shape and available builtins change what code can do | ⚪ for existing scripts on old versions; 🟢 / 🟠 for new work |
| Script evaluators in SDKs | Budget estimation depends on cost models | 🟠 |
| Blueprint and code-generation tools | Types derived from the context or blueprint | 🟠 |

**Usually unaffected:** already-deployed scripts keep their language version and semantics;
say so explicitly, since it is the first question script owners ask.

**Search terms:** `ScriptContext`, `ScriptInfo`, `TxInfo`, the builtin names, `PlutusV`,
`plutus_version`, `cost model`, `ex_units`, `budget`.

## 4. Wallet and dApp API

**Signals:** the CIP-30 family of browser wallet APIs, new extensions, signing formats.

| Role | Why | Typical rating |
|---|---|---|
| Wallets | They implement the API | 🟠 / 🟢 |
| Wallet connector libraries | They wrap the API for dApps | 🟠 |
| dApp frontends | They call the API | 🟢 for new extensions; 🔴 for removed or changed methods |
| End users (business) | Need a wallet version that supports the extension | ⚪ / 🟠, *Inferred* |

**Search terms:** `window.cardano`, `enable(`, `getExtensions`, `signTx`, `signData`, the
extension's CIP number.

## 5. Metadata and off-chain conventions

**Signals:** metadata labels, token-naming conventions, registration formats, off-chain
registries. These are usually opt-in.

| Role | Why | Typical rating |
|---|---|---|
| Issuers of tokens or registrations | They decide whether to adopt it | 🟢 |
| Indexers, explorers, marketplaces | They parse and display the new data | 🟢, 🟠 if it supersedes an older convention they rely on |
| Wallets | Display and signing support | 🟢 |

**Usually unaffected:** anyone who does not opt in. A convention CIP rarely breaks anything;
say so plainly.

**Search terms:** the metadata label number, the CIP number, the field names.

## 6. Network and consensus protocol

**Signals:** mini-protocols, node-to-node and node-to-client messages, block header fields,
consensus or chain-selection rules.

| Role | Why | Typical rating |
|---|---|---|
| Node implementations | They speak the protocol | 🔴 |
| Node clients and chain followers | They speak node-to-client protocols or decode headers | 🔴 / 🟠 |
| Snapshot and certification tools | Header and chain-structure changes affect them | 🟠 |
| Stake pool operators (business) | Must upgrade the node before activation | 🔴, *Inferred* |

**Search terms:** the mini-protocol names, `chainSync`, `localTxSubmission`,
`localStateQuery`, `header`, the era name.

## 7. Governance

**Signals:** CIP-1694 changes, governance action types, voting rules, protocol parameter
groups, certificates for representatives (DReps) or the constitutional committee.

| Role | Why | Typical rating |
|---|---|---|
| Governance tools and wallets with governance support | New actions, certificates, or rules | 🟠 / 🔴 |
| SDK certificate and vote builders | New or changed certificate types | 🟠 |
| DReps, stake pool operators, committee members (business) | New duties or procedures | 🟠, *Inferred* |
| Indexers and explorers | New action and vote types to index | 🟠 |

**Search terms:** the action or certificate names, `vote`, `proposal`, `drep`,
`committee`, the parameter names.

## 8. Addresses, keys, and derivation

**Signals:** address formats, Bech32 prefixes, key derivation paths, credential types.

| Role | Why | Typical rating |
|---|---|---|
| Wallets, including hardware wallets | Derivation and address display | 🔴 / 🟠 |
| Address libraries in SDKs | Parsing and validation | 🔴 / 🟠 |
| Exchanges and custodians (business) | Deposit-address validation and key management | 🔴 / 🟠, *Inferred* |
| Explorers and indexers | Address parsing and display | 🟠 |

**Search terms:** the Bech32 prefix, `1852'`, `derivation`, `bech32`, `credential`, the header
byte values.

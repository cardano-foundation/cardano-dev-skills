# DRep dashboard reads

Status: planned, except the delegation history
(`GET /account/{stakeKey}/delegation-history`, D178), which the backend serves
under db-sync. A registered DRep's dashboard (`/dashboard`, tabs Overview,
Governance, Discussions, Activity Report, History Log) already calls these
routes, but only once `GET /system/features` stops listing their feature as
unavailable. Until then each block says the data is not available yet, or shows
the part GovTool can already read. A backend that implements a route and drops
its `NO_ROUTE` entry in `govtool-backend/src/system/capabilities.ts` switches
the block on with no frontend change.

Unlike the other feature gates these fail closed: the dashboard calls a route
only when the feature set has loaded and does not list the feature, so an
older backend never sees a 404 from them.

The routes follow the legacy surface: paths relative to `VITE_BASE_URL`, the
DRep id as `/drep/info/{drepId}` accepts it (the frontend sends the credential
hash in hex), lovelace as decimal strings, 1-based `page` with `pageSize` and a
`total`, and errors in the legacy body. The frontend reads them through the
instance without the 500 redirect, so a failure stays in its panel.

The chain-data contract already has each source:
`DRepsApi.listDelegators`, `DRepsApi.listUpdateHistory`,
`AccountsApi.listDelegationHistory` and `GovAction.depositReturnAddress` in
`govtool/govtool-data-providers/src/chain-data`.

## GET /drep/{drepId}/delegators?page=1&pageSize=12&sort=votingPower

Feature `drep.delegatorList`. Largest delegators first.

```json
{
  "elements": [
    {
      "stakeAddress": "stake1u…",
      "votingPower": "485230000000",
      "delegatedAt": { "epoch": 512, "time": "2026-03-15T10:12:00Z" }
    }
  ],
  "page": 1,
  "pageSize": 12,
  "total": 156
}
```

`delegatedAt` may be null where the source does not date the delegation.
The Delegators table pages through it; the Delegation Distribution bar reads
page 1 with `pageSize=10` and divides by the DRep's voting power; the
representation card shows `total` as the delegator count.

## GET /drep/{drepId}/history?page=1&pageSize=100&sort=desc

Feature `drep.registrationHistory`. Every registration, re-registration,
update and retirement certificate, plus the status changes the ledger makes at
an epoch boundary (inactive when the DRep expires, active again after a vote).

```json
{
  "elements": [
    {
      "kind": "retired",
      "status": "retired",
      "at": { "epoch": 593, "time": "2026-09-12T09:08:00Z" },
      "txHash": "8f31c6e2…",
      "anchor": { "url": "https://…", "hash": "…" }
    }
  ],
  "page": 1,
  "pageSize": 100,
  "total": 18
}
```

- `kind`: `registered`, `reregistered`, `updated`, `retired`, `statusChanged`.
- `status`: the DRep's status after the event, `active`, `inactive` or `retired`.
- `txHash`: null for `statusChanged`, which has no certificate.
- `anchor`: the metadata anchor as of the event, or null.
- `at.time`: null where the provider does not date the event. The History Log
  then shows the epoch, and sorts by epoch before time.

The History Log reads one page of 100 and filters, sorts and pages it in the
browser. Without the route it shows one Registered row, linked to the
registration certificate, and says the full history is not available yet. The
row is placed by the registration's epoch and dated by its certificate where the
provider dates it (see the `/drep/list` fields below); with neither known, the
log is empty.

## GET /account/{stakeAddress}/delegation-history?page=1&pageSize=100

Feature `account.delegationHistory` (D178), served under db-sync; Koios,
Blockfrost and the fixture declare it unavailable. The wallet's
governance delegation certificates, newest first. The newest row is the latest
certificate, not necessarily the delegation that stands: deregistering the
stake key or the DRep retiring ends it without one. The current delegation is
`GET /ada-holder/get-current-delegation/{stakeKey}`.

```json
{
  "elements": [
    {
      "target": { "type": "drep", "dRepId": "drep1…" },
      "at": { "epoch": 520, "time": "2026-04-22T08:00:00Z" },
      "txHash": "…"
    }
  ],
  "page": 1,
  "pageSize": 100,
  "total": 3
}
```

`target.type` is `drep`, `abstain` or `noConfidence`; `dRepId` is null for the
last two, and `at.time` is null where the provider does not date the event.
The stake address is the hex the ada-holder routes take. Pages count from 1
(`page=0` answers 400), and an account with more than 1,000 certificates
answers 422; D178 has the details. Without the route, My Delegations shows the
current delegation only.

My Delegations labels a row Current, and shows today's voting power on it,
only when the row is the certificate behind the current delegation: the row
with that delegation's `txHash`, or, when it has none, the newest row if it
targets the same DRep or option. Otherwise no row is Current. A row whose DRep
is the connected DRep reads Yourself; rows carry CIP-129 ids and the wallet's
id is a hex key hash, so the two are compared by credential hash.

## GET /drep/{drepId}/voting-power-history

Feature `drep.votingPowerHistory`. One point per epoch, oldest first; the
Activity Report draws the last points as Delegation Growth.

```json
[
  { "epoch": 513, "votingPower": "3100000000000", "delegators": 1790 }
]
```

`delegators` may be null.

## deposit_return_address on GET /governance-actions

My Submitted Proposals lists the actions whose deposit returns to the
connected wallet: the reward address in `proposal_procedure` is the only
proposer identity on chain. Add `deposit_return_address` (bech32 `stake1…`, or
null) to each row of `GET /governance-actions`. While no row carries the key,
the tab says submitted proposals are not available yet.

## registrationDate, registrationTxHash and registrationEpoch on GET /drep/list

Each `/drep/list` row's `latestRegistrationDate` and `latestTxHash` come from
the DRep's newest registration or update certificate, so a profile update moves
them. The frontend counts from the registration itself: participation "since
registration" (D34), the Registered date on the directory card, the profile and
the dashboard, a retired DRep's tenure, and the History Log's fallback row.
It reads `registrationDate` (ISO time, or null where the provider does not
date it) and `registrationTxHash` from the row, through `registrationDateOf` in
`govtool/frontend/src/utils/drepDashboard.ts`. A backend that does not send
`registrationDate` yet leaves every one of those undated, shown as "—" or left
out, and the History Log without its fallback row: `latestRegistrationDate` is
never read as the registration, since the newest certificate may be an update.
A null `registrationDate` stays undated too. An empty `registrationTxHash` (the
fixture has no hashes) falls back to `/drep/info`'s `dRepRegisterTxHash`.

Participation counts from the registration's epoch (`registeredEpochOf`): the
row's `registrationEpoch`, from the same certificate and never null where the
backend sends it (a certificate with no time still has its epoch), else the
`registrationDate` placed by epoch, and never `latestRegistrationDate`. With
neither, the dashboard shows the rate as unknown rather than counting every
action since epoch 0, and the Activity tab says the registration date is
unknown.

The Activity tab's epoch table rates each epoch by the actions open in it that
the DRep had voted on by the end of that epoch (`epochActivity`); its Votes
Cast column counts the votes cast in the epoch. A vote is placed in the epoch
`/drep/getVotes` gives it, and that route serves only the DRep's latest vote on
each action, so a changed vote counts from the epoch of the change and the
epochs before it read that action as not voted. A vote from before the DRep's
current registration does not count, since retiring cancelled it (D160), and
neither does one with no epoch (`epochNo` 0, from a provider that does not date
votes): with only those, the table shows its empty state.

## Read today, without a backend change

- Votes: `GET /drep/getVotes/{drepId}`, every vote with its action.
- Outcomes, participation and actions per epoch: every action, from two reads
  of `GET /governance-actions` merged by id. Unfiltered it answers concluded
  actions only (dropped ones included, which no status filter returns), so
  `filters=live` adds the open ones. Each is read in pages of 100 until a short
  page, at most 30 pages.
- Discussions: the forum backend. A comment made as a DRep carries the DRep's
  key hash, so the dashboard lists the forum threads with the DRep's comments
  (`GET /api/comments?filters[drep_id][$eq]=…`) and the threads that comment's
  author posted. A DRep that never commented as a DRep has no threads there.

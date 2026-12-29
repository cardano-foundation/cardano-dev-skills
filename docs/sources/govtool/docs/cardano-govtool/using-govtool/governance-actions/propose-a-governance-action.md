---
description: Create and Submit a Proposal for Governance Action
---

# Propose a Governance Action

To be able to submit a proposal for Governance Action, you will need to connect your wallet to GovTool in order to verify your identity.&#x20;

Proposals are created in the **Proposed Governance Actions** tab of the Governance Actions page, where they can be discussed and refined before being submitted on-chain.

The following Governance Action types can be created there: Info Action, Treasury requests, Updates to the Constitution, Motion of No Confidence, Committee updates, and Hard Fork. Protocol Parameter Change proposals can't be created there: use the "Create Governance Action" button on the Live Voting or Outcomes tab, which submits any type of Governance Action on-chain without a discussion first. Its last step, before you sign, shows until when the action will be open for voting.

Please follow the step by step guideline

1. Navigate to [https://gov.tools/](https://gov.tools/)
2. Connect your wallet.

<figure><img src="/img/gitbook/image%20%286%29.webp" alt=""><figcaption></figcaption></figure>

3. In the top menu, open "Governance Actions" and choose the "Proposed Governance Actions" tab (or click "Propose" on the dashboard's "Propose a Governance Action" card).

<figure><img src="/img/gitbook/image%20%281%29%20%281%29.webp" alt=""><figcaption></figcaption></figure>

4. The tab's header says what proposing still needs. Click "Sign a transaction" to verify yourself: your wallet asks you to sign a message (nothing is submitted on-chain and there is no fee). See [Verification for Budget Proposals, Proposals, and discussions](../verification-for-budget-proposals-proposals-and-discussions.md).

<figure><img src="/img/gitbook/image%20%282%29%20%281%29.webp" alt=""><figcaption></figcaption></figure>

5. The first time, click "Create a display name" and choose one.
6. Click "Propose a Governance Action", which is enabled once you have done both.

<figure><img src="/img/gitbook/proposal%201.webp" alt=""><figcaption></figcaption></figure>

7. If you have saved drafts, choose one or click "Create new Proposal"; otherwise click "Continue".

<figure><img src="/img/gitbook/image%20%284%29%20%281%29.webp" alt=""><figcaption></figcaption></figure>

8. Please ensure that you fill in all the required fields. It is important to complete every mandatory section to proceed successfully. Field limits: Title 80 characters; Abstract 2,500 characters; Motivation and Rationale 12,000 characters each. References are optional.

<figure><img src="/img/gitbook/image%20%285%29%20%281%29.webp" alt=""><figcaption></figcaption></figure>

9. Once you have filled in all the required fields, please click "Continue" to proceed to the next step.

<figure><img src="/img/gitbook/image%20%286%29%20%281%29.webp" alt=""><figcaption></figcaption></figure>

10. Then click on "Submit". You can also click "Save Draft" to continue later.

<figure><img src="/img/gitbook/image%20%288%29.webp" alt=""><figcaption></figcaption></figure>

11. Optionally, before submitting the proposal as a Governance Action, you can add a poll as a temperature check. To do this, click on "Add Poll".

<figure><img src="/img/gitbook/image%20%287%29.webp" alt=""><figcaption></figcaption></figure>

12. When you are ready, click "Submit as Governance Action". You will be asked to store the metadata file yourself ([Storing Information offline](../storing-information-offline.md)), and to sign the transaction that pays the refundable Governance Action deposit.

Once on chain, a Governance Action is open for voting for the rest of the epoch it was submitted in and the next `govActionLifetime` epochs (a protocol parameter: 6 epochs, about 30 days, on mainnet as of writing). If it is not ratified by then, it expires and the deposit is returned.

# Treasury Withdrawal

### A withdrawal of a positive amount of Lovelace from the treasury to one or more reward addresses.

This action will have:

* One or more receiving (reward) addresses
* A positive number of Lovelace for each address

In GovTool you enter the amount in ada, with at most 6 decimals (1 ada is 1,000,000 Lovelace). GovTool converts it to Lovelace for the transaction, and the review step shows it with ₳.

:::note
The thresholds on this page are the example values from CIP-1694. The thresholds that actually apply are protocol parameters that can be changed by governance; GovTool reads them from the current epoch parameters and shows the applicable threshold on each Governance Action's detail page.
:::

To pass, this Action requires:

<table><thead><tr><th width="278">Constitutional Committee</th><th width="218">DReps</th><th>SPOs</th></tr></thead><tbody><tr><td>Pass</td><td>67%</td><td>Don't vote</td></tr></tbody></table>

These values could be changed via a new Government Action. To see the current values at any time, you can view [https://cardanoscan.io/protocolparams](https://cardanoscan.io/protocolparams).

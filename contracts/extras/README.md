# extras/ — unsupported, not for production

This folder is **not** part of the supported SHIB-on-Ethereum-mainnet system. Nothing in
here is compiled, tested or deployed by the default Foundry profiles.

## `BlockhashRandomnessProvider.sol`

A weaker randomness source that derives a word from a future `blockhash` (optionally plus
an operator commit-reveal secret). It exists only as a reference for someone who wants to
experiment on a chain **without Chainlink VRF**, such as Shibarium. See
[docs/SHIBARIUM-NOTES.md](../../docs/SHIBARIUM-NOTES.md).

Known weaknesses (also documented in the contract):

* Block producers can influence or withhold blocks.
* In commit-reveal mode the operator can refuse to reveal and force a retry (a free re-roll).
* If nobody fulfills within 256 blocks the blockhash is gone and the request must be retried.
* On Arbitrum-style chains `blockhash` is not a real L2 hash — never use this there.

The official system uses `ChainlinkVRFV25Provider` (Ethereum mainnet and Sepolia) or
`MockRandomnessProvider` (local anvil only). The lotto still talks to randomness through
`IRandomnessProvider`, so a fork could wire this (or any other) provider in, but that is
unaudited, unsupported and **not recommended for any prize of real value**.

To compile and run the bundled extras tests (from `contracts/`):

```bash
FOUNDRY_PROFILE=extras forge test
```

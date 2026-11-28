# Vendored Chainlink files (MIT)

Copied verbatim from `@chainlink/contracts@1.4.0` (`src/v0.8/...`). Each file carries
its own `SPDX-License-Identifier: MIT` header.

* `vrf/dev/libraries/VRFV2PlusClient.sol` and `vrf/dev/interfaces/*` are used by
  `src/randomness/ChainlinkVRFV25Provider.sol`.
* Everything else exists only so the tests can run against Chainlink's own
  `VRFCoordinatorV2_5Mock`.

Vendoring avoids pulling the full `@chainlink/contracts` npm package (which has a
GitHub-hosted transitive dependency) just for a few files.

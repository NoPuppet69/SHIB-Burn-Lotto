// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @notice Chainlink Automation-compatible interface (same signatures as
/// AutomationCompatibleInterface). Any keeper (Chainlink Automation, Gelato, a cron
/// script) can call these. All actions are also exposed as permissionless functions.
interface IAutomationCompatible {
    function checkUpkeep(bytes calldata checkData) external view returns (bool upkeepNeeded, bytes memory performData);

    function performUpkeep(bytes calldata performData) external;
}

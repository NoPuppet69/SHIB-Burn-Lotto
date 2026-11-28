import type { Address } from "viem";

/**
 * Deployed contracts per chain id. After running script/Deploy.s.sol copy the printed
 * addresses here. Only chains listed here (with a non-zero lotto address) appear in the
 * network picker.
 *
 * Supported: Ethereum mainnet (original SHIB), Sepolia (MockSHIB), local anvil.
 */
export type Deployment = {
  lotto: Address;
  /** Block the lotto was deployed in (speeds up event queries) */
  deployBlock: bigint;
  /** Optional: override token symbol shown in the UI */
  tokenSymbolOverride?: string;
  /** Optional: max block range per eth_getLogs call for this chain's RPC */
  logRange?: bigint;
};

export const ZERO = "0x0000000000000000000000000000000000000000" as const;

export const deployments: Record<number, Deployment> = {
  // Ethereum mainnet — original SHIB
  1: { lotto: ZERO, deployBlock: 0n },
  // Sepolia — MockSHIB
  11155111: { lotto: ZERO, deployBlock: 0n },
  // Local anvil (CONFIG=local). Address is the 3rd contract from a fresh anvil deployer.
  31337: { lotto: "0x9fE46736679d2D9a65F0992F2272dE9f3c7fa6e0", deployBlock: 0n },
};

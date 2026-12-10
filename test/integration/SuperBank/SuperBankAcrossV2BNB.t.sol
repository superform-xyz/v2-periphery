// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { SuperBankAcrossV2ForkBase } from "./SuperBankAcrossV2ForkBase.sol";

/// @title SuperBankAcrossV2BNB
/// @notice Rehearses the BNB Chain (56) SuperBank root proposals for the redeployed Across V2 hooks:
///         USDC(BNB, 18 decimals) -> USDC(Base) through SuperBank once the 7-day timelock has elapsed.
/// @dev Trees: script/superbank-roots/generated/prod/56/hook_0x2c695b12….json / hook_0xf7a24bde….json (10 leaves:
///      USDC/UP in; BNB USDC/UP, Base USDC/WETH/cbBTC out).
/// Run: forge test --match-contract SuperBankAcrossV2BNB -vvv
contract SuperBankAcrossV2BNB is SuperBankAcrossV2ForkBase {
    function _config() internal view override returns (ChainConfig memory) {
        return ChainConfig({
            chainId: 56,
            rpcUrl: vm.envString("BSC_RPC_URL"),
            spokePool: 0x4e8E101924eDE233C13e2D8622DC8aED2872d505,
            inputToken: 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d, // USDC (18 decimals)
            outputToken: BASE_USDC,
            destinationChainId: 8453,
            across: HookCase({
                name: "AcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0x2c695b12d029f687e84bd9dA237F23Be44e10093,
                root: 0x2878895803e2f37378e82103ba138a99876bc01a8ec3933d1e68f2b7a79b88a9,
                totalLeaves: 10,
                leafIndex: 8
            }),
            approveAndAcross: HookCase({
                name: "ApproveAndAcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0xF7A24BDE0D0b63f4dDD3f7a59258e9b422CF5CF6,
                root: 0x909a1fc7d944b8d5ce8b7351039a086599ff29127df6928fc112085dd58252e1,
                totalLeaves: 10,
                leafIndex: 6
            })
        });
    }
}

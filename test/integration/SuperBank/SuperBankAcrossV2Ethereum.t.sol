// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { SuperBankAcrossV2ForkBase } from "./SuperBankAcrossV2ForkBase.sol";

/// @title SuperBankAcrossV2Ethereum
/// @notice Rehearses the Ethereum (1) SuperBank root proposals for the redeployed Across V2 hooks:
///         USDC(Ethereum) -> USDC(Base) through SuperBank once the 7-day timelock has elapsed.
/// @dev Trees: script/superbank-roots/generated/prod/1/hook_0x357d4080….json / hook_0x38c1fa40….json (1188 leaves).
/// Run: forge test --match-contract SuperBankAcrossV2Ethereum -vvv
contract SuperBankAcrossV2Ethereum is SuperBankAcrossV2ForkBase {
    function _config() internal view override returns (ChainConfig memory) {
        return ChainConfig({
            chainId: 1,
            rpcUrl: vm.envString("ETHEREUM_RPC_URL"),
            spokePool: 0x5c7BCd6E7De5423a257D81B442095A1a6ced35C5,
            inputToken: 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48, // USDC
            outputToken: BASE_USDC,
            destinationChainId: 8453,
            across: HookCase({
                name: "AcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0x357D4080fd4b18018caaec65eE2b9a4eacaE4C88,
                root: 0xaed92648036e2064220b3caa7e04799413c4eabf46d00b2385fb73af9381fb71,
                totalLeaves: 1188,
                leafIndex: 194
            }),
            approveAndAcross: HookCase({
                name: "ApproveAndAcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0x38C1fA40015FCBb8AFF48CfA72551075c3c80038,
                root: 0x7b9757011b68c76c43eaef588eb6b10fa7fc26b235c7f4e0efac7bde9cb196ff,
                totalLeaves: 1188,
                leafIndex: 440
            })
        });
    }
}

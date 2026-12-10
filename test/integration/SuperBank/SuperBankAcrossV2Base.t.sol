// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { SuperBankAcrossV2ForkBase } from "./SuperBankAcrossV2ForkBase.sol";

/// @title SuperBankAcrossV2Base
/// @notice Rehearses the Base (8453) SuperBank root proposals for the redeployed Across V2 hooks.
/// @dev The Base trees only list Base token addresses as outputs (same policy as the live V1 roots), so the
///      usable cross-chain routes are tokens that share an address on the destination. The test route is
///      WETH (0x4200…0006) on Base -> WETH (0x4200…0006) on Optimism.
///      Trees: script/superbank-roots/generated/prod/8453/hook_0x02b9cdad….json / hook_0x3afb1353….json (169
/// leaves).
/// Run: forge test --match-contract SuperBankAcrossV2Base -vvv
contract SuperBankAcrossV2Base is SuperBankAcrossV2ForkBase {
    function _config() internal view override returns (ChainConfig memory) {
        return ChainConfig({
            chainId: 8453,
            rpcUrl: vm.envString("BASE_RPC_URL"),
            spokePool: 0x09aea4b2242abC8bb4BB78D537A67a245A7bEC64,
            inputToken: 0x4200000000000000000000000000000000000006, // WETH
            outputToken: 0x4200000000000000000000000000000000000006, // WETH on Optimism (same address)
            destinationChainId: 10,
            across: HookCase({
                name: "AcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0x02b9cdAd0618A24F24673dE45Ac26bec46cB6660,
                root: 0xcfe22ac8b20fe5b57c738a250875b7c448cd3ed613e6942b6bb59c47597a40db,
                totalLeaves: 169,
                leafIndex: 4
            }),
            approveAndAcross: HookCase({
                name: "ApproveAndAcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0x3afB1353c614eeC79bd6457518Fc7b07A5759F78,
                root: 0xe5ebaded03edd7bd85cb70c13b638200b9c44bd8d3416435c306e3b310e9e8fe,
                totalLeaves: 169,
                leafIndex: 81
            })
        });
    }
}

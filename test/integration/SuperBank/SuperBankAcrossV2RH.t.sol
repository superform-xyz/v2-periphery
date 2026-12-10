// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { SuperBankAcrossV2ForkBase } from "./SuperBankAcrossV2ForkBase.sol";

/// @title SuperBankAcrossV2RH
/// @notice Rehearses the Robinhood chain (4663) SuperBank root proposals for the redeployed Across V2 hooks:
///         USDC(RH) -> USDC(Base) through SuperBank once the 7-day timelock has elapsed.
/// @dev Trees: script/superbank-roots/generated/prod/4663/hook_0x60bdacb1….json / hook_0x0fafa746….json (10 leaves,
///      same token policy as the live V1 RH roots: USDC/USDG in; RH USDC/USDG, Base USDC/WETH/cbBTC out).
/// Run: forge test --match-contract SuperBankAcrossV2RH -vvv
contract SuperBankAcrossV2RH is SuperBankAcrossV2ForkBase {
    function _config() internal view override returns (ChainConfig memory) {
        return ChainConfig({
            chainId: 4663,
            rpcUrl: vm.envOr("RH_RPC_URL", string("https://rpc.mainnet.chain.robinhood.com")),
            spokePool: 0xD29C85F15DF544bA632C9E25829fd29d767d7978,
            inputToken: 0x3884564BA51B349e7661c7e28Ad947DEE327FeDF, // native USDC
            outputToken: BASE_USDC,
            destinationChainId: 8453,
            across: HookCase({
                name: "AcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0x60bdaCb1336805C698299240269ce1243b523Ddb,
                root: 0x662da28cb345da6590dc521d0aafdb91e98781656de0be0b096db378a9474369,
                totalLeaves: 10,
                leafIndex: 1
            }),
            approveAndAcross: HookCase({
                name: "ApproveAndAcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0x0FAFA7460881C154c14D029154462DC05BaF9099,
                root: 0x0a8ce4d1649afe7620ec36e1d389e3e28c7bdc8dbf02d59d6e660e0596415681,
                totalLeaves: 10,
                leafIndex: 3
            })
        });
    }
}

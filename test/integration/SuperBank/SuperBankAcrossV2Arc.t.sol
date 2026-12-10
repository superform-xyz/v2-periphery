// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { SuperBankAcrossV2ForkBase } from "./SuperBankAcrossV2ForkBase.sol";
import { ArcNativeTransferPrecompile } from "../SuperVault/ArcDeployment.fork.t.sol";

/// @title SuperBankAcrossV2Arc
/// @notice Rehearses the Arc (5042) SuperBank root proposals for the redeployed Across V2 hooks:
///         USDC(Arc, 6 decimals) -> USDC(Base) through SuperBank once the 7-day timelock has elapsed.
/// @dev Trees: script/superbank-roots/generated/prod/5042/hook_0x2d6e9d7e….json / hook_0x59cfb64c….json (10 leaves:
///      USDC/UP in; Arc USDC/UP, Base USDC/WETH/cbBTC out).
///      Arc USDC is a 6-decimal view over the native balance, settled by node precompiles that hold only the
///      0xef marker on chain. As in ArcDeployment.fork.t.sol, the fork gets stand-ins for those precompiles and
///      USDC is funded through vm.deal (1 USDC unit = 1e12 native wei).
/// Run: forge test --match-contract SuperBankAcrossV2Arc -vvv
contract SuperBankAcrossV2Arc is SuperBankAcrossV2ForkBase {
    address constant ARC_NATIVE_TRANSFER_PRECOMPILE = 0x1800000000000000000000000000000000000000;
    address constant ARC_BLOCKLIST_PRECOMPILE = 0x1800000000000000000000000000000000000001;
    bytes constant NOT_BLOCKLISTED_STUB = hex"60206000f3"; // returns 32 zero bytes = not blocklisted
    uint256 constant NATIVE_PER_USDC_UNIT = 1e12;
    address constant ARC_USDC = 0x3600000000000000000000000000000000000000;

    function _config() internal view override returns (ChainConfig memory) {
        return ChainConfig({
            chainId: 5042,
            rpcUrl: vm.envOr("ARC_RPC_URL", string("https://rpc.mainnet.arc.io")),
            spokePool: 0x9b4A302A548c7e313c2b74C461db7b84d3074A84,
            inputToken: ARC_USDC,
            outputToken: BASE_USDC,
            destinationChainId: 8453,
            across: HookCase({
                name: "AcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0x2D6e9d7E91f68d7f2a8bbF232802852cB654d6f9,
                root: 0x7194d089141720456ebda796d259aee26e400be49204cf81dd2bd22193c850e1,
                totalLeaves: 10,
                leafIndex: 2
            }),
            approveAndAcross: HookCase({
                name: "ApproveAndAcrossSendFundsAndExecuteOnDstHookV2",
                hook: 0x59cfb64C9324799bbac6B99b0f9Cb11Ddc77ebCd,
                root: 0x54e5b79a1c82c91103388963890c83478da7cb31e23f6a817560c1b555d12a70,
                totalLeaves: 10,
                leafIndex: 1
            })
        });
    }

    function _afterFork() internal override {
        vm.etch(ARC_NATIVE_TRANSFER_PRECOMPILE, address(new ArcNativeTransferPrecompile()).code);
        vm.allowCheatcodes(ARC_NATIVE_TRANSFER_PRECOMPILE); // the stub settles balances via vm.deal
        vm.etch(ARC_BLOCKLIST_PRECOMPILE, NOT_BLOCKLISTED_STUB);
    }

    function _fund(address token, address to, uint256 value) internal override {
        if (token == ARC_USDC) {
            vm.deal(to, to.balance + value * NATIVE_PER_USDC_UNIT);
        } else {
            super._fund(token, to, value);
        }
    }
}

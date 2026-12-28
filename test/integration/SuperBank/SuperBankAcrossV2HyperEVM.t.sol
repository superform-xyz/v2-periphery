// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Test, Vm } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/interfaces/IERC20.sol";

import { SuperBank } from "../../../src/SuperBank.sol";
import { SuperGovernor } from "../../../src/SuperGovernor.sol";
import { IHookExecutionData } from "../../../src/interfaces/IHookExecutionData.sol";
import { AcrossV3Helper } from "@pigeon/across/AcrossV3Helper.sol";

interface IHookInspect {
    function inspect(bytes calldata data) external view returns (bytes memory);
}

/// @title SuperBankAcrossV2HyperEVM
/// @notice Rehearses the pending HyperEVM (999) SuperBank root proposals for the redeployed V2 Across hooks
///         and proves a USDC(HyperEVM) -> USDC(Base) bridge is executable once the 7-day timelock elapses.
/// @dev Roots/proofs come from script/superbank-roots/generated/prod/999/
///        hook_0xc8d27842e62465488581881a3ee1af7d695c7002.json (AcrossSendFundsAndExecuteOnDstHookV2, 10 leaves)
///        hook_0x0924ab16095a41ae9402cf2898cbe415cbc1ad97.json (ApproveAndAcross...V2, 10 leaves)
///      The redeployed hooks' inspect() returns 60 bytes (recipient, inputToken, outputToken) —
///      exclusiveRelayer is no longer leaf-pinned (v2-core #1058).
///
///      No storage hacks: the proposal is sent by the real GOVERNOR_ROLE holder and the hooks are
///      executed by the real BANK_MANAGER_ROLE holder, against the hooks as already registered on-chain.
///      If a root is already pending/active on the fork block, the test uses the on-chain value
///      (and asserts it equals the expected root) instead of re-proposing.
///
/// Run:
///   forge test --match-contract SuperBankAcrossV2HyperEVM -vvv
contract SuperBankAcrossV2HyperEVM is Test {
    // v2-periphery prod (same on all chains)
    address constant SUPER_BANK = 0x6fCc6a6A825FC14e6e56Fd14978FC6B97ACB5d15;
    address constant SUPER_GOVERNOR_ADDR = 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4;

    // Real role holders (script/utils/ConfigBase.sol)
    address constant GOVERNOR = 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC;
    address constant BANK_MANAGER = 0xBe3B40a05BA6120B73F94c5018Bc90E49A6275E7;

    // v2-core prod hooks (script/output/prod/999/HyperEVM-latest.json)
    address constant ACROSS_HOOK_V2 = 0xC8D27842e62465488581881a3Ee1aF7d695C7002;
    address constant APPROVE_AND_ACROSS_HOOK_V2 = 0x0924Ab16095A41ae9402cf2898CbE415CBc1aD97;

    // Roots being proposed
    bytes32 constant ACROSS_V2_ROOT = 0xd9bc79d8edea24b08e238791992b339ba736b99cc39cb300a17e2e88f8b422cd;
    bytes32 constant APPROVE_AND_ACROSS_V2_ROOT = 0x834899cca8cd5222c328c21c9ac8b08daa2337816e39cb5e99b4bf723972e50e;

    // Tokens
    address constant USDC = 0xb88339CB7199b77E23DB6E890353E22632Ba630f; // HyperEVM USDC
    address constant BASE_USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address constant ETH_USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48; // NOT in the trees

    // Across V3 SpokePools
    address constant HYPEREVM_SPOKE_POOL = 0x35E63eA3eb0fb7A3bc543C71FB66412e1F6B0E04;
    address constant BASE_SPOKE_POOL = 0x09aea4b2242abC8bb4BB78D537A67a245A7bEC64;

    uint256 constant HYPEREVM_CHAIN_ID = 999;
    uint256 constant BASE_CHAIN_ID = 8453;

    SuperBank superBank;
    SuperGovernor superGovernor;

    function setUp() public {
        vm.createSelectFork(vm.envString("HYPEREVM_RPC_URL"));

        superBank = SuperBank(payable(SUPER_BANK));
        superGovernor = SuperGovernor(SUPER_GOVERNOR_ADDR);

        // Preconditions that must already hold on the live chain
        assertTrue(superGovernor.hasRole(superGovernor.GOVERNOR_ROLE(), GOVERNOR), "GOVERNOR lost its role");
        assertTrue(superGovernor.hasRole(superGovernor.BANK_MANAGER_ROLE(), BANK_MANAGER), "BANK_MANAGER lost its role");
        assertTrue(superGovernor.isHookRegistered(ACROSS_HOOK_V2), "AcrossV2 hook not registered");
        assertTrue(superGovernor.isHookRegistered(APPROVE_AND_ACROSS_HOOK_V2), "ApproveAndAcrossV2 hook not registered");
    }

    // ═══════════════════════════════════════════════════════════════════
    //                  LEAF == LIVE HOOK inspect() OUTPUT
    // ═══════════════════════════════════════════════════════════════════

    /// @notice The leaf for USDC(999)->USDC(Base), computed from the DEPLOYED hooks' inspect(), matches the
    ///         generated tree and verifies against the proposed root.
    function test_leafFromLiveInspect_matchesGeneratedTree() public view {
        bytes memory data = _encodeAcrossHookData(USDC, BASE_USDC, 100e6, 99e6, address(0));

        bytes memory args = IHookInspect(ACROSS_HOOK_V2).inspect(data);
        assertEq(args, abi.encodePacked(SUPER_BANK, USDC, BASE_USDC), "AcrossV2 inspect() layout changed");
        assertEq(
            _leaf(ACROSS_HOOK_V2, args),
            0x3b1ea11ac1aab4feefdaf7fdd9973784bbb91b4434003cb79e9384601b10d885,
            "AcrossV2 leaf mismatch"
        );

        args = IHookInspect(APPROVE_AND_ACROSS_HOOK_V2).inspect(data);
        assertEq(args, abi.encodePacked(SUPER_BANK, USDC, BASE_USDC), "ApproveAndAcrossV2 inspect() layout changed");
        assertEq(
            _leaf(APPROVE_AND_ACROSS_HOOK_V2, args),
            0x03586d339911a02aee47c3ec81b3ba46049b8152bad654dc82783c87308cf089,
            "ApproveAndAcrossV2 leaf mismatch"
        );
    }

    // ═══════════════════════════════════════════════════════════════════
    //     PROPOSE (real governor) -> 7 DAYS -> EXECUTE -> BRIDGE USDC
    // ═══════════════════════════════════════════════════════════════════

    /// @notice ApproveAndAcross V2: the end-to-end production path (approval + deposit in one hook).
    function test_bridgeUSDCtoBase_approveAndAcrossV2_afterTimelock() public {
        _activateRoot(APPROVE_AND_ACROSS_HOOK_V2, APPROVE_AND_ACROSS_V2_ROOT);

        uint256 amount = 100e6;
        deal(USDC, SUPER_BANK, amount);

        vm.recordLogs();
        vm.prank(BANK_MANAGER);
        superBank.executeHooks(
            _single(
                APPROVE_AND_ACROSS_HOOK_V2,
                _encodeAcrossHookData(USDC, BASE_USDC, amount, amount * 99 / 100, address(0)),
                _approveAndAcrossV2UsdcToBaseProof()
            )
        );
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(IERC20(USDC).balanceOf(SUPER_BANK), 0, "USDC should have left SuperBank");
        assertEq(IERC20(USDC).allowance(SUPER_BANK, HYPEREVM_SPOKE_POOL), 0, "no dangling SpokePool allowance");

        _relayToBaseAndAssertUsdcArrived(logs, amount * 99 / 100);
    }

    /// @notice Standalone Across V2. SuperBank has no production way to approve the HyperEVM SpokePool
    ///         (ApproveERC20Hook has no root on 999), so the allowance is set by prank as TEST SETUP ONLY.
    ///         The root itself is valid; the hook is just not usable alone in production today.
    function test_bridgeUSDCtoBase_standaloneAcrossV2_afterTimelock() public {
        _activateRoot(ACROSS_HOOK_V2, ACROSS_V2_ROOT);

        uint256 amount = 100e6;
        deal(USDC, SUPER_BANK, amount);
        vm.prank(SUPER_BANK);
        IERC20(USDC).approve(HYPEREVM_SPOKE_POOL, amount);

        vm.recordLogs();
        vm.prank(BANK_MANAGER);
        superBank.executeHooks(
            _single(
                ACROSS_HOOK_V2,
                _encodeAcrossHookData(USDC, BASE_USDC, amount, amount * 99 / 100, address(0)),
                _acrossV2UsdcToBaseProof()
            )
        );
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(IERC20(USDC).balanceOf(SUPER_BANK), 0, "USDC should have left SuperBank");

        _relayToBaseAndAssertUsdcArrived(logs, amount * 99 / 100);
    }

    /// @notice exclusiveRelayer is a free runtime parameter on the redeployed hooks: a non-zero value
    ///         still resolves to the same leaf and executes.
    function test_bridgeUSDCtoBase_approveAndAcrossV2_nonZeroExclusiveRelayer() public {
        _activateRoot(APPROVE_AND_ACROSS_HOOK_V2, APPROVE_AND_ACROSS_V2_ROOT);

        uint256 amount = 100e6;
        deal(USDC, SUPER_BANK, amount);

        vm.prank(BANK_MANAGER);
        superBank.executeHooks(
            _single(
                APPROVE_AND_ACROSS_HOOK_V2,
                _encodeAcrossHookData(USDC, BASE_USDC, amount, amount * 99 / 100, makeAddr("EXCLUSIVE_RELAYER")),
                _approveAndAcrossV2UsdcToBaseProof()
            )
        );
        assertEq(IERC20(USDC).balanceOf(SUPER_BANK), 0, "USDC should have left SuperBank");
    }

    // ═══════════════════════════════════════════════════════════════════
    //                         NEGATIVE CASES
    // ═══════════════════════════════════════════════════════════════════

    /// @notice Before the timelock elapses the root is not active, so the same call must revert.
    function test_revert_beforeTimelock() public {
        if (superGovernor.getSuperBankHookMerkleRoot(APPROVE_AND_ACROSS_HOOK_V2) != bytes32(0)) return; // already live

        (bytes32 pending,) = superGovernor.getProposedSuperBankHookMerkleRoot(APPROVE_AND_ACROSS_HOOK_V2);
        if (pending == bytes32(0)) {
            vm.prank(GOVERNOR);
            superGovernor.proposeSuperBankHookMerkleRoot(APPROVE_AND_ACROSS_HOOK_V2, APPROVE_AND_ACROSS_V2_ROOT);
        }

        uint256 amount = 100e6;
        deal(USDC, SUPER_BANK, amount);

        IHookExecutionData.HookExecutionData memory exec = _single(
            APPROVE_AND_ACROSS_HOOK_V2,
            _encodeAcrossHookData(USDC, BASE_USDC, amount, amount * 99 / 100, address(0)),
            _approveAndAcrossV2UsdcToBaseProof()
        );

        vm.prank(BANK_MANAGER);
        vm.expectRevert(bytes4(keccak256("HOOK_VALIDATION_FAILED()")));
        superBank.executeHooks(exec);
        assertEq(IERC20(USDC).balanceOf(SUPER_BANK), amount, "funds must not move before the root is active");

        // and executing the update early must revert too
        vm.expectRevert(bytes4(keccak256("TIMELOCK_NOT_EXPIRED()")));
        superGovernor.executeSuperBankHookMerkleRootUpdate(APPROVE_AND_ACROSS_HOOK_V2);
    }

    /// @notice An output token outside the tree (Ethereum USDC) is rejected even with a valid proof for
    ///         another leaf.
    function test_revert_outputTokenNotInTree() public {
        _activateRoot(APPROVE_AND_ACROSS_HOOK_V2, APPROVE_AND_ACROSS_V2_ROOT);

        uint256 amount = 100e6;
        deal(USDC, SUPER_BANK, amount);

        IHookExecutionData.HookExecutionData memory exec = _single(
            APPROVE_AND_ACROSS_HOOK_V2,
            _encodeAcrossHookData(USDC, ETH_USDC, amount, amount * 99 / 100, address(0)),
            _approveAndAcrossV2UsdcToBaseProof()
        );

        vm.prank(BANK_MANAGER);
        vm.expectRevert(bytes4(keccak256("HOOK_VALIDATION_FAILED()")));
        superBank.executeHooks(exec);
        assertEq(IERC20(USDC).balanceOf(SUPER_BANK), amount, "funds must not move");
    }

    /// @notice A recipient other than SuperBank is rejected.
    function test_revert_recipientNotSuperBank() public {
        _activateRoot(APPROVE_AND_ACROSS_HOOK_V2, APPROVE_AND_ACROSS_V2_ROOT);

        uint256 amount = 100e6;
        deal(USDC, SUPER_BANK, amount);

        bytes memory data =
            _encodeAcrossHookDataFor(makeAddr("ATTACKER"), USDC, BASE_USDC, amount, amount * 99 / 100, address(0));
        IHookExecutionData.HookExecutionData memory exec =
            _single(APPROVE_AND_ACROSS_HOOK_V2, data, _approveAndAcrossV2UsdcToBaseProof());

        vm.prank(BANK_MANAGER);
        vm.expectRevert(bytes4(keccak256("HOOK_VALIDATION_FAILED()")));
        superBank.executeHooks(exec);
        assertEq(IERC20(USDC).balanceOf(SUPER_BANK), amount, "funds must not move");
    }

    // ═══════════════════════════════════════════════════════════════════
    //                              HELPERS
    // ═══════════════════════════════════════════════════════════════════

    /// @dev Mirrors production: real governor proposes (unless already pending/active on-chain),
    ///      7-day timelock, permissionless execute. Then warps back so Across quote timestamps and the
    ///      Pigeon relay line up with the fork block.
    function _activateRoot(address hook, bytes32 expectedRoot) internal {
        if (superGovernor.getSuperBankHookMerkleRoot(hook) == expectedRoot) {
            console2.log("root already ACTIVE on-chain for", hook);
            return;
        }

        uint256 savedTimestamp = block.timestamp;
        (bytes32 pending, uint256 effectiveTime) = superGovernor.getProposedSuperBankHookMerkleRoot(hook);

        if (pending == bytes32(0)) {
            console2.log("no pending proposal on-chain; proposing as GOVERNOR for", hook);
            vm.prank(GOVERNOR);
            superGovernor.proposeSuperBankHookMerkleRoot(hook, expectedRoot);
            (pending, effectiveTime) = superGovernor.getProposedSuperBankHookMerkleRoot(hook);
            assertEq(effectiveTime, block.timestamp + 7 days, "timelock is not 7 days");
        } else {
            console2.log("using proposal already PENDING on-chain for", hook);
        }
        assertEq(pending, expectedRoot, "pending root differs from the expected root");

        vm.warp(effectiveTime);
        vm.prank(makeAddr("ANYONE"));
        superGovernor.executeSuperBankHookMerkleRootUpdate(hook);
        vm.warp(savedTimestamp);

        assertEq(superGovernor.getSuperBankHookMerkleRoot(hook), expectedRoot, "root not active after execute");
    }

    function _relayToBaseAndAssertUsdcArrived(Vm.Log[] memory logs, uint256 expectedOut) internal {
        uint256 srcForkId = vm.activeFork();
        uint256 baseForkId = vm.createFork(vm.envString("BASE_RPC_URL"));
        vm.selectFork(baseForkId);
        uint256 usdcBefore = IERC20(BASE_USDC).balanceOf(SUPER_BANK);
        vm.selectFork(srcForkId);

        AcrossV3Helper acrossHelper = new AcrossV3Helper();
        vm.makePersistent(address(acrossHelper));
        address relayer = makeAddr("ACROSS_RELAYER");
        vm.makePersistent(relayer);

        acrossHelper.help(
            HYPEREVM_SPOKE_POOL,
            BASE_SPOKE_POOL,
            relayer,
            block.timestamp,
            baseForkId,
            BASE_CHAIN_ID,
            HYPEREVM_CHAIN_ID,
            logs
        );

        vm.selectFork(baseForkId);
        uint256 received = IERC20(BASE_USDC).balanceOf(SUPER_BANK) - usdcBefore;
        assertEq(received, expectedOut, "Base SuperBank should receive exactly outputAmount of USDC");
        console2.log("USDC arrived on Base SuperBank:", received);
    }

    function _encodeAcrossHookData(
        address inputToken,
        address outputToken,
        uint256 inputAmount,
        uint256 outputAmount,
        address exclusiveRelayer
    )
        internal
        pure
        returns (bytes memory)
    {
        return
            _encodeAcrossHookDataFor(SUPER_BANK, inputToken, outputToken, inputAmount, outputAmount, exclusiveRelayer);
    }

    /// @dev Across hook data layout (52-byte header + packed args), see v2-core
    ///      AcrossSendFundsAndExecuteOnDstHookV2.sol. Empty destinationMessage = plain transfer to recipient.
    function _encodeAcrossHookDataFor(
        address recipient,
        address inputToken,
        address outputToken,
        uint256 inputAmount,
        uint256 outputAmount,
        address exclusiveRelayer
    )
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(
            bytes32(0),
            bytes20(address(0)), // 52-byte strategy header
            uint256(0), // value
            recipient,
            inputToken,
            outputToken,
            inputAmount,
            outputAmount,
            BASE_CHAIN_ID, // destinationChainId
            exclusiveRelayer,
            uint32(10 minutes), // fillDeadlineOffset
            uint32(exclusiveRelayer == address(0) ? 0 : 60), // exclusivityPeriod
            false, // usePrevHookAmount
            bytes("") // destinationMessage
        );
    }

    function _leaf(address hook, bytes memory args) internal pure returns (bytes32) {
        return keccak256(bytes.concat(keccak256(abi.encode(hook, args))));
    }

    /// @dev hook_0xc8d27842...json leaf index 2: recipient=SuperBank, inputToken=USDC(999), outputToken=Base USDC
    function _acrossV2UsdcToBaseProof() internal pure returns (bytes32[] memory proof) {
        proof = new bytes32[](4);
        proof[0] = 0x651d03c7265344c6e1e7dd3c3363673e4c8a5a16a0120c6811096f660b761f3b;
        proof[1] = 0x084bf080e6a95ef85d7f1ac48511efacf6bcd95d3445c10639f1bee89f66d6d6;
        proof[2] = 0x1dab427b98aa58550c42cab586c1451ee02c0cf06a6c0f224f72ac03e2bd1235;
        proof[3] = 0x0ea27dc279404acec7ed44289966cd018c55e8ad5ba83f920866006cebc7fa9e;
    }

    /// @dev hook_0x0924ab16...json leaf index 0: recipient=SuperBank, inputToken=USDC(999), outputToken=Base USDC
    function _approveAndAcrossV2UsdcToBaseProof() internal pure returns (bytes32[] memory proof) {
        proof = new bytes32[](4);
        proof[0] = 0x0e5d327781537520488fc013ca8b546fa3926ddd3b1fb6ebd251ce97d76de823;
        proof[1] = 0x5f8787a5a1058e053d68d212094668b8b6df76d9c7da648d6788b0cfc7e15c66;
        proof[2] = 0x1625c9d0b1ae98d3ff9a75ea2b56cb14739c2aa8ce49e96781032ca3a27a9a48;
        proof[3] = 0xede47952ec09144235ab299b76ada45ec9b5317badecb61bbae8ac01af2c07da;
    }

    function _single(
        address hook,
        bytes memory data,
        bytes32[] memory proof
    )
        internal
        pure
        returns (IHookExecutionData.HookExecutionData memory)
    {
        address[] memory hooks = new address[](1);
        hooks[0] = hook;
        bytes[] memory dataArr = new bytes[](1);
        dataArr[0] = data;
        bytes32[][] memory proofs = new bytes32[][](1);
        proofs[0] = proof;

        return IHookExecutionData.HookExecutionData({
            hooks: hooks, data: dataArr, merkleProofs: proofs, expectedAssetsOrSharesOut: new uint256[](1)
        });
    }
}

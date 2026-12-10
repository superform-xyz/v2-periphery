// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { MerkleProof } from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";

import { SuperBank } from "../../../src/SuperBank.sol";
import { SuperGovernor } from "../../../src/SuperGovernor.sol";
import { IHookExecutionData } from "../../../src/interfaces/IHookExecutionData.sol";

interface IAcrossV2Hook {
    function inspect(bytes calldata data) external view returns (bytes memory);
    function SPOKE_POOL_V3() external view returns (address);
}

/// @title SuperBankAcrossV2ForkBase
/// @notice Shared fork rehearsal for the SuperBank root proposals of the redeployed Across V2 hooks
///         (v2-core #1058). Each chain suite proves that, once the 7-day timelock has elapsed, the
///         proposed root lets the real BANK_MANAGER bridge out of SuperBank through both hooks.
/// @dev Per chain, the suite:
///      - reads the generated tree (script/superbank-roots/generated/prod/{chainId}/hook_<address>.json)
///        and checks its root equals the root that was proposed on-chain, so the tests break if the
///        tree is regenerated without re-proposing;
///      - recomputes the route's leaf from the DEPLOYED hook's inspect() and verifies it against the
///        root with the proof from that file;
///      - proposes as the real GOVERNOR_ROLE holder (or reuses the pending/active on-chain root,
///        asserting it equals the expected one), warps past the timelock, executes permissionlessly,
///        then has the real BANK_MANAGER_ROLE holder call SuperBank.executeHooks;
///      - asserts the input amount moved from SuperBank into the hook's Across SpokePool.
///      No storage hacks on SuperGovernor/SuperBank. The Base-side fill is covered by the Pigeon relay
///      in SuperBankAcrossV2HyperEVM; these suites stop at the source-chain deposit.
abstract contract SuperBankAcrossV2ForkBase is Test {
    using stdJson for string;

    // v2-periphery prod (same on all chains)
    address internal constant SUPER_BANK = 0x6fCc6a6A825FC14e6e56Fd14978FC6B97ACB5d15;
    address internal constant SUPER_GOVERNOR_ADDR = 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4;

    // Real role holders (script/utils/ConfigBase.sol)
    address internal constant GOVERNOR = 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC;
    address internal constant BANK_MANAGER = 0xBe3B40a05BA6120B73F94c5018Bc90E49A6275E7;

    address internal constant BASE_USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;

    /// @dev One hook + the root proposed for it + the tree leaf used for the test route.
    struct HookCase {
        string name;
        address hook;
        bytes32 root;
        uint256 totalLeaves;
        uint256 leafIndex; // leaf for (SuperBank, inputToken, outputToken) in the generated tree
    }

    /// @dev Chain-specific setup provided by each suite.
    struct ChainConfig {
        uint256 chainId;
        string rpcUrl;
        address spokePool;
        address inputToken;
        address outputToken;
        uint256 destinationChainId;
        HookCase across; // AcrossSendFundsAndExecuteOnDstHookV2
        HookCase approveAndAcross; // ApproveAndAcrossSendFundsAndExecuteOnDstHookV2
    }

    SuperBank internal superBank;
    SuperGovernor internal superGovernor;
    ChainConfig internal cfg;
    uint256 internal amount;

    function _config() internal view virtual returns (ChainConfig memory);

    /// @dev Credits `amount` of `token` to `to` on top of its current balance. Override for tokens
    ///      `deal` cannot write (Arc's native-backed USDC).
    function _fund(address token, address to, uint256 value) internal virtual {
        deal(token, to, IERC20(token).balanceOf(to) + value);
    }

    /// @dev Hook for chain-specific fork preparation (e.g. etching Arc's node precompiles).
    function _afterFork() internal virtual { }

    function setUp() public virtual {
        cfg = _config();
        vm.createSelectFork(cfg.rpcUrl);
        assertEq(block.chainid, cfg.chainId, "wrong fork");
        _afterFork();

        superBank = SuperBank(payable(SUPER_BANK));
        superGovernor = SuperGovernor(SUPER_GOVERNOR_ADDR);
        amount = 100 * 10 ** IERC20Metadata(cfg.inputToken).decimals();

        // Preconditions that must already hold on the live chain
        assertTrue(superGovernor.hasRole(superGovernor.GOVERNOR_ROLE(), GOVERNOR), "GOVERNOR lost its role");
        assertTrue(superGovernor.hasRole(superGovernor.BANK_MANAGER_ROLE(), BANK_MANAGER), "BANK_MANAGER lost its role");
        _assertHookDeployed(cfg.across);
        _assertHookDeployed(cfg.approveAndAcross);
    }

    // ═══════════════════════════════════════════════════════════════════
    //            GENERATED TREE == PROPOSED ROOT, LEAF == LIVE inspect()
    // ═══════════════════════════════════════════════════════════════════

    function test_acrossV2_generatedTreeAndLiveLeafMatchProposedRoot() public view {
        _assertTreeAndLeaf(cfg.across);
    }

    function test_approveAndAcrossV2_generatedTreeAndLiveLeafMatchProposedRoot() public view {
        _assertTreeAndLeaf(cfg.approveAndAcross);
    }

    // ═══════════════════════════════════════════════════════════════════
    //     PROPOSE (real governor) -> 7 DAYS -> EXECUTE -> BRIDGE OUT
    // ═══════════════════════════════════════════════════════════════════

    /// @notice ApproveAndAcross V2: the end-to-end production path (approval + deposit in one hook).
    function test_approveAndAcrossV2_bridgesAfterTimelock() public {
        HookCase memory hc = cfg.approveAndAcross;
        _activateRoot(hc);
        _fund(cfg.inputToken, SUPER_BANK, amount);

        _executeAndAssertDeposited(hc, address(0));
        assertEq(IERC20(cfg.inputToken).allowance(SUPER_BANK, cfg.spokePool), 0, "no dangling SpokePool allowance");
    }

    /// @notice Standalone Across V2. The SpokePool allowance is set by prank as TEST SETUP ONLY: the root
    ///         under test is the Across hook's, the approval would come from a separate hook.
    function test_acrossV2_bridgesAfterTimelock() public {
        HookCase memory hc = cfg.across;
        _activateRoot(hc);
        _fund(cfg.inputToken, SUPER_BANK, amount);
        vm.prank(SUPER_BANK);
        IERC20(cfg.inputToken).approve(cfg.spokePool, amount);

        _executeAndAssertDeposited(hc, address(0));
    }

    /// @notice exclusiveRelayer is a free runtime parameter on the redeployed hooks (not in the leaf).
    function test_approveAndAcrossV2_nonZeroExclusiveRelayer() public {
        HookCase memory hc = cfg.approveAndAcross;
        _activateRoot(hc);
        _fund(cfg.inputToken, SUPER_BANK, amount);

        _executeAndAssertDeposited(hc, makeAddr("EXCLUSIVE_RELAYER"));
    }

    // ═══════════════════════════════════════════════════════════════════
    //                         NEGATIVE CASES
    // ═══════════════════════════════════════════════════════════════════

    /// @notice Before the timelock elapses the root is not active, so the same call must revert, and the
    ///         update cannot be executed early.
    function test_revert_beforeTimelock() public {
        HookCase memory hc = cfg.approveAndAcross;
        if (superGovernor.getSuperBankHookMerkleRoot(hc.hook) == hc.root) return; // already live

        (bytes32 pending,) = superGovernor.getProposedSuperBankHookMerkleRoot(hc.hook);
        if (pending == bytes32(0)) {
            vm.prank(GOVERNOR);
            superGovernor.proposeSuperBankHookMerkleRoot(hc.hook, hc.root);
        }
        _fund(cfg.inputToken, SUPER_BANK, amount);
        uint256 bankBefore = IERC20(cfg.inputToken).balanceOf(SUPER_BANK);

        IHookExecutionData.HookExecutionData memory exec =
            _single(hc.hook, _hookData(SUPER_BANK, cfg.outputToken, address(0)), _proof(hc));
        vm.prank(BANK_MANAGER);
        vm.expectRevert(bytes4(keccak256("HOOK_VALIDATION_FAILED()")));
        superBank.executeHooks(exec);
        assertEq(IERC20(cfg.inputToken).balanceOf(SUPER_BANK), bankBefore, "funds must not move");

        vm.expectRevert(bytes4(keccak256("TIMELOCK_NOT_EXPIRED()")));
        superGovernor.executeSuperBankHookMerkleRootUpdate(hc.hook);
    }

    /// @notice An output token outside the tree is rejected even with a valid proof for another leaf.
    function test_revert_outputTokenNotInTree() public {
        HookCase memory hc = cfg.approveAndAcross;
        _activateRoot(hc);
        _fund(cfg.inputToken, SUPER_BANK, amount);
        uint256 bankBefore = IERC20(cfg.inputToken).balanceOf(SUPER_BANK);

        IHookExecutionData.HookExecutionData memory exec =
            _single(hc.hook, _hookData(SUPER_BANK, makeAddr("NOT_IN_TREE_TOKEN"), address(0)), _proof(hc));
        vm.prank(BANK_MANAGER);
        vm.expectRevert(bytes4(keccak256("HOOK_VALIDATION_FAILED()")));
        superBank.executeHooks(exec);
        assertEq(IERC20(cfg.inputToken).balanceOf(SUPER_BANK), bankBefore, "funds must not move");
    }

    /// @notice A recipient other than SuperBank is rejected.
    function test_revert_recipientNotSuperBank() public {
        HookCase memory hc = cfg.approveAndAcross;
        _activateRoot(hc);
        _fund(cfg.inputToken, SUPER_BANK, amount);
        uint256 bankBefore = IERC20(cfg.inputToken).balanceOf(SUPER_BANK);

        IHookExecutionData.HookExecutionData memory exec =
            _single(hc.hook, _hookData(makeAddr("ATTACKER"), cfg.outputToken, address(0)), _proof(hc));
        vm.prank(BANK_MANAGER);
        vm.expectRevert(bytes4(keccak256("HOOK_VALIDATION_FAILED()")));
        superBank.executeHooks(exec);
        assertEq(IERC20(cfg.inputToken).balanceOf(SUPER_BANK), bankBefore, "funds must not move");
    }

    // ═══════════════════════════════════════════════════════════════════
    //                              HELPERS
    // ═══════════════════════════════════════════════════════════════════

    function _assertHookDeployed(HookCase memory hc) internal view {
        assertGt(hc.hook.code.length, 0, string.concat(hc.name, ": no code"));
        assertTrue(superGovernor.isHookRegistered(hc.hook), string.concat(hc.name, ": not registered"));
        assertEq(IAcrossV2Hook(hc.hook).SPOKE_POOL_V3(), cfg.spokePool, string.concat(hc.name, ": spoke pool"));
    }

    function _assertTreeAndLeaf(HookCase memory hc) internal view {
        string memory json = _treeJson(hc);
        assertEq(json.readBytes32(".root"), hc.root, string.concat(hc.name, ": generated root != proposed root"));
        assertEq(json.readUint(".total_leaves"), hc.totalLeaves, string.concat(hc.name, ": leaf count changed"));

        string memory leafPath = string.concat(".leaves[", vm.toString(hc.leafIndex), "]");
        assertEq(json.readAddress(string.concat(leafPath, ".args.recipient")), SUPER_BANK, "leaf recipient");
        assertEq(json.readAddress(string.concat(leafPath, ".args.inputToken")), cfg.inputToken, "leaf inputToken");
        assertEq(json.readAddress(string.concat(leafPath, ".args.outputToken")), cfg.outputToken, "leaf outputToken");

        bytes memory args = IAcrossV2Hook(hc.hook).inspect(_hookData(SUPER_BANK, cfg.outputToken, address(0)));
        assertEq(
            args,
            abi.encodePacked(SUPER_BANK, cfg.inputToken, cfg.outputToken),
            string.concat(hc.name, ": inspect() layout changed")
        );
        bytes32 leaf = _leaf(hc.hook, args);
        assertEq(json.readBytes32(string.concat(leafPath, ".leaf_hash")), leaf, string.concat(hc.name, ": leaf hash"));
        assertTrue(
            MerkleProof.verify(json.readBytes32Array(string.concat(leafPath, ".proof")), hc.root, leaf),
            string.concat(hc.name, ": proof does not verify against the proposed root")
        );
    }

    function _executeAndAssertDeposited(HookCase memory hc, address exclusiveRelayer) internal {
        IERC20 token = IERC20(cfg.inputToken);
        uint256 bankBefore = token.balanceOf(SUPER_BANK);
        uint256 poolBefore = token.balanceOf(cfg.spokePool);

        vm.prank(BANK_MANAGER);
        superBank.executeHooks(_single(hc.hook, _hookData(SUPER_BANK, cfg.outputToken, exclusiveRelayer), _proof(hc)));

        assertEq(bankBefore - token.balanceOf(SUPER_BANK), amount, "SuperBank should send exactly inputAmount");
        assertEq(token.balanceOf(cfg.spokePool) - poolBefore, amount, "SpokePool should receive exactly inputAmount");
        console2.log(hc.name, "deposited into Across SpokePool:", amount);
    }

    /// @dev Mirrors production: real governor proposes (unless already pending/active on-chain),
    ///      7-day timelock, permissionless execute. Warps back so Across quote/fill timestamps line up
    ///      with the fork block.
    function _activateRoot(HookCase memory hc) internal {
        if (superGovernor.getSuperBankHookMerkleRoot(hc.hook) == hc.root) {
            console2.log("root already ACTIVE on-chain for", hc.name);
            return;
        }

        uint256 savedTimestamp = block.timestamp;
        (bytes32 pending, uint256 effectiveTime) = superGovernor.getProposedSuperBankHookMerkleRoot(hc.hook);

        if (pending == bytes32(0)) {
            console2.log("no pending proposal on-chain; proposing as GOVERNOR for", hc.name);
            vm.prank(GOVERNOR);
            superGovernor.proposeSuperBankHookMerkleRoot(hc.hook, hc.root);
            (pending, effectiveTime) = superGovernor.getProposedSuperBankHookMerkleRoot(hc.hook);
            assertEq(effectiveTime, block.timestamp + 7 days, "timelock is not 7 days");
        } else {
            console2.log("using proposal already PENDING on-chain for", hc.name);
        }
        assertEq(pending, hc.root, "pending root differs from the expected root");

        vm.warp(effectiveTime);
        vm.prank(makeAddr("ANYONE"));
        superGovernor.executeSuperBankHookMerkleRootUpdate(hc.hook);
        vm.warp(savedTimestamp);

        assertEq(superGovernor.getSuperBankHookMerkleRoot(hc.hook), hc.root, "root not active after execute");
    }

    function _treeJson(HookCase memory hc) internal view returns (string memory) {
        return vm.readFile(
            string.concat(
                vm.projectRoot(),
                "/script/superbank-roots/generated/prod/",
                vm.toString(cfg.chainId),
                "/hook_",
                vm.toLowercase(vm.toString(hc.hook)),
                ".json"
            )
        );
    }

    function _proof(HookCase memory hc) internal view returns (bytes32[] memory) {
        return _treeJson(hc).readBytes32Array(string.concat(".leaves[", vm.toString(hc.leafIndex), "].proof"));
    }

    /// @dev Across V2 hook data layout (52-byte header + packed args), see v2-core
    ///      AcrossSendFundsAndExecuteOnDstHookV2.sol. Empty destinationMessage = plain transfer to recipient.
    function _hookData(
        address recipient,
        address outputToken,
        address exclusiveRelayer
    )
        internal
        view
        returns (bytes memory)
    {
        return abi.encodePacked(
            bytes32(0),
            bytes20(address(0)), // 52-byte strategy header
            uint256(0), // value
            recipient,
            cfg.inputToken,
            outputToken,
            amount, // inputAmount
            amount * 99 / 100, // outputAmount (the leaf does not pin amounts or decimals)
            cfg.destinationChainId,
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

// SPDX-License-Identifier: MIT AND Apache-2.0
pragma solidity 0.8.23;

import { Test } from "forge-std/Test.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import { IERC1155Receiver } from "@openzeppelin/contracts/token/ERC1155/IERC1155Receiver.sol";
import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { Execution } from "@erc7579/interfaces/IERC7579Account.sol";
import { ExecutionHelper } from "@erc7579/core/ExecutionHelper.sol";
import { ExecutionLib } from "@erc7579/lib/ExecutionLib.sol";
import {
    ModeLib,
    ModeCode,
    ModePayload,
    CALLTYPE_SINGLE,
    CALLTYPE_BATCH,
    EXECTYPE_TRY,
    MODE_DEFAULT
} from "@erc7579/lib/ModeLib.sol";
import { IMorpho } from "@morpho-blue/interfaces/IMorpho.sol";
import { IMorphoFlashLoanCallback } from "@morpho-blue/interfaces/IMorphoCallbacks.sol";
import { IERC7821 } from "../src/interfaces/IERC7821.sol";
import { MorphoFlashLoanEIP7702Executor } from "../src/MorphoFlashLoanEIP7702Executor.sol";
import { BasicERC20 } from "./utils/BasicERC20.sol";
import { BasicERC721 } from "./utils/BasicERC721.sol";
import { BasicERC1155 } from "./utils/BasicERC1155.sol";
import { Counter } from "./utils/Counter.sol";

contract MorphoFlashLoanEIP7702ExecutorTest is Test {
    using SafeERC20 for IERC20;

    MorphoFlashLoanMock public morpho;
    MorphoFlashLoanEIP7702Executor public executorImplementation;
    MorphoFlashLoanEIP7702Executor public aliceExecutor;

    BasicERC20 public token;
    BasicERC721 public nft;
    BasicERC1155 public erc1155;
    Counter public counter;
    Counter public secondCounter;
    FailingTarget public failingTarget;

    address payable public alice;

    ModeCode public singleDefaultMode = ModeLib.encodeSimpleSingle();
    ModeCode public batchDefaultMode = ModeLib.encodeSimpleBatch();
    ModeCode public singleTryMode =
        ModeLib.encode(CALLTYPE_SINGLE, EXECTYPE_TRY, MODE_DEFAULT, ModePayload.wrap(bytes22(0)));
    ModeCode public batchTryMode =
        ModeLib.encode(CALLTYPE_BATCH, EXECTYPE_TRY, MODE_DEFAULT, ModePayload.wrap(bytes22(0)));

    function setUp() public {
        morpho = new MorphoFlashLoanMock();
        token = new BasicERC20("Mock Token", "MOCK");
        nft = new BasicERC721("Mock NFT", "MNFT");
        erc1155 = new BasicERC1155();
        counter = new Counter();
        secondCounter = new Counter();
        failingTarget = new FailingTarget();

        token.mint(address(morpho), 1_000_000 ether);

        executorImplementation = new MorphoFlashLoanEIP7702Executor(IMorpho(address(morpho)));

        (address alice_,) = makeAddrAndKey("Alice");
        alice = payable(alice_);
        vm.deal(alice, 100 ether);
        vm.etch(alice, bytes.concat(hex"ef0100", abi.encodePacked(executorImplementation)));
        aliceExecutor = MorphoFlashLoanEIP7702Executor(alice);
    }

    function test_allow_getMorpho() public {
        assertEq(address(aliceExecutor.morpho()), address(morpho));
    }

    function test_supportsExecutorInterfaces() public {
        assertTrue(aliceExecutor.supportsInterface(type(IERC165).interfaceId));
        assertTrue(aliceExecutor.supportsInterface(type(IERC1155Receiver).interfaceId));
        assertTrue(aliceExecutor.supportsInterface(type(IERC721Receiver).interfaceId));
        assertTrue(aliceExecutor.supportsInterface(type(IERC7821).interfaceId));
    }

    function test_allow_receiveNativeToken() public {
        uint256 balanceBefore_ = address(aliceExecutor).balance;

        (bool success_,) = address(aliceExecutor).call{ value: 1 ether }("");

        assertTrue(success_);
        assertEq(address(aliceExecutor).balance, balanceBefore_ + 1 ether);
    }

    function test_allow_receiveERC721() public {
        nft.mint(address(this));
        nft.safeTransferFrom(address(this), address(aliceExecutor), 0);

        assertEq(nft.ownerOf(0), address(aliceExecutor));
    }

    function test_allow_receiveERC1155() public {
        erc1155.mint(address(aliceExecutor), 1, 3, hex"");

        assertEq(erc1155.balanceOf(address(aliceExecutor), 1), 3);
    }

    function test_notAllow_morphoFlashloanFromUnauthorizedCaller() public {
        bytes memory executionCalldata_ = ExecutionLib.encodeSingle(
            address(counter),
            0,
            abi.encodeWithSelector(Counter.setCount.selector, 1)
        );

        vm.prank(makeAddr("Mallory"));
        vm.expectRevert(MorphoFlashLoanEIP7702Executor.NotSelf.selector);
        aliceExecutor.morphoFlashloan(address(token), 1 ether, singleDefaultMode, executionCalldata_);
    }

    function test_notAllow_executeFromUnauthorizedCaller() public {
        Execution memory execution_ = Execution({
            target: address(counter),
            value: 0,
            callData: abi.encodeWithSelector(Counter.setCount.selector, 2)
        });

        vm.prank(makeAddr("Mallory"));
        vm.expectRevert(MorphoFlashLoanEIP7702Executor.NotSelf.selector);
        aliceExecutor.execute(execution_);
    }

    function test_allow_execute_singleAction() public {
        Execution memory execution_ = Execution({
            target: address(counter),
            value: 0,
            callData: abi.encodeWithSelector(Counter.setCount.selector, 4)
        });

        vm.prank(address(aliceExecutor));
        aliceExecutor.execute(execution_);

        assertEq(counter.count(), 4);
    }

    function test_allow_execute_modeCodeBatch() public {
        Execution[] memory executions_ = new Execution[](2);
        executions_[0] = Execution({
            target: address(counter),
            value: 0,
            callData: abi.encodeWithSelector(Counter.setCount.selector, 6)
        });
        executions_[1] = Execution({
            target: address(secondCounter),
            value: 0,
            callData: abi.encodeWithSelector(Counter.setCount.selector, 10)
        });

        vm.prank(address(aliceExecutor));
        aliceExecutor.execute(batchDefaultMode, ExecutionLib.encodeBatch(executions_));

        assertEq(counter.count(), 6);
        assertEq(secondCounter.count(), 10);
    }

    function test_supportsExecutionModes() public {
        assertTrue(aliceExecutor.supportsExecutionMode(singleDefaultMode));
        assertTrue(aliceExecutor.supportsExecutionMode(singleTryMode));
        assertTrue(aliceExecutor.supportsExecutionMode(batchDefaultMode));
        assertTrue(aliceExecutor.supportsExecutionMode(batchTryMode));
        assertFalse(aliceExecutor.supportsExecutionMode(ModeCode.wrap(bytes32(uint256(12345)))));
    }

    function test_allow_morphoFlashloan_singleDefaultMode() public {
        bytes memory executionCalldata_ = ExecutionLib.encodeSingle(
            address(counter),
            0,
            abi.encodeWithSelector(Counter.setCount.selector, 7)
        );
        uint256 morphoBalanceBefore_ = IERC20(address(token)).balanceOf(address(morpho));

        vm.prank(address(aliceExecutor));
        aliceExecutor.morphoFlashloan(address(token), 10 ether, singleDefaultMode, executionCalldata_);

        assertEq(counter.count(), 7);
        assertEq(IERC20(address(token)).balanceOf(address(aliceExecutor)), 0);
        assertEq(IERC20(address(token)).balanceOf(address(morpho)), morphoBalanceBefore_);
        assertEq(IERC20(address(token)).allowance(address(aliceExecutor), address(morpho)), 0);
    }

    function test_allow_morphoFlashloan_batchDefaultMode() public {
        Execution[] memory executions_ = new Execution[](2);
        executions_[0] = Execution({
            target: address(counter),
            value: 0,
            callData: abi.encodeWithSelector(Counter.setCount.selector, 3)
        });
        executions_[1] = Execution({
            target: address(secondCounter),
            value: 0,
            callData: abi.encodeWithSelector(Counter.setCount.selector, 9)
        });

        vm.prank(address(aliceExecutor));
        aliceExecutor.morphoFlashloan(address(token), 12 ether, batchDefaultMode, ExecutionLib.encodeBatch(executions_));

        assertEq(counter.count(), 3);
        assertEq(secondCounter.count(), 9);
        assertEq(IERC20(address(token)).balanceOf(address(aliceExecutor)), 0);
    }

    function test_allow_morphoFlashloan_singleTryMode_emitsFailure() public {
        bytes memory executionCalldata_ = ExecutionLib.encodeSingle(
            address(failingTarget),
            0,
            abi.encodeWithSelector(FailingTarget.revertAlways.selector)
        );

        vm.expectEmit(false, false, false, true, address(aliceExecutor));
        emit ExecutionHelper.TryExecuteUnsuccessful(0, abi.encodeWithSelector(FailingTarget.AlwaysFail.selector));

        vm.prank(address(aliceExecutor));
        aliceExecutor.morphoFlashloan(address(token), 5 ether, singleTryMode, executionCalldata_);

        assertEq(IERC20(address(token)).balanceOf(address(aliceExecutor)), 0);
    }

    function test_allow_morphoFlashloan_batchTryMode_continuesAfterFailure() public {
        Execution[] memory executions_ = new Execution[](2);
        executions_[0] = Execution({
            target: address(failingTarget),
            value: 0,
            callData: abi.encodeWithSelector(FailingTarget.revertAlways.selector)
        });
        executions_[1] = Execution({
            target: address(counter),
            value: 0,
            callData: abi.encodeWithSelector(Counter.setCount.selector, 11)
        });

        vm.expectEmit(false, false, false, true, address(aliceExecutor));
        emit ExecutionHelper.TryExecuteUnsuccessful(0, abi.encodeWithSelector(FailingTarget.AlwaysFail.selector));

        vm.prank(address(aliceExecutor));
        aliceExecutor.morphoFlashloan(address(token), 8 ether, batchTryMode, ExecutionLib.encodeBatch(executions_));

        assertEq(counter.count(), 11);
        assertEq(IERC20(address(token)).balanceOf(address(aliceExecutor)), 0);
    }

    function test_notAllow_callbackFromNonMorpho() public {
        bytes memory callbackData_ = abi.encodePacked(address(token), ModeCode.unwrap(singleDefaultMode), hex"");

        vm.prank(makeAddr("Mallory"));
        vm.expectRevert(MorphoFlashLoanEIP7702Executor.NotMorpho.selector);
        aliceExecutor.onMorphoFlashLoan(1 ether, callbackData_);
    }

    function test_notAllow_invalidCallbackData() public {
        vm.prank(address(morpho));
        vm.expectRevert(MorphoFlashLoanEIP7702Executor.InvalidCallbackData.selector);
        aliceExecutor.onMorphoFlashLoan(1 ether, hex"1234");
    }
}

contract MorphoFlashLoanMock {
    using SafeERC20 for IERC20;

    error InvalidRepaymentApproval(uint256 allowance);

    function flashLoan(address token, uint256 assets, bytes calldata data) external {
        IERC20 token_ = IERC20(token);

        token_.safeTransfer(msg.sender, assets);
        IMorphoFlashLoanCallback(msg.sender).onMorphoFlashLoan(assets, data);

        uint256 allowance_ = token_.allowance(msg.sender, address(this));
        if (allowance_ != assets) revert InvalidRepaymentApproval(allowance_);

        token_.safeTransferFrom(msg.sender, address(this), assets);
    }
}

contract FailingTarget {
    error AlwaysFail();

    function revertAlways() external pure {
        revert AlwaysFail();
    }
}
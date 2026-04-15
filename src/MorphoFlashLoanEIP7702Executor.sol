// SPDX-License-Identifier: MIT AND Apache-2.0
pragma solidity 0.8.23;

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
    CallType,
    ExecType,
    ModeSelector,
    ModePayload,
    CALLTYPE_SINGLE,
    CALLTYPE_BATCH,
    EXECTYPE_DEFAULT,
    EXECTYPE_TRY,
    MODE_DEFAULT
} from "@erc7579/lib/ModeLib.sol";
import { IERC7821 } from "./interfaces/IERC7821.sol";
import { IMorpho } from "@morpho-blue/interfaces/IMorpho.sol";
import { IMorphoFlashLoanCallback } from "@morpho-blue/interfaces/IMorphoCallbacks.sol";

/**
 * @title Morpho Flash Loan EIP-7702 Executor
 * @notice Minimal EIP-7702-targeted executor with Morpho flash-loan support.
 * @dev This contract intentionally excludes DelegationManager, EntryPoint, and signature-validation concerns.
 */
contract MorphoFlashLoanEIP7702Executor is
    ExecutionHelper,
    IERC165,
    IERC7821,
    IERC721Receiver,
    IERC1155Receiver,
    IMorphoFlashLoanCallback
{
    using ExecutionLib for bytes;
    using ModeLib for ModeCode;
    using SafeERC20 for IERC20;

    IMorpho public immutable morpho;

    event SetMorpho(IMorpho indexed newMorpho);

    error InvalidMorpho();
    error NotSelf();
    error NotMorpho();
    error InvalidCallbackData();
    error UnsupportedCallType(CallType callType);
    error UnsupportedExecType(ExecType execType);

    modifier onlySelf() {
        if (msg.sender != address(this)) revert NotSelf();
        _;
    }

    modifier onlyMorpho() {
        if (msg.sender != address(morpho)) revert NotMorpho();
        _;
    }

    constructor(IMorpho _morpho) {
        if (address(_morpho) == address(0)) revert InvalidMorpho();

        morpho = _morpho;
        emit SetMorpho(_morpho);
    }

    receive() external payable { }

    /**
     * @notice Starts a Morpho flash loan and schedules generalized actions for the callback.
     * @dev The callback payload is packed as: token (20 bytes) || mode (32 bytes) || executionCalldata.
     */
    function morphoFlashloan(
        address _token,
        uint256 _assets,
        ModeCode _mode,
        bytes calldata _executionCalldata
    )
        external
        onlySelf
    {
        morpho.flashLoan(_token, _assets, abi.encodePacked(_token, ModeCode.unwrap(_mode), _executionCalldata));
    }

    /// @inheritdoc IMorphoFlashLoanCallback
    function onMorphoFlashLoan(uint256 _assets, bytes calldata _data) external override onlyMorpho {
        if (_data.length < 52) revert InvalidCallbackData();

        address token_ = address(bytes20(_data[:20]));
        ModeCode mode_ = ModeCode.wrap(bytes32(_data[20:52]));
        bytes calldata executionCalldata_ = _data[52:];

        _executeActions(mode_, executionCalldata_);

        IERC20(token_).forceApprove(address(morpho), _assets);
    }

    /**
     * @notice Executes a single action from this EIP-7702 executor.
     */
    function execute(Execution calldata _execution) external payable onlySelf {
        _execute(_execution.target, _execution.value, _execution.callData);
    }

    /// @inheritdoc IERC7821
    function execute(ModeCode _mode, bytes calldata _executionCalldata) external payable override onlySelf {
        _executeActions(_mode, _executionCalldata);
    }


    /// @inheritdoc IERC721Receiver
    function onERC721Received(address, address, uint256, bytes calldata) external pure override returns (bytes4) {
        return this.onERC721Received.selector;
    }

    /// @inheritdoc IERC1155Receiver
    function onERC1155Received(
        address,
        address,
        uint256,
        uint256,
        bytes calldata
    )
        external
        pure
        override
        returns (bytes4)
    {
        return this.onERC1155Received.selector;
    }

    /// @inheritdoc IERC1155Receiver
    function onERC1155BatchReceived(
        address,
        address,
        uint256[] calldata,
        uint256[] calldata,
        bytes calldata
    )
        external
        pure
        override
        returns (bytes4)
    {
        return this.onERC1155BatchReceived.selector;
    }

    /// @inheritdoc IERC7821
    function supportsExecutionMode(ModeCode _mode) external pure override returns (bool) {
        (CallType callType_, ExecType execType_, ModeSelector modeSelector_, ModePayload modePayload_) = _mode.decode();

        return (
            (callType_ == CALLTYPE_SINGLE || callType_ == CALLTYPE_BATCH)
                && (execType_ == EXECTYPE_DEFAULT || execType_ == EXECTYPE_TRY) && (modeSelector_ == MODE_DEFAULT)
                && (ModePayload.unwrap(modePayload_) == bytes22(0x00))
        );
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 _interfaceId) external pure override returns (bool) {
        return _interfaceId == type(IERC165).interfaceId || _interfaceId == type(IERC1155Receiver).interfaceId
            || _interfaceId == type(IERC721Receiver).interfaceId || _interfaceId == type(IERC7821).interfaceId;
    }

    function _executeActions(ModeCode _mode, bytes calldata _executionCalldata) internal returns (bytes[] memory returnData_) {
        (CallType callType_, ExecType execType_,,) = _mode.decode();

        if (callType_ == CALLTYPE_BATCH) {
            Execution[] calldata executions_ = _executionCalldata.decodeBatch();

            if (execType_ == EXECTYPE_DEFAULT) returnData_ = _execute(executions_);
            else if (execType_ == EXECTYPE_TRY) returnData_ = _tryExecute(executions_);
            else revert UnsupportedExecType(execType_);
        } else if (callType_ == CALLTYPE_SINGLE) {
            (address target_, uint256 value_, bytes calldata callData_) = _executionCalldata.decodeSingle();
            returnData_ = new bytes[](1);

            if (execType_ == EXECTYPE_DEFAULT) {
                returnData_[0] = _execute(target_, value_, callData_);
            } else if (execType_ == EXECTYPE_TRY) {
                bool success_;
                (success_, returnData_[0]) = _tryExecute(target_, value_, callData_);
                if (!success_) emit TryExecuteUnsuccessful(0, returnData_[0]);
            } else {
                revert UnsupportedExecType(execType_);
            }
        } else {
            revert UnsupportedCallType(callType_);
        }
    }
}
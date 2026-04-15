# Morpho Flash Loan EIP-7702 Executor

Minimal standalone Foundry project for an EIP-7702-targeted executor with Morpho flash-loan support.

The core contract is [src/MorphoFlashLoanEIP7702Executor.sol](src/MorphoFlashLoanEIP7702Executor.sol). It is intentionally narrow:

- no EntryPoint integration
- no DelegationManager integration
- no signature-validation or ERC-1271 logic
- self-call gated execution for EIP-7702 style usage
- Morpho flash-loan callback execution
- ETH, ERC-721, and ERC-1155 receiving support

This repo packages the executor as a normal implementation contract, but the intended usage model is EIP-7702-style execution at an EOA address. In that model, the EOA delegates its code to the executor implementation and then sends transactions to its own address.

## Contract Summary

`MorphoFlashLoanEIP7702Executor` exposes three main behaviors:

- `morphoFlashloan(address token, uint256 assets, ModeCode mode, bytes executionCalldata)`
  Starts a Morpho flash loan and executes encoded actions during the callback.
- `execute(Execution execution)`
  Executes a single self-authorized call.
- `execute(ModeCode mode, bytes executionCalldata)`
  Executes single or batched actions using ERC-7579 mode encoding.

The callback repays Morpho by approving the borrowed token amount after execution completes.

## How The Executor Works

The executor is designed around a simple constraint: sensitive entrypoints can only be called by `address(this)`.

That means these functions are self-gated:

- `morphoFlashloan(...)`
- `execute(Execution)`
- `execute(ModeCode, bytes)`

In practice, this is what makes the contract fit an EIP-7702 flow. When code is executed at the EOA’s own address, `msg.sender` and `address(this)` are the same address, so the self-check passes. Arbitrary third parties cannot call the executor and make it dispatch actions on their behalf.

The contract is not a full smart-account framework. It does not include:

- ERC-4337 EntryPoint logic
- validator modules
- DelegationManager integration
- signature validation
- ERC-1271 support

It is only an executor with a Morpho flash-loan callback path.

## Authorization Model

There are two authorization boundaries:

- self-gated execution: `execute(...)` and `morphoFlashloan(...)` revert unless `msg.sender == address(this)`
- Morpho-gated callback: `onMorphoFlashLoan(...)` reverts unless `msg.sender` is the configured Morpho contract

This means:

- only the EIP-7702-controlled address can start executions or flash loans
- only Morpho can trigger the flash-loan callback path

## Execution Encoding

The executor supports ERC-7579 mode encoding for single-call and batch-call execution.

Supported execution modes are:

- single + default
- single + try
- batch + default
- batch + try

Unsupported call types or execution types revert.

Execution calldata is decoded in two shapes:

- single execution: `target (20 bytes) || value (32 bytes) || callData`
- batch execution: `abi.encode(Execution[])`

The single-execution path can also be called directly via `execute(Execution execution)`, which avoids packing the call into mode-calldata form first.

## Flash-Loan Flow

The flash-loan path works as follows:

1. The executor calls `morphoFlashloan(...)` through the self-gated path.
2. It forwards the request to Morpho and packs callback data as `token (20 bytes) || mode (32 bytes) || executionCalldata`.
3. Morpho transfers the borrowed assets to the executor address.
4. Morpho calls `onMorphoFlashLoan(...)` on the executor.
5. The executor verifies that the caller is the configured Morpho contract.
6. The executor decodes the packed callback payload and dispatches the requested actions.
7. After execution, the executor approves Morpho to pull back exactly the borrowed asset amount.

The executor does not compute profit, track accounting, or enforce a strategy-specific invariant beyond successful repayment. If the action sequence does not leave enough tokens to repay the flash loan, the transaction will fail.

## Failure Semantics

Execution behavior depends on the selected mode:

- default mode: any failed action reverts the whole execution path
- try mode: failed actions are captured, `TryExecuteUnsuccessful` is emitted, and execution continues

This applies to both direct execution and execution triggered during the Morpho callback.

## Asset Handling

The executor can receive:

- native ETH via `receive()`
- ERC-721 tokens via `onERC721Received(...)`
- ERC-1155 tokens via `onERC1155Received(...)` and `onERC1155BatchReceived(...)`

These receiver hooks exist so the address remains usable as a general-purpose execution target during flash-loan operations and other self-dispatched actions.

## Project Layout

- [src/MorphoFlashLoanEIP7702Executor.sol](src/MorphoFlashLoanEIP7702Executor.sol): main executor contract
- [src/interfaces/IERC7821.sol](src/interfaces/IERC7821.sol): minimal local executor interface
- [test/MorphoFlashLoanEIP7702ExecutorTest.t.sol](test/MorphoFlashLoanEIP7702ExecutorTest.t.sol): full test suite
- [script/DeployMorphoFlashLoanEIP7702Executor.s.sol](script/DeployMorphoFlashLoanEIP7702Executor.s.sol): Foundry deployment script
- [foundry.toml](foundry.toml): Foundry config
- [remappings.txt](remappings.txt): dependency remappings

## Dependencies

Dependencies are installed as git submodules under `lib/` and declared in [.gitmodules](.gitmodules):

- `forge-std`
- `ds-test`
- `openzeppelin-contracts`
- `erc7579-implementation`
- `morpho-blue`

## Setup

Initialize submodules after cloning:

```bash
git submodule update --init --recursive
```

Copy the example env file for local deployment configuration:

```bash
cp .env.example .env
```

Then fill in:

- `MORPHO_ADDRESS`
- `RPC_URL`
- `PRIVATE_KEY`

The local `.env` file is git-ignored.

## Build And Test

Build the project:

```bash
forge build
```

Run the test suite:

```bash
forge test
```

The tests cover:

- self-call authorization
- single and batch execution
- try-mode execution behavior
- Morpho flash-loan callback flow
- ETH receipt
- ERC-721 receipt
- ERC-1155 receipt

## Deployment

The deployment script reads `MORPHO_ADDRESS` from the environment and deploys the executor implementation.

Run it with:

```bash
source .env
forge script script/DeployMorphoFlashLoanEIP7702Executor.s.sol:DeployMorphoFlashLoanEIP7702Executor \
  --rpc-url "$RPC_URL" \
  --private-key "$PRIVATE_KEY" \
  --broadcast
```

After deployment, the script writes a JSON artifact to:

```text
deployments/<chainId>/MorphoFlashLoanEIP7702Executor.json
```

## Notes

- This project targets Solidity `0.8.23`.
- Foundry remappings live in [remappings.txt](remappings.txt), not inline in [foundry.toml](foundry.toml).
- The executor is designed as an implementation contract that can be used in an EIP-7702 style flow where code executes at an EOA address.
# Secure Token Vesting

A Solidity smart contract for ERC-20 token vesting with a cliff, linear release, beneficiary-only claims, and optional revocation.

The contract supports multiple independent vesting schedules for one ERC-20 token. Each schedule is funded when it is created, and the recorded amount is the amount actually received by the contract.

## Example

A beneficiary receives 1,200 tokens over 360 days with a 90-day cliff:

- Before day 90: 0 tokens are releasable.
- At day 90: 300 tokens have vested.
- At day 180: 600 tokens have vested in total.
- At day 360: all 1,200 tokens have vested.

If the beneficiary claims 300 tokens at day 90, the next claim at day 180 pays only the newly vested 300 tokens.

## Features

- Multiple vesting schedules in one contract
- Cliff followed by linear vesting
- Beneficiary-only claims
- Optional revocation
- Unvested tokens are refunded to the owner when a schedule is revoked
- Tokens already vested remain claimable after revocation
- Funding records the amount actually received, which handles fee-on-transfer tokens more safely
- Custom errors and indexed events
- OpenZeppelin Ownable, SafeERC20, ReentrancyGuard, and SafeCast

## How it works

1. Deploy SecureTokenVesting with an ERC-20 token address and an initial owner.
2. The owner approves the vesting contract to spend the schedule amount.
3. The owner calls createSchedule with the beneficiary, amount, start time, cliff duration, total duration, and whether the schedule is revocable.
4. The beneficiary calls claim to withdraw currently releasable tokens.
5. If the schedule is revocable, the owner can call revoke. Vesting stops at revocation time and unvested tokens return to the owner.

## Security considerations

- Only the owner can create or revoke schedules.
- Only the schedule beneficiary can claim its tokens.
- Claim accounting is updated before the external token transfer.
- State-changing token flows use a reentrancy guard.
- Invalid beneficiaries, amounts, durations, and cliffs are rejected.
- Timestamp conversion uses SafeCast instead of an unchecked narrowing cast.

## Assumptions and limitations

- This is a portfolio project and has not received an independent security audit.
- The owner is trusted to create fair schedules and to revoke only when the agreement allows it.
- The token is assumed to be a standard, non-rebasing ERC-20.
- Tokens sent directly to the contract outside createSchedule are not assigned to a schedule and cannot be recovered through the current interface.
- Vesting uses block timestamps, so schedules should not depend on second-level precision.

## Development

Install dependencies and run the test suite with Foundry:

    forge install
    forge fmt --check
    forge test -vv
    forge coverage --report summary

Current test status:

- 14 tests passing
- 100% line coverage for src/SecureTokenVesting.sol
- 100% function coverage for src/SecureTokenVesting.sol
- Fuzz coverage for the rule that vested amount never exceeds the schedule total

## Deployment

Copy .env.example to .env and set:

- TOKEN_ADDRESS: the ERC-20 token managed by the vesting contract
- INITIAL_OWNER: the account allowed to create and revoke schedules

Then run the deployment script with your chosen RPC endpoint and signer. Never commit a private key or a real .env file.

    forge script script/DeploySecureTokenVesting.s.sol:DeploySecureTokenVesting --rpc-url <RPC_URL> --broadcast

Use a local Anvil chain or a testnet before considering any mainnet deployment.

## License

MIT

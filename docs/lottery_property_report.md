# Optimistic Lottery property report
## Definitions: Preconditions, invariants, and postconditions
- **Preconditions** are requirements that must hold before an operation can succeed, such as being in the reveal phase.
- **Invariants** are rules that must hold in every relevant state, such as the complaint count equaling the number of flagged players.
- **Postconditions** are guarantees that must hold after an operation succeeds, such as a valid resolution clearing the complaint flag.

## 1. **Preconditions, invariants, and postconditions**
- **BEFORE — Part 1 baseline**
	- **Preconditions**
		- **Precondition 1 — Start.** `startLottery()` requires `startTime == 0`. The constructor accepts any `period`, including 0.
		- **Precondition 2 — Commit.** `commit()` checks `block.timestamp >= startTime`. It accepts a 2nd commitment from the same address and replaces the 1st.
		- **Precondition 3 — Reveal.** `reveal()` checks `block.timestamp >= revealTime`. Commitment and prior-reveal status are unchecked.
		- **Precondition 4 — Complain.** `complain()` checks `block.timestamp >= complainTime`. Its hash comparison has an empty body, so every call that passes the time check sets the flag and increments `compCount`.
		- **Precondition 5 — Resolve.** `resolve()` checks `block.timestamp >= resolveTime`. A matching hash triggers an update regardless of the caller's complaint flag. A mismatched hash returns successfully without updating state.
		- **Precondition 6 — End.** `endLottery()` checks `block.timestamp >= endTime` and proceeds directly to the draw.

	- **Invariants**
		- **Invariant 1 — Deadlines.** A successful start sets each successive deadline 1 `period` after the previous 1. Phase actions enforce lower time bounds only.
		- **Invariant 2 — Participant records.** The contract can overwrite commitments and openings. The `revealed` array can contain duplicate addresses or entries from earlier rounds.
		- **Invariant 3 — Complaint count.** The count can diverge from the number of flagged addresses because every complaint call increments it and a matching resolution can decrement it without a pending complaint.
		- **Invariant 4 — Round isolation.** Commitments, openings, reveal order, complaint state, and the previous winner can persist into the next round.

	- **Postconditions**
		- **Postcondition 1 — Commit and reveal.** A successful commit writes the caller's hash. A successful reveal stores the opening and appends the caller to `revealed`.
		- **Postcondition 2 — Complain and resolve.** A complaint call that passes the time check flags the target and increments `compCount`. A matching resolution clears the caller's flag, replaces the opening, and decrements `compCount` if checked arithmetic succeeds.
		- **Postcondition 3 — End.** If the raw sum and modulo calculation succeed, the function writes `winner` and resets `startTime`, `revealTime`, and `endTime`. An empty reveal array or a sum that exceeds `uint256` makes finalization revert.

- **AFTER — Part 1 repaired contract**
	- **Preconditions**
		- **Precondition 1 — Start.** The `uint64` period must be positive. `startLottery()` requires an idle contract and a timestamp and deadlines that fit in `uint64`.
		- **Precondition 2 — Phase.** An active round uses the half-open windows `[startTime, revealTime)`, `[revealTime, complainTime)`, `[complainTime, resolveTime)`, and `[resolveTime, endTime)`. Finalization requires an active round and `block.timestamp >= endTime`.
		- **Precondition 3 — Commit.** The caller must be in the Commit phase and have no commitment in the current round.
		- **Precondition 4 — Reveal.** The caller must be in the Reveal phase, have a commitment, and have made no earlier reveal this round. The opening is accepted optimistically, with the hash checked if someone complains.
		- **Precondition 5 — Complain.** The call must be in the Complain phase. The target must have revealed, have no pending complaint, and have an opening whose hash differs from the stored commitment.
		- **Precondition 6 — Resolve.** The call must be in the Resolve phase. The caller must have a pending complaint and provide an opening whose hash matches the stored commitment.

	- **Invariants**
		- **Invariant 1 — Deadlines.** The active round's deadlines remain at 1, 2, 3, and 4 periods after the start.
		- **Invariant 2 — Commitments.** Each address has at most 1 commitment per round. Its stored hash matches the commitment accepted for that address.
		- **Invariant 3 — Revelations.** The count and order of entries in `revealed` match accepted current-round reveals. Each address occurs at most once and its stored opening is the accepted reveal or its successful correction.
		- **Invariant 4 — Complaints.** Each complaint flag represents a pending dispute for that participant. `compCount` equals the number of pending disputes.
		- **Invariant 5 — Winner.** `winner` is `address(0)` throughout an active round.

	- **Postconditions**
		- **Postcondition 1 — Start.** The new round has fresh deadlines, empty current-round participant records and reveal order, a 0 complaint count, and a 0 winner.
		- **Postcondition 2 — Commit and reveal.** The 1st valid commit records the hash once. The 1st valid reveal records the opening and adds exactly 1 entry to the draw order.
		- **Postcondition 3 — Complain and resolve.** A valid complaint sets 1 flag and increases the count by 1. A valid resolution records the corrected opening, clears its flag, and decreases the count by 1.
		- **Postcondition 4 — Empty or disputed round.** Finalization closes the round with `winner == address(0)` when there are 0 reveals or any unresolved complaints.
		- **Postcondition 5 — Successful draw.** With `n > 0` revealed addresses and 0 pending complaints, finalization closes the round and sets `winner` to the address at index `sum(openings) % n` in reveal order. Here `n` counts revealers.

- **PAID — Part 2 payment extension**
	- **Preconditions**
		- **Precondition 1 — Protocol.** The AFTER phase and eligibility rules apply to start, commit, reveal, complain, resolve, and end.
		- **Precondition 2 — Entry fee.** A valid `commit()` carries exactly `0.1 ether`.
		- **Precondition 3 — Complaint bond.** A valid `reveal()` carries exactly `0.02 ether`. The bond funds `0.01 ether` of fixed compensation and up to `0.01 ether` of measured gas reimbursement.
		- **Precondition 4 — Withdrawal.** The caller must have positive credit. Withdrawal can be attempted in any phase, including Idle, and completes if the recipient accepts the transfer.

	- **Invariants**
		- **Invariant 1 — Protocol state.** Deadlines, commitments, reveal order and count, openings, complaint state, and the active-round winner follow the AFTER invariants.
		- **Invariant 2 — Entry pot.** `pot` equals the sum of the current round's accepted entry fees until finalization. Complaint rewards are charged to the disputed participant's bond.
		- **Invariant 3 — Credit ownership.** Each address's credit equals its complaint rewards, bond returns, entry refunds, and prizes, minus its successful withdrawals. Unwithdrawn credits carry across rounds.
		- **Invariant 4 — Liabilities.** Under the flows modeled by the harness, the contract balance equals the pot plus remaining bonds plus outstanding credits.

	- **Postconditions**
		- **Postcondition 1 — Deposits.** A valid commit increases the pot by `0.1 ether`. A valid reveal records the opening and the `0.02 ether` bond for the same participant.
		- **Postcondition 2 — Complaint reward.** A valid complaint increases the complainant's credit and decreases the target's bond by the same amount. The amount is `0.01 ether` plus the smaller of the measured gas cost and `0.01 ether`.
		- **Postcondition 3 — Finalization.** A round that draws credits the entire pot to the selected winner. A round with no reveals or with unresolved complaints leaves the winner at 0 and credits `0.1 ether` back to each committer. Either outcome credits the remaining bonds to their owners, clears the pot, and closes the round. The pot counts all accepted entries, while the draw uses the reveal order.
		- **Postcondition 4 — Withdrawal.** A successful withdrawal pays the caller's full credit once and leaves its credit at 0. If the transfer fails, the transaction reverts and the caller retains its credit.

## 2. **Vulnerabilities found in BEFORE**
- **Phase checks use only lower bounds.** An uninitialized deadline is 0, so a phase action may pass its timing check while idle. After a phase starts, the same lower-bound check can also allow its action in later phases.
- **Participation eligibility is unchecked.** Repeated commits can replace a fixed commitment. Reveals can add uncommitted addresses or give a single address multiple positions in the draw.
- **Complaint validation has no effect.** The empty conditional leaves the flag and count updates unconditional. Invalid or repeated complaints can cause `compCount` to disagree with the flags.
- **Resolution lacks an outstanding-complaint check.** An invalid opening can return successfully without a state change. A matching opening can decrement the counter for an address with no outstanding complaint, potentially clearing the aggregate count while another dispute is still pending.
- **Finalization has missing guards.** A round with pending complaints can declare a winner. An empty round hits modulo by 0, and an otherwise drawable round can revert if its raw sum of openings exceeds `uint256`.
- **Round data survives into subsequent rounds.** The next round can inherit stale commitments, openings, reveal entries, complaint flags, complaint counts, and the previous winner.

[BEFORE contract](../src/part1/before/OptLotteryBEFORE.sol)

## 3. **Echidna counterexample analysis**
- **How the failure is observed.** The harness models the expected phase, eligibility, and state. For a call-acceptance mismatch, the actor's `require(accepted == allowed)` reverts the nested effects and the harness records a failure. The state properties compare inherited contract storage directly with the model.
- **Violation 1 — `echidna_phase_windows`.** The failing reveal occurs in Idle. The model requires rejection, but the original `revealTime` starts at 0 and the timestamp comparison accepts the call. [Screenshot](../src/part1/before/3.png)
- **Violation 2 — `echidna_one_commit_per_player`.** Echidna observes 2 commits from the same actor during 1 Commit phase. The model rejects the 2nd call even though the submitted value is unchanged. The original implementation accepts it because the mapping assignment has no uniqueness guard. [Screenshot](../src/part1/before/1.png)
- **Violation 3 — `echidna_one_optimistic_reveal_per_committer`.** The failing caller reached Reveal without a commitment. The timing check passed without consulting participant state, so the contract accepted an ineligible reveal. [Screenshot](../src/part1/before/3.png)
- **Violation 4 — `echidna_only_valid_new_complaints`.** The complaint targets an actor with no accepted reveal. The target fails the model's eligibility requirement, but the original updates occur outside the hash conditional and the call succeeds. [Screenshot](../src/part1/before/1.png)
- **Violation 5 — `echidna_only_correct_disputed_openings_resolve`.** During Resolve, a caller with no pending complaint submits an incorrect opening. The hash condition skips the body and the call returns normally. The violation is successful acceptance where the model expects a revert. [Screenshot](../src/part1/before/3.png)
- **Violation 6 — `echidna_empty_round_closes_without_winner`.** The new round reaches End with an empty reveal array. The model expects successful closure and a 0 winner. The contract tries to take the result modulo 0 and reverts. [Screenshot](../src/part1/before/2.png)
- **Violation 7 — `echidna_unresolved_round_has_no_winner`.** At finalization the model still tracks a valid, unresolved complaint against the sole revealer. The original contract ignores `compCount` when drawing and selects that revealer instead of leaving the winner at 0. [Screenshot](../src/part1/before/2.png)
- **Violation 8 — `echidna_winner_matches_sum_mod_n`.** The failing round has 2 recorded openings and 0 complaints. The openings exceed the `uint256` range when added together, although their remainder modulo 2 is representable. The raw accumulator explains why the expected draw fails. The screenshot records the property failure, and the overflow diagnosis follows from the displayed inputs and Solidity source. [Screenshot](../src/part1/before/1.png)
- **Violation 9 — `echidna_reveal_count_matches_current_round`.** When a new round starts, the model's reveal count returns to 0. The original `revealed` array still contains the prior round's entry, so the lengths differ. [Screenshot](../src/part1/before/3.png)
- **Violation 10 — `echidna_reveal_order_matches_players`.** The multi-round trace ends with a current-round reveal and a mismatch between the actual array and the model's expected prefix. A retained entry from the prior round explains the divergence once the new order becomes nonempty. The screenshot provides the call sequence and property outcome, with no per-call storage snapshots. [Screenshot](../src/part1/before/2.png)
- **Violation 11 — `echidna_recorded_commitments_match_players`.** At the next start the model expects the former participant's commitment to be 0. The old hash remains in `commits`, so the direct storage comparison fails. [Screenshot](../src/part1/before/2.png)
- **Violation 12 — `echidna_complaint_flags_match_players`.** A prior unresolved complaint survives a round boundary. The fresh model flag is `false`, while the old contract flag remains `true`. [Screenshot](../src/part1/before/3.png)
- **Violation 13 — `echidna_recorded_openings_match_players`.** After restart, the fresh model expects a 0 opening for the old participant. The original contract retains that participant's previous nonzero opening. [Screenshot](../src/part1/before/1.png)
- **Violation 14 — `echidna_complaint_count_matches_players`.** The next round starts with 0 complaints in the model, while the contract retains a positive `compCount` from the previous round. This is the aggregate counterpart of the stale-flag failure. [Screenshot](../src/part1/before/4.png)
- **Violation 15 — `echidna_no_winner_during_active_round`.** Echidna reaches a new active round after a successful draw. The previous winner stays in storage even though the new round has no winner yet. [Screenshot](../src/part1/before/1.png)

## 4. **Implementation against the properties**
- **Part 1 phase and participation checks.** The corrected contract enforces both phase boundaries. It records commitments once and checks commitment and reveal status before recording an opening.

	```solidity
	modifier during(uint64 begin, uint64 end) {
		require(active && block.timestamp >= begin && block.timestamp < end);
		_;
	}

	function commit(bytes32 y) external during(startTime, revealTime) {
		Participant storage player = participants[msg.sender];
		require(!player.committed);
		player.committed = true;
		player.commitment = y;
		committers.push(msg.sender);
	}

	function reveal(uint256 rev) external during(revealTime, complainTime) {
		Participant storage player = participants[msg.sender];
		require(player.committed && !player.opened);
		player.opened = true;
		player.opening = rev;
		revealed.push(msg.sender);
	}
	```

- **Part 1 complaints and resolutions.** The flag and counter change together. Complaint validity depends on a hash mismatch, and resolution depends on a matching hash for a pending dispute.

	```solidity
	function complain(address usr) external during(complainTime, resolveTime) {
		Participant storage player = participants[usr];
		require(player.opened && !player.complained);
		require(keccak256(abi.encode(player.opening)) != player.commitment);
		player.complained = true;
		compCount++;
	}

	function resolve(uint256 rev) external during(resolveTime, endTime) {
		Participant storage player = participants[msg.sender];
		require(player.complained);
		require(keccak256(abi.encode(rev)) == player.commitment);
		player.opening = rev;
		player.complained = false;
		compCount--;
	}
	```

- **Part 1 round reset and draw.** At the next start, the contract deletes participant records for all previous committers and resets both lists, the count, and the winner. At End it closes without drawing if the round is empty or disputed. `addmod` reduces every addition modulo the revealer count without overflowing.

	```solidity
	for (uint256 i = 0; i < committers.length; i++) {
		address player = committers[i];
		delete participants[player];
	}
	delete committers;
	delete revealed;
	compCount = 0;
	winner = address(0);
	```

	```solidity
	function endLottery() external {
		require(active && block.timestamp >= endTime);
		active = false;

		uint256 count = revealed.length;
		if (count == 0 || compCount != 0) return;

		uint256 index = 0;
		for (uint256 i = 0; i < count; i++) {
			index = addmod(index, participants[revealed[i]].opening, count);
		}
		winner = revealed[index];
	}
	```

	[Repaired contract](../src/part1/after/OptLotteryAFTER.sol)

- **Part 2 payment implementation.** Separate entry fees and bonds keep complaint rewards from reducing the winner's pot. Valid complaints credit the fixed compensation and the capped in-function gas measurement. Finalization assigns prizes or refunds to `credit`, and the recipient claims that credit through `withdraw()`.

	```solidity
	uint256 internal constant ENTRY = 0.1 ether;
	uint256 internal constant COMPENSATION = 0.01 ether;
	uint256 internal constant GAS_RESERVE = 0.01 ether;
	uint256 internal constant BOND = COMPENSATION + GAS_RESERVE;
	```

	```solidity
	player.bond -= COMPENSATION;
	credit[msg.sender] += COMPENSATION;
	uint256 units = initialGas - gasleft();
	uint256 gasRefund = tx.gasprice > GAS_RESERVE / units ? GAS_RESERVE : units * tx.gasprice;
	player.bond -= gasRefund;
	credit[msg.sender] += gasRefund;
	```

	```solidity
	function withdraw() external {
		uint256 amount = credit[msg.sender];
		require(amount != 0);
		credit[msg.sender] = 0;
		(bool paid,) = payable(msg.sender).call{value: amount}("");
		require(paid);
	}
	```

	[Paid contract](../src/part2/PaidLottery.sol)

- **Echidna harnesses.** Both harnesses derive a commitment from the fuzzed `secret` using `keccak256(abi.encode(secret))`. The reveal wrapper chooses between `secret` and `~secret`, which exercises matched and deliberately mismatched openings. In Part 2, the commit and reveal properties also check payment acceptance. Five additional properties cover complaint compensation and gas, one-time withdrawals, the entry pot, individual credits, and total liabilities.

	```solidity
	function echidna_pot_equals_entry_fees() external view returns (bool) { return pot == fees; }
	function echidna_individual_credits() external view returns (bool) {
		for (uint256 i = 0; i < actors.length; i++) {
			if (credit[address(actors[i])] != credits[i]) return false;
		}
		return true;
	}
	function echidna_balance_covers_all_liabilities() external view returns (bool) {
		uint256 expected = fees;
		for (uint256 i = 0; i < actors.length; i++) expected += credits[i] + players[i].bond;
		return address(this).balance == expected;
	}
	```

	[Part 1 harness](../src/part1/LotteryProperties.sol) · [Part 2 harness](../src/part2/PaymentProperties.sol)

- **Recorded Echidna results.** Each saved campaign reached 100,000 calls using Echidna 2.4.0.
	- **BEFORE.** 2 of 17 properties passed and 15 failed. `echidna_start_only_when_idle` and `echidna_round_deadlines_match` passed. [Screenshots](../src/part1/before/)
	- **AFTER.** All 17 properties passed in the saved campaign. [Screenshot](../src/part1/after/1.png) · [Current harness](../src/part1/LotteryProperties.sol#L207)
	- **PAID.** All 23 properties passed. Both screenshots show the same completed campaign at different scroll positions. [1st screenshot](../src/part2/1.png) · [2nd screenshot](../src/part2/2.png)
- **Coverage of the recorded campaigns.** Both checked-in harnesses model 3 actors and eight-second phases. The optimistic rules allow an unchallenged opening to contribute to the draw. The paid harness samples incorrect deposits at 1 wei above the required amount and uses receivers that accept ETH. Its gas property checks compensation and reimbursement bounds. The measured reimbursement excludes parts of the transaction and is capped at `0.01 ether`.
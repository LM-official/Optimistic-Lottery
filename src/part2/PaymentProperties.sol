pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

import "./PaidLottery.sol";

contract PaymentActor {
    // The test harness calls the actor and receives the fuzzed lottery calls
    address private immutable driver;

    constructor() payable {
        driver = msg.sender;
    }

    // Receive ETH from lottery withdrawals
    receive() external payable {}

    // Forward a fuzzed call and its ETH amount to the lottery
    function execute(bytes calldata data, uint256 value, bool expected) external {
        require(msg.sender == driver);
        (bool success,) = driver.call{value: value}(data);
        // Revert on an unexpected outcome to roll back lottery state changes and ETH transfers
        require(success == expected);
    }
}

contract PaymentProperties is PaidLottery {
    // Lottery phases tracked by the test model
    enum Phase { Idle, Commit, Reveal, Complain, Resolve, End }

    // Checks used to record Echidna failures
    enum Check { Timing, Start, Commit, Reveal, Complaint, Resolution, Empty, Unresolved, Draw, Compensation, Withdrawal, Protocol }

    // Independent model of each player's commitment, opening, complaint status, and bond
    struct Player {
        bool committed;
        bool opened;
        bool challenged;
        uint256 secret;
        uint256 opening;
        uint256 bond;
    }

    // Give each player a separate actor to fuzz calls from distinct addresses
    PaymentActor[3] private actors;
    Player[3] private players;
    uint256[3] private credits;

    // Echidna test parameters
    uint64 private constant PERIOD = 8;
    uint8[] private order;
    uint256 private fees;
    uint256 private started;
    bool private active;

    // Failures persist across rounds
    mapping(Check => bool) private failed;

    // Set the phase duration and deploy a funded actor for each player
    constructor() payable PaidLottery(PERIOD) {
        // Divide the balance set by the Echidna config among the actors
        uint256 share = address(this).balance / actors.length;
        for (uint256 i = 0; i < actors.length; i++) {
            // Each deployment spends its share, and the final actor receives the remaining balance
            uint256 funding = i == actors.length - 1 ? address(this).balance : share;
            actors[i] = new PaymentActor{value: funding}();
        }
    }

    // Echidna helper functions

    // Derive the current phase from the time elapsed on the independent test clock
    function currentPhase() private view returns (Phase) {
        if (!active) return Phase.Idle;
        uint256 elapsed = block.timestamp - started;
        if (elapsed < PERIOD) return Phase.Commit;
        if (elapsed < 2 * PERIOD) return Phase.Reveal;
        if (elapsed < 3 * PERIOD) return Phase.Complain;
        if (elapsed < 4 * PERIOD) return Phase.Resolve;
        return Phase.End;
    }

    // Submit a fuzzed call and its ETH amount through a player actor and record unexpected outcomes
    function submit(uint8 id, bytes memory data, uint256 value, Phase phase, bool valid, Check check) private returns (bool) {
        // The current phase must match the action's phase
        bool timely = currentPhase() == phase;
        // The action should succeed only when it is timely and valid
        bool expected = timely && valid;
        try actors[id].execute(data, value, expected) {
            return expected; // False for an expected rejection
        } catch {
            failed[Check.Protocol] = true;
            // Report out-of-phase actions under Timing, except for attempts to start a round
            if (!timely && phase != Phase.Idle) check = Check.Timing;
            failed[check] = true;
            return false;
        }
    }

    // Count players with unresolved complaints in the test model
    function complaintCount() private view returns (uint256) {
        uint256 count = 0;
        for (uint256 i = 0; i < players.length; i++) {
            if (players[i].challenged) count++;
        }
        return count;
    }

    // The winner's position is the sum of the openings modulo the number of revealers
    function expectedWinnerId() private view returns (uint8) {
        uint256 count = order.length;
        uint256 sum;
        for (uint256 i = 0; i < count; i++) {
            // Reduce each opening modulo the revealer count before adding it to avoid overflow
            sum += players[order[i]].opening % count;
        }
        return order[sum % count];
    }

    // Test the required payment and an overpayment of one wei
    function amount(uint256 value, bool exact) private pure returns (uint256) {
        return exact ? value : value + 1;
    }

    // Echidna actions

    // Start a new round and reset the test model
    function actionStart() external {
        // The first actor can start the lottery only when it is idle, with zero ETH
        if (!submit(0, abi.encodeCall(this.startLottery, ()), 0, Phase.Idle, true, Check.Start)) return;
        // Clear the previous round's players and reveal order
        delete players;
        delete order;
        // Mark the model round active and record its start time
        active = true;
        started = block.timestamp;
    }

    // Submit a commitment and an entry fee payment for the selected player
    function actionCommit(uint8 id, uint256 secret, bool exact) external {
        // Select the player by ID
        id %= uint8(actors.length);
        Player storage player = players[id];

        // Choose the required entry fee or an overpayment of one wei
        uint256 value = amount(ENTRY, exact);
        // A first commitment requires the exact entry fee
        bool valid = !player.committed && value == ENTRY;
        // Hash the fuzzed secret so the model can later supply a matching opening
        bytes32 commitment = keccak256(abi.encode(secret));

        // Submit the commitment and payment through the selected actor
        if (!submit(id, abi.encodeCall(this.commit, (commitment)), value, Phase.Commit, valid, Check.Commit)) return;
        // Record the player's commitment and secret
        player.committed = true;
        player.secret = secret;
        // Track the accepted entry fee in the model pot
        fees += value;
    }

    // Submit an opening and a bond payment for the selected player
    function actionReveal(uint8 id, bool correct, bool exact) external {
        // Select the player by ID
        id %= uint8(actors.length);
        Player storage player = players[id];

        // Use the secret for a correct opening or flip every bit for an incorrect opening
        uint256 opening = correct ? player.secret : ~player.secret;
        // Choose the required bond or an overpayment of one wei
        uint256 value = amount(BOND, exact);
        // The player must have a commitment that has yet to be opened and pay the exact bond
        bool valid = player.committed && !player.opened && value == BOND;

        // Submit the opening and payment through the selected actor
        if (!submit(id, abi.encodeCall(this.reveal, (opening)), value, Phase.Reveal, valid, Check.Reveal)) return;
        // Record the opening, track the bond, and add the player to the reveal order
        player.opened = true;
        player.opening = opening;
        player.bond = value;
        order.push(id);
    }

    // Have a player challenge an opening and check the resulting compensation
    function actionComplain(uint8 who, uint8 id) external {
        // Select the challenged player by ID
        id %= uint8(actors.length);
        // Select the complaining player by ID
        who %= uint8(actors.length);
        Player storage player = players[id];
        // A complaint requires an incorrect opening that has yet to be challenged
        bool valid = player.opened && !player.challenged && player.opening != player.secret;

        // Look up the complaining actor's address and starting credit
        address caller = address(actors[who]);
        uint256 beforeCredit = credit[caller];

        // gasLeft calls as thight as possible to limit echidna overhead measurement
        // Measure the full complaint submission to bound the gas eligible for a refund
        uint256 beforeGas = gasleft();
        // Submit the complaint through the complaining actor
        if (!submit(who, abi.encodeCall(this.complain, (address(actors[id]))), 0, Phase.Complain, valid, Check.Complaint)) return;
        uint256 usedGas = beforeGas - gasleft();

        // Mark the player's opening as challenged
        player.challenged = true;
        // The credit increase cannot exceed the challenged player's bond
        uint256 afterCredit = credit[caller];
        if (afterCredit < beforeCredit || afterCredit - beforeCredit > player.bond) {
            failed[Check.Compensation] = true;
            return;
        }
        // The credit increase includes compensation and any gas refund
        uint256 reward = afterCredit - beforeCredit;
        // The lottery measures a portion of the complaint and excludes intrinsic transaction gas
        // Use the full measured submission as an independent upper bound
        uint256 maximumRefund = tx.gasprice > GAS_RESERVE / usedGas ? GAS_RESERVE : usedGas * tx.gasprice;
        if (reward < COMPENSATION || reward > COMPENSATION + maximumRefund || (tx.gasprice != 0 && reward == COMPENSATION)) {
            failed[Check.Compensation] = true;
        }
        player.bond -= reward;
        credits[who] += reward;
    }

    // Attempt to resolve a complaint against the selected player's opening
    function actionResolve(uint8 id, bool correct) external {
        // Select the player by ID
        id %= uint8(actors.length);
        Player storage player = players[id];

        // Use the secret for a correct opening or flip every bit for an incorrect opening
        uint256 opening = correct ? player.secret : ~player.secret;
        // A resolution requires an outstanding complaint and the correct opening
        bool valid = player.challenged && correct;
        // Submit the resolution through the challenged actor
        if (!submit(id, abi.encodeCall(this.resolve, (opening)), 0, Phase.Resolve, valid, Check.Resolution)) return;
        // Record the correct opening and clear the challenge
        player.challenged = false;
        player.opening = opening;
    }

    // End the lottery round, check the winner, and model the prize or refunds
    function actionEnd() external {
        // Classify the round by its reveal count and unresolved complaints
        Check outcome = Check.Draw;
        if (order.length == 0) outcome = Check.Empty;
        else if (complaintCount() != 0) outcome = Check.Unresolved;

        // Submit the end action through the first actor
        if (!submit(0, abi.encodeCall(this.endLottery, ()), 0, Phase.End, true, outcome)) return;
        // Credit each player's remaining bond and clear it from the test model
        for (uint256 i = 0; i < players.length; i++) {
            credits[i] += players[i].bond;
            players[i].bond = 0;
        }

        // Expect the zero address when the round has no winner
        address expected;
        if (outcome != Check.Draw) {
            // Refund the entry fees to all committed players
            for (uint256 i = 0; i < players.length; i++) {
                if (players[i].committed) credits[i] += ENTRY;
            }
        } else {
            uint8 id = expectedWinnerId();
            credits[id] += fees;
            expected = address(actors[id]);
        }
        // Flag a mismatch between the actual and expected winner
        if (winner != expected) failed[outcome] = true;

        // Clear the model pot for the next round
        fees = 0;
        // Mark the model round inactive
        active = false;
    }

    // Withdraw the selected player's credit and check the ETH transfer
    function actionWithdraw(uint8 id) external {
        // Select the player by ID
        id %= uint8(actors.length);
        // Record the actor's balance before withdrawal
        uint256 beforeBalance = address(actors[id]).balance;

        // Withdrawals are allowed in every phase when credit is available
        bool valid = credits[id] != 0;
        // Submit the withdrawal through the selected actor
        if (!submit(id, abi.encodeCall(this.withdraw, ()), 0, currentPhase(), valid, Check.Withdrawal)) return;
        // The actor should receive their full modeled credit
        if (address(actors[id]).balance != beforeBalance + credits[id]) failed[Check.Withdrawal] = true;
        // Reset the credit for the actor after a successful withdrawal
        credits[id] = 0;
    }

    // Lottery properties

    function echidna_phase_windows() external view returns (bool) { return !failed[Check.Timing]; }
    function echidna_start_only_when_idle() external view returns (bool) { return !failed[Check.Start]; }
    function echidna_round_deadlines_match() external view returns (bool) {
        return !active || (
            startTime == started
                && revealTime == started + PERIOD
                && complainTime == started + 2 * PERIOD
                && resolveTime == started + 3 * PERIOD
                && endTime == started + 4 * PERIOD
        );
    }
    function echidna_one_commit_per_player() external view returns (bool) { return !failed[Check.Commit]; }
    function echidna_one_optimistic_reveal_per_committer() external view returns (bool) { return !failed[Check.Reveal]; }
    function echidna_only_valid_new_complaints() external view returns (bool) { return !failed[Check.Complaint]; }
    function echidna_only_correct_disputed_openings_resolve() external view returns (bool) { return !failed[Check.Resolution]; }
    function echidna_empty_round_closes_without_winner() external view returns (bool) { return !failed[Check.Empty]; }
    function echidna_unresolved_round_has_no_winner() external view returns (bool) { return !failed[Check.Unresolved]; }
    function echidna_winner_matches_sum_mod_n() external view returns (bool) { return !failed[Check.Draw]; }
    function echidna_reveal_count_matches_current_round() external view returns (bool) {
        return !active || revealed.length == order.length;
    }
    function echidna_reveal_order_matches_players() external view returns (bool) {
        if (!active) return true;
        if (revealed.length < order.length) return false;
        for (uint256 i = 0; i < order.length; i++) {
            if (revealed[i] != address(actors[order[i]])) return false;
        }
        return true;
    }
    function echidna_recorded_commitments_match_players() external view returns (bool) {
        if (!active) return true;
        for (uint256 i = 0; i < players.length; i++) {
            Player storage player = players[i];
            bytes32 expected = player.committed ? keccak256(abi.encode(player.secret)) : bytes32(0);
            if (participants[address(actors[i])].commitment != expected) return false;
        }
        return true;
    }
    function echidna_complaint_flags_match_players() external view returns (bool) {
        if (!active) return true;
        for (uint256 i = 0; i < players.length; i++) {
            if (participants[address(actors[i])].complained != players[i].challenged) return false;
        }
        return true;
    }
    function echidna_recorded_openings_match_players() external view returns (bool) {
        if (!active) return true;
        for (uint256 i = 0; i < players.length; i++) {
            if (participants[address(actors[i])].opening != players[i].opening) return false;
        }
        return true;
    }
    function echidna_complaint_count_matches_players() external view returns (bool) {
        return compCount == complaintCount();
    }
    function echidna_no_winner_during_active_round() external view returns (bool) {
        return !active || winner == address(0);
    }

    // Payment properties

    function echidna_protocol_and_payments() external view returns (bool) { return !failed[Check.Protocol]; }
    function echidna_complaint_compensation_and_gas() external view returns (bool) { return !failed[Check.Compensation]; }
    function echidna_withdrawals_pay_once() external view returns (bool) { return !failed[Check.Withdrawal]; }
    function echidna_pot_equals_entry_fees() external view returns (bool) { return pot == fees; }
    function echidna_individual_credits() external view returns (bool) {
        // Compare each actor's credit with the independent payment model
        for (uint256 i = 0; i < actors.length; i++) {
            if (credit[address(actors[i])] != credits[i]) return false;
        }
        return true;
    }
    function echidna_balance_covers_all_liabilities() external view returns (bool) {
        // The balance must equal outstanding entry fees, player credits, and remaining bonds
        uint256 expected = fees;
        for (uint256 i = 0; i < actors.length; i++) expected += credits[i] + players[i].bond;
        return address(this).balance == expected;
    }
}
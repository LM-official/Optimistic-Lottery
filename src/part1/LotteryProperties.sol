// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "./after/OptLotteryAFTER.sol";

contract LotteryActor {
    // The test harness calls the actor and receives the fuzzed lottery calls
    address private immutable lottery;

    constructor(address target) {
        lottery = target;
    }

    // Forward a fuzzed call to the lottery
    function execute(bytes calldata data, bool allowed) external {
        require(msg.sender == lottery);
        (bool accepted,) = lottery.call(data);
        // Revert on an unexpected outcome to roll back lottery state changes
        require(accepted == allowed);
    }
}

contract LotteryProperties is OptLottery {
    // Lottery phases tracked by the test model
    enum Phase { Idle, Commit, Reveal, Complain, Resolve, End }

    // Checks used to record Echidna failures
    enum Check { Timing, Start, Commit, Reveal, Complaint, Resolution, Empty, Unresolved, Draw }

    // Independent model of each player's commitment, opening, and complaint status
    struct Player {
        bool committed;
        bool opened;
        bool challenged;
        uint256 secret;
        uint256 opening;
    }

    // Echidna test parameters
    uint64 private constant PERIOD = 8;
    // Give each player a separate actor to fuzz calls from distinct addresses
    LotteryActor[3] private actors;
    Player[3] private players;
    uint8[] private order;
    // Failures persist across rounds
    mapping(Check => bool) private failed;
    uint64 private started;
    bool private active;

    // Set the phase duration and deploy an actor for each player
    constructor() OptLottery(PERIOD) {
        for (uint256 i = 0; i < actors.length; i++) {
            actors[i] = new LotteryActor(address(this));
        }
    }

    // Echidna helper functions

    // Derive the current phase from the time elapsed on the independent test clock
    function currentPhase() private view returns (Phase) {
        if (!active) return Phase.Idle;
        uint256 elapsed = block.timestamp - started;
        if (elapsed < PERIOD)       return Phase.Commit;
        if (elapsed < 2 * PERIOD)   return Phase.Reveal;
        if (elapsed < 3 * PERIOD)   return Phase.Complain;
        if (elapsed < 4 * PERIOD)   return Phase.Resolve;
        return Phase.End;
    }

    // Submit a fuzzed call through a player actor and record unexpected outcomes
    function submit(LotteryActor caller, bytes memory data, Phase phase, bool valid, Check check) private returns (bool) {
        // The current phase must match the action's phase
        bool timely = currentPhase() == phase;
        // The action should succeed only when it is timely and valid
        bool allowed = timely && valid;
        try caller.execute(data, allowed) {
            return allowed; // False for an expected rejection
        } catch {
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
    function expectedWinner() private view returns (address) {
        uint256 entrantCount = order.length;
        uint256 sum = 0;
        for (uint256 i = 0; i < entrantCount; i++) {
            // Reduce each opening modulo the revealer count before adding it to avoid overflow
            sum += players[order[i]].opening % entrantCount;
        }
        uint256 index = sum % entrantCount;
        return address(actors[order[index]]);
    }

    // Echidna actions

    // Start a new round and reset the test model
    function actionStart() external {
        // The first actor can start the lottery only when it is idle
        if (!submit(actors[0], abi.encodeCall(this.startLottery, ()), Phase.Idle, true, Check.Start)) return;
        // Clear the previous round's players and reveal order
        delete players;
        delete order;
        // Mark the model round active and record its start time
        active = true;
        started = uint64(block.timestamp);
    }

    // Submit a commitment for the selected player
    function actionCommit(uint8 id, uint256 secret) external {
        // Select the player by ID
        id %= uint8(actors.length);
        Player storage player = players[id];
        // Hash the fuzzed secret so the model can later supply a matching opening
        bytes32 commitment = keccak256(abi.encode(secret));
        bool valid = !player.committed;
        // Submit the commitment, expecting at most one successful commit per player
        if (!submit(actors[id], abi.encodeCall(this.commit, (commitment)), Phase.Commit, valid, Check.Commit)) return;
        // Record the player's commitment and secret
        player.committed = true;
        player.secret = secret;
    }

    // Submit an opening for the selected player
    function actionReveal(uint8 id, bool correct) external {
        // Select the player by ID
        id %= uint8(actors.length);
        Player storage player = players[id];

        // Use the secret for a correct opening or flip every bit for an incorrect opening
        uint256 opening = correct ? player.secret : ~player.secret;
        // The player must have a commitment that has yet to be opened
        bool valid = player.committed && !player.opened;
        // Submit the opening through the selected actor
        if (!submit(actors[id], abi.encodeCall(this.reveal, (opening)), Phase.Reveal, valid, Check.Reveal)) return;
        // Record the opening and track the player in reveal order
        player.opened = true;
        player.opening = opening;
        order.push(id);
    }

    // Have a player challenge an opening
    function actionComplain(uint8 who, uint8 id) external {
        // Select the challenged player by ID
        id %= uint8(actors.length);
        Player storage player = players[id];

        // A complaint requires an incorrect opening that has yet to be challenged
        bool valid = player.opened && !player.challenged && player.opening != player.secret;
        // Submit the complaint through the complaining actor
        if (!submit(actors[who % actors.length], abi.encodeCall(this.complain, (address(actors[id]))), Phase.Complain, valid, Check.Complaint)) return;
        // Mark the player's opening as challenged
        player.challenged = true;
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
        if (!submit(actors[id], abi.encodeCall(this.resolve, (opening)), Phase.Resolve, valid, Check.Resolution)) return;
        // Record the correct opening and clear the challenge
        player.opening = opening;
        player.challenged = false;
    }

    // End the lottery round and check the winner against the test model
    function actionEnd() external {
        // Classify the round by its reveal count and unresolved complaints
        Check outcome = Check.Draw;
        if (order.length == 0) outcome = Check.Empty;
        else if (complaintCount() != 0) outcome = Check.Unresolved;
        // Submit the end action through the first actor
        if (!submit(actors[0], abi.encodeCall(this.endLottery, ()), Phase.End, true, outcome)) return;
        // Mark the model round inactive
        active = false;
        // Expect the zero address when the round has no winner
        address expected = outcome == Check.Draw ? expectedWinner() : address(0);
        // Flag a mismatch between the actual and expected winner
        if (winner != expected) failed[outcome] = true;
    }

    // Lottery properties

    function echidna_phase_windows() external view returns (bool) { return !failed[Check.Timing]; }
    function echidna_start_only_when_idle() external view returns (bool) { return !failed[Check.Start]; }
    function echidna_round_deadlines_match() external view returns (bool) {
        return !active ||
            (startTime == started
            && revealTime == uint256(started) + PERIOD
            && complainTime == uint256(started) + 2 * PERIOD
            && resolveTime == uint256(started) + 3 * PERIOD
            && endTime == uint256(started) + 4 * PERIOD);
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
        for (uint8 id = 0; id < players.length; id++) {
            Player storage player = players[id];
            bytes32 expected = player.committed ? keccak256(abi.encode(player.secret)) : bytes32(0);
            if (participants[address(actors[id])].commitment != expected) return false;
        }
        return true;
    }
    function echidna_complaint_flags_match_players() external view returns (bool) {
        if (!active) return true;
        for (uint8 id = 0; id < players.length; id++) {
            if (participants[address(actors[id])].complained != players[id].challenged) return false;
        }
        return true;
    }
    function echidna_recorded_openings_match_players() external view returns (bool) {
        if (!active) return true;
        for (uint8 id = 0; id < players.length; id++) {
            Player storage player = players[id];
            if (participants[address(actors[id])].opening != player.opening) return false;
        }
        return true;
    }
    function echidna_complaint_count_matches_players() external view returns (bool) {
        return compCount == complaintCount();
    }
    function echidna_no_winner_during_active_round() external view returns (bool) {
        return !active || winner == address(0);
    }
}
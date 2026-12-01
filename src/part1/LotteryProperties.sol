pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

import "./before/OptLotteryBEFORE.sol";

contract LotteryActor {
    address private immutable lottery;

    constructor(address target) {
        lottery = target;
    }

    // Callback to lottery contract to execute a fuzzed call
    function execute(bytes calldata data, bool allowed) external {
        require(msg.sender == lottery);
        (bool accepted,) = lottery.call(data);
        
        // Function call outcome must match the expected allowance, otherwise the test fails 
        require(accepted == allowed);
    }
}

contract LotteryProperties is OptLottery {
    // Phases of lottery
    enum Phase { Idle, Commit, Reveal, Complain, Resolve, End }
    
    // Checks for each phase to track failures
    enum Check { Timing, Start, Commit, Reveal, Complaint, Resolution, Empty, Unresolved, Draw }

    // Independent model of each player's actions and expected complaint status
    struct Player {
        bool committed;
        bool opened;
        bool challenged;
        uint256 secret;
        uint256 opening;
    }

    // Echidna test parameters
    uint256 private constant PERIOD = 8;
    LotteryActor[3] private actors;
    Player[3] private players;
    uint8[] private order;
    mapping(Check => bool) private failed;
    uint256 private startedAt;
    bool private running;

    constructor() OptLottery(PERIOD) {
        // Every player is assigned to a separate actor contract to fuzz calls
        for (uint256 i = 0; i < actors.length; i++) {
            actors[i] = new LotteryActor(address(this));
        }
    }

    // Echidna helper functions

    // Returns the current phase of the lottery based on the elapsed time since it started
    function currentPhase() private view returns (Phase) {
        if (!running) return Phase.Idle;
        uint256 elapsed = block.timestamp - startedAt;
        if (elapsed < PERIOD)       return Phase.Commit;
        if (elapsed < 2 * PERIOD)   return Phase.Reveal;
        if (elapsed < 3 * PERIOD)   return Phase.Complain;
        if (elapsed < 4 * PERIOD)   return Phase.Resolve;
        return Phase.End;
    }

    // Checks if submit is allowed based on the current phase and validity
    function submit(LotteryActor caller, bytes memory data, Phase phase, bool valid, Check check) private returns (bool) {
        // Determine if the action is timely based on the current phase
        bool timely = currentPhase() == phase;
        // Both timely and valid must be true for the action to be allowed
        bool allowed = timely && valid;
        try caller.execute(data, allowed) {
            return allowed;
        } catch {
            // If the action was not allowed, mark the corresponding check as failed
            if (!timely && phase != Phase.Idle) check = Check.Timing;
            failed[check] = true;
            return false;
        }
    }
    
    // End the lottery round, determining the outcome based on the number of complaints and the expected winner
    function complaintCount() private view returns (uint256) {
        // Count the players being challenged
        uint256 count = 0;
        for (uint256 i = 0; i < players.length; i++) {
            if (players[i].challenged) count++;
        }
        return count;
    }

    // The winner's index is the sum of the openings modulo the entrant count
    function expectedWinner() private view returns (address) {
        // Applying the forumla to obtain the expected winner
        uint256 entrantCount = order.length;
        uint256 sum = 0;
        for (uint256 i = 0; i < entrantCount; i++) {
            // Applying the modulo at each step to avoid overflow [(x % n + y % n) % n <==> (x + y) % n]
            sum += players[order[i]].opening % entrantCount;
        }
        // Finding the winner's index
        uint256 index = sum % entrantCount;
        return address(actors[order[index]]);
    }

    // Echidna actions

    // Start a new round of the lottery, resetting state and marking it as running
    function actionStart() external {
        if (!submit(actors[0], abi.encodeCall(this.startLottery, ()), Phase.Idle, true, Check.Start)) return;
        // Reset the state for a new round of the lottery
        delete players;
        delete order;

        // Mark the lottery as running and record the start time
        running = true;
        startedAt = block.timestamp;
    }

    // Commit a secret for a player, generating a commitment and recording the secret
    function actionCommit(uint8 id, uint256 secret) external {
        // Choosing the player
        id %= uint8(actors.length);
        Player storage player = players[id];
        // Generate a matching commitment from the fuzzed secret so valid reveals are reachable
        bytes32 commitment = keccak256(abi.encode(secret));
        if (submit(actors[id], abi.encodeCall(this.commit, (commitment)), Phase.Commit, !player.committed, Check.Commit)) {
            // Record the player's commitment and secret number
            player.committed = true;
            player.secret = secret;
        }
    }

    // Reveal a player's secret, marking them as opened and adding them to the order of reveals
    function actionReveal(uint8 id, bool correct) external {
        // Choosing the player
        id %= uint8(actors.length);
        Player storage player = players[id];
        
        // Choosing if use the correct secret or an incorrect one for the reveal (~secret: flips all bits)
        uint256 value = correct ? player.secret : ~player.secret;
        bool valid = player.committed && !player.opened;
        if (submit(actors[id], abi.encodeCall(this.reveal, (value)), Phase.Reveal, valid, Check.Reveal)) {
            // Record the player's opening and mark them as opened, adding them to the order of reveals
            player.opened = true;
            player.opening = value;
            order.push(id);
        }
    }

    // Complain about a player's reveal, marking them as challenged if the complaint is valid and accepted
    function actionComplain(uint8 who, uint8 id) external {
        // Choosing the player
        id %= uint8(actors.length);
        Player storage player = players[id];

        // Check if the complaint is valid: the player must have opened, not been challenged, and the opening must differ from the secret
        bool valid = player.opened && !player.challenged && player.opening != player.secret;
        if (submit(actors[who % actors.length], abi.encodeCall(this.complain, (address(actors[id]))), Phase.Complain, valid, Check.Complaint)) {
            // Mark the player as challenged if the complaint was valid and accepted
            player.challenged = true;
        }
    }

    // Resolve a player's challenge, marking them as resolved and recording the correct opening if the resolution is valid and accepted
    function actionResolve(uint8 id, bool correct) external {
        // Choosing the player
        id %= uint8(actors.length);
        Player storage player = players[id];
        
        // Choosing if use the correct secret or an incorrect one for the resolution (~secret: flips all bits)
        uint256 value = correct ? player.secret : ~player.secret;
        bool valid = player.challenged && correct;
        if (submit(actors[id], abi.encodeCall(this.resolve, (value)), Phase.Resolve, valid, Check.Resolution)) {
            // Record the player's opening and mark them as resolved if the resolution was valid and accepted
            player.opening = value;
            player.challenged = false;
        }
    }

    // End the lottery round, determining the outcome based on the number of complaints and the expected winner
    function actionEnd() external {
        // Determining the outcome
        Check outcome = Check.Draw;
        if (order.length == 0) outcome = Check.Empty;
        else if (complaintCount() != 0) outcome = Check.Unresolved;
        if (submit(actors[0], abi.encodeCall(this.endLottery, ()), Phase.End, true, outcome)) {
            // Lottery is marked as ended and check if the winner matches the expected outcome
            running = false;
            address expected = outcome == Check.Draw ? expectedWinner() : address(0);
            if (winner != expected) failed[outcome] = true;
        }
    }

    // Echidna properties

    function echidna_phase_windows() external view returns (bool) { return !failed[Check.Timing]; }
    function echidna_start_only_when_idle() external view returns (bool) { return !failed[Check.Start]; }
    function echidna_round_deadlines_match() external view returns (bool) {
        return !running || 
            (startTime == startedAt 
            && revealTime == startedAt + PERIOD
            && complainTime == startedAt + 2 * PERIOD && resolveTime == startedAt + 3 * PERIOD
            && endTime == startedAt + 4 * PERIOD);
    }
    function echidna_one_commit_per_player() external view returns (bool) { return !failed[Check.Commit]; }
    function echidna_one_optimistic_reveal_per_committer() external view returns (bool) { return !failed[Check.Reveal]; }
    function echidna_only_valid_new_complaints() external view returns (bool) { return !failed[Check.Complaint]; }
    function echidna_only_correct_disputed_openings_resolve() external view returns (bool) { return !failed[Check.Resolution]; }
    function echidna_empty_round_closes_without_winner() external view returns (bool) { return !failed[Check.Empty]; }
    function echidna_unresolved_round_has_no_winner() external view returns (bool) { return !failed[Check.Unresolved]; }
    function echidna_winner_matches_sum_mod_n() external view returns (bool) { return !failed[Check.Draw]; }
    function echidna_reveal_count_matches_current_round() external view returns (bool) {
        return !running || revealed.length == order.length;
    }
    function echidna_reveal_order_matches_players() external view returns (bool) {
        if (!running) return true;
        if (revealed.length < order.length) return false;
        for (uint256 i = 0; i < order.length; i++) {
            if (revealed[i] != address(actors[order[i]])) return false;
        }
        return true;
    }
    function echidna_recorded_commitments_match_players() external view returns (bool) {
        if (!running) return true;
        for (uint8 id = 0; id < players.length; id++) {
            Player storage player = players[id];
            bytes32 expected = player.committed ? keccak256(abi.encode(player.secret)) : bytes32(0);
            if (commits[address(actors[id])] != expected) return false;
        }
        return true;
    }
    function echidna_complaint_flags_match_players() external view returns (bool) {
        if (!running) return true;
        for (uint8 id = 0; id < players.length; id++) {
            if (complaints[address(actors[id])] != players[id].challenged) return false;
        }
        return true;
    }
    function echidna_recorded_openings_match_players() external view returns (bool) {
        if (!running) return true;
        for (uint8 id = 0; id < players.length; id++) {
            Player storage player = players[id];
            if (reveals[address(actors[id])] != player.opening) return false;
        }
        return true;
    }
    function echidna_complaint_count_matches_players() external view returns (bool) {
        return compCount == complaintCount();
    }
    function echidna_no_winner_during_active_round() external view returns (bool) {
        return !running || winner == address(0);
    }
}
# OptLotteryAFTER.sol — Corrected Lottery: Beginner's Guide and Security Fixes
This guide explains the corrected `OptLottery` smart contract, compares it with `OptLotteryBEFORE.sol`, and describes how `LotteryProperties.sol` tests the corrected implementation with Echidna. The emphasis is on understanding both the Solidity code and the reasons for the security corrections.

**Source and scope.** The contract and test harness discussed here are the supplied `OptLotteryAFTER.sol` and `LotteryProperties.sol`. All source excerpts use these files. The original vulnerable implementation is `OptLotteryBEFORE.sol`. No Solidity code has been modified, compiled or fuzzed for this guide. Experimental observations are separated from explanations based on source inspection.

## 1. What the corrected lottery does
The contract implements an **optimistic commit–reveal protocol**. Participants commit to numbers by submitting hashes, reveal their numbers later, and can challenge incorrect revelations. A challenged participant has an opportunity to correct their opening. At the end, the lottery either selects a winner or terminates without one.

The word *optimistic* means that revelations are initially accepted without checking their hashes. The protocol expects incorrect openings to be challenged during the complaint phase.

This smart contract selects an Ethereum address, not a financial prize. It does not collect entry fees, hold a prize pool or transfer ETH. Starting and ending rounds are open to any caller who satisfies the relevant state and time conditions.

```text
Idle -- startLottery() --> Commit --> Reveal --> Complain --> Resolve --> End
  ^                         +0s       +8s       +16s         +24s       +32s
  |                                                                      |
  +---------------------------- endLottery() ---------------------------+
```

The seconds shown are the eight-second testing period, not a fixed deployment requirement. A round stays active until somebody calls `endLottery()` successfully. Time passing changes which operations are allowed, but does not automatically execute a function.

### 1.1 Main corrections compared with BEFORE
| Problem in BEFORE | Correction in AFTER |
|---|---|
| Actions could occur while idle or after their phase | Explicit `active` state and half-open time windows enforced by `during` |
| Commitments could be overwritten | `Participant.committed` prevents a second commitment |
| Revelations could be submitted without commitments or repeated | `Participant.committed` and `Participant.opened` enforce eligibility and uniqueness |
| Invalid and duplicate complaints could be accepted | Check `opened`, `complained` and the commitment hash |
| Invalid resolutions could return successfully; complaint counter could be decremented incorrectly | Require an outstanding complaint and a matching opening |
| Empty rounds failed with modulo zero | Only calculate a winner if `count > 0` |
| Outstanding complaints did not prevent winner declaration | Require `compCount == 0` for the draw |
| Summing large openings could overflow | Use `addmod` to accumulate modulo the entrant count |
| Old data affected subsequent rounds | Track every committer and delete their `Participant` record on the next start |
| The previous winner remained during the next round | Reset `winner` to `address(0)` |
| Zero-length phases were possible | Require a positive period |

The protocol still uses the sum of openings modulo the number of revealers. The corrections enforce participation, timing, state isolation and arithmetic safety rather than replacing that algorithm.

## 2. Compiler, contract and state variables (lines 1–25)
```solidity
pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

contract OptLottery {
    // Declaration of state variables
    struct Participant {
        bytes32 commitment;
        uint256 opening;
        bool committed;
        bool opened;
        bool complained;
    }
    mapping(address => Participant) internal participants;
    address[] private committers; // Used for clearing the previous round
    address[] internal revealed;  // Used for computing the winner
    uint256 internal compCount;   // Number of complaints in the current round

    uint64 internal immutable period;
    uint64 internal startTime;
    uint64 internal revealTime;
    uint64 internal complainTime;
    uint64 internal resolveTime;
    uint64 internal endTime;
    address internal winner;
    bool private active;
```

`pragma solidity ^0.8.22;` permits compatible Solidity 0.8.x compiler versions starting at 0.8.22. The SPDX comment declares licensing metadata. The contract is named `OptLottery` even though its filename is `OptLotteryAFTER.sol`; the harness inherits that contract name.

### 2.1 The `Participant` struct
A `struct` groups related values into one custom type. Instead of storing commitments, openings and complaint flags in unrelated mappings as in BEFORE, the corrected contract uses a single mapping from an address to a `Participant` record.

| Field | Type | Meaning | Default |
|---|---|---|---|
| `commitment` | `bytes32` | Hash submitted in Commit | All-zero bytes |
| `opening` | `uint256` | Most recently accepted opening for the round | `0` |
| `committed` | `bool` | Whether the address submitted a commitment | `false` |
| `opened` | `bool` | Whether the address revealed | `false` |
| `complained` | `bool` | Whether a complaint against the address is outstanding | `false` |

For example, `participants[alice].opening` reads Alice's recorded number. Each address has its own record. Unwritten addresses behave as if all fields were initialized to the defaults above.

The explicit Boolean fields matter. A revealed number may legitimately be zero, and `commit(bytes32 y)` accepts even the all-zero byte string. Testing only whether the numeric value or hash is zero would not reliably determine whether a participant has taken an action.

The struct also simplifies cleanup: `delete participants[player]` resets the whole record, including all three flags. In Solidity's normal storage layout, the two full-width fields occupy separate slots and the three consecutive Boolean fields can share a slot. That is a storage-packing opportunity; the actual gas cost depends on the operations and compiler settings. This guide does not claim measured gas savings.

### 2.2 Why both `committers` and `revealed` exist
| State variable | Purpose |
|---|---|
| `participants` | One record per participant address |
| `committers` | All addresses that committed, including those who never revealed |
| `revealed` | Addresses that revealed, in their actual revelation order |
| `compCount` | Number of currently unresolved complaints |

Imagine Alice, Bob and Carol all commit. Only Carol and Alice reveal, in that order.

```text
committers = [Alice, Bob, Carol]
revealed   = [Carol, Alice]
```

Only Carol and Alice are eligible for the draw. But Bob's participant data must also be cleared before a new round. Solidity mappings do not maintain a list of their keys that can be iterated automatically. `committers` supplies the list of records to delete; `revealed` supplies the ordered list of candidates.

### 2.3 Round data and the `uint64` type
| Variable | Type | Purpose |
|---|---|---|
| `period` | `uint64 immutable` | Duration of each timed phase in seconds |
| `startTime` | `uint64` | Start of Commit |
| `revealTime` | `uint64` | Start of Reveal |
| `complainTime` | `uint64` | Start of Complain |
| `resolveTime` | `uint64` | Start of Resolve |
| `endTime` | `uint64` | Earliest allowed finalization |
| `winner` | `address` | Selected address or zero address |
| `active` | `bool` | Whether a round has started but not ended |

A `uint64` is an unsigned integer with 64 bits, ranging from 0 to `2^64 - 1` (18,446,744,073,709,551,615). A `uint256` has 256 bits. Timestamps ordinarily fit comfortably into 64 bits; the smaller type permits consecutive timestamp fields to share storage slots. Four `uint64` values fit in one 32-byte slot. `period` is immutable, so it is not an ordinary mutable storage variable. The openings and complaint count remain `uint256`.

Using a smaller type requires careful conversion and arithmetic. `block.timestamp` is a `uint256`, so `startLottery()` explicitly checks its range before casting. Each subsequent `uint64` addition is checked by Solidity 0.8.x; an excessively large duration can still cause the start transaction to revert. The constructor does not prove that every possible future schedule fits.

`internal` fields are accessible to derived contracts, including `LotteryProperties`. `private` fields are accessible in Solidity only within the declaring contract. Neither visibility modifier makes data secret on a public blockchain. `immutable` means the period is fixed after construction.

The harness keeps its own `running` flag instead of reading the private `active` flag. Its model is deliberately independent of the implementation.

## 3. Constructor (lines 27–31)
```solidity
    // Initialize the contract with the duration of each phase
    constructor(uint64 p) {
        require(p > 0);
        period = p;
    }
```

A constructor executes once when the contract is deployed. The parameter `p` is the duration of a phase, in seconds. The constructor requires `p > 0` and stores it in the immutable `period` field. Solidity initializes the other state variables to their default values; the contract starts inactive and without a winner.

BEFORE accepted a duration of zero, causing all phase deadlines to coincide. Requiring a positive duration prevents this degenerate configuration. With `p = 8`, each of the four timed phases lasts eight simulated seconds. The End interval begins 32 seconds after start and has no upper time bound.

Note that the constructor takes a `uint64`, not a `uint256`. A caller supplying a duration must respect the narrower type. The harness uses `uint64 private constant PERIOD = 8` and passes it to `OptLottery(PERIOD)`.

## 4. The `during` modifier — enforcing phase windows (lines 33–37)
```solidity
    // Each phase starts at its first timestamp and ends when the next phase begins
    modifier during(uint64 begin, uint64 end) {
        require(active && block.timestamp >= begin && block.timestamp < end);
        _; // Continue execution of the function body
    }
```

A `modifier` is reusable code that can run before or after a function body. Here `require` must succeed before the placeholder `_` executes the decorated function body.

The check combines three conditions with logical AND (`&&`): the round must be active, the current block timestamp must be at least `begin`, and the timestamp must be strictly less than `end`.

If any condition fails, Solidity reverts the call. A half-open interval `[begin, end)` includes the beginning but excludes the ending timestamp. This avoids overlapping adjacent phases.

### 4.1 Why BEFORE was insufficient
```solidity
// BEFORE: commit checks only a lower bound
require(block.timestamp >= startTime);
```

That condition alone cannot prevent a commitment after the commitment phase; it also succeeds when `startTime` is zero and the lottery is idle. Similar lower-bound-only checks existed in the other phase functions.

AFTER requires an active round and both boundaries. This directly addresses the timing failure `echidna_phase_windows`.

### 4.2 Timeline with the testing period
| Phase | Relative time | Permitted operation |
|---|---|---|
| Idle | No active round | `startLottery()` |
| Commit | 0 ≤ elapsed < 8 | `commit()` |
| Reveal | 8 ≤ elapsed < 16 | `reveal()` |
| Complain | 16 ≤ elapsed < 24 | `complain()` |
| Resolve | 24 ≤ elapsed < 32 | `resolve()` |
| End | elapsed ≥ 32 | `endLottery()` |

At exactly 8 seconds, commitments stop and revelations begin. At exactly 32 seconds, resolutions stop and finalization becomes legal. These are timestamp conditions, not real-time timers embedded in the contract.

## 5. `startLottery()` — clean initialization (lines 39–65)
```solidity
    // Anyone can start a new lottery when the previous round has ended or before the first round
    function startLottery() public {
        require(!active);
        // Clear the previous round for every user who committed, including those who never revealed
        for (uint256 i = 0; i < committers.length; i++) {
            address player = committers[i];
            delete participants[player];
        }
        delete committers;
        delete revealed;
        compCount = 0;
        winner = address(0); // default winner address (dummy player)

        // Users can send their commitments from this time
        // Ensure that the current timestamp fits in a uint64 to avoid overflow
        require(block.timestamp <= type(uint64).max);
        startTime = uint64(block.timestamp);
        // From revealTime, users can reveal their values
        revealTime = startTime + period;
        // From complainTime, users can complain about an incorrect opening
        complainTime = revealTime + period;
        // From resolveTime, challenged users can provide the correct opening
        resolveTime = complainTime + period;
        // The lottery can close at this time
        endTime = resolveTime + period;
        active = true;
    }
```

### 5.1 Prevent overlapping rounds
`require(!active)` rejects the start if a round has not ended. This also prevents someone from interrupting an active round after its time windows expire but before it is finalized. There is no access-control check for a particular address: any caller may start an idle round.

BEFORE used `startTime == 0` as an idle sentinel. The corrected contract instead explicitly represents the state with `active`. It can retain the old timestamps while idle without permitting old-round actions.

### 5.2 Remove every participant from the previous round
The loop visits the addresses in `committers`. For each address, `delete participants[player]` resets the whole struct to its default values. The `delete` keyword does not erase historical blockchain transactions; it resets the contract's current state.

The arrays are then emptied, the complaint count is reset, and `winner` becomes the zero address. The cleanup happens when a new round starts, not at the moment the old round ends. This allows the previous result to remain stored while idle.

BEFORE reset only three timestamps when ending the lottery. Its commitment, opening and complaint mappings, reveal array, counter and winner were retained. Starting again could therefore use old values. AFTER removes all current-round records, even for participants who never revealed. Every address that can legitimately acquire a participant record first enters `committers` through `commit()`; the later functions require the corresponding earlier state.

If any part of `startLottery()` fails, the transaction reverts, including any cleanup already attempted. A failed start cannot leave a partially cleared round through ordinary EVM revert behavior.

### 5.3 Calculate deadlines without silent narrowing
The timestamp guard `require(block.timestamp <= type(uint64).max)` checks that the current timestamp is representable before `uint64(block.timestamp)` converts it. The explicit downcast would otherwise discard high bits. `type(uint64).max` is the maximum representable value for the type.

The following additions compute successive phase start times. Since the variables and period are `uint64`, checked arithmetic rejects an overflow. The period is positive, so any successfully created schedule has strictly increasing boundaries. Finally, `active = true` opens the round.

For `startTime = 1000` and `period = 8`, the resulting deadlines are 1008, 1016, 1024 and 1032. This is the schedule checked independently by `echidna_round_deadlines_match`.

## 6. `commit()` — one commitment per participant (lines 67–76)
```solidity
    // A user can send one commitment per round
    function commit(bytes32 y) public during(startTime, revealTime) {
        Participant storage player = participants[msg.sender];
        // Can commit only once per round
        require(!player.committed);
        // Update commmit status variables
        player.committed = true;
        player.commitment = y;
        committers.push(msg.sender); 
    }
```

The input `y` is a 32-byte commitment. A participant usually computes it off-chain using the same encoding and hash as the contract:
```solidity
bytes32 commitment = keccak256(abi.encode(secret));
```

`msg.sender` identifies the immediate caller. `Participant storage player` is a reference to the participant's record in persistent contract storage. Assigning `player.committed` or `player.commitment` updates the mapping entry itself, not a temporary copy.

The `during` modifier restricts the call to Commit. `require(!player.committed)` prevents overwriting the first commitment, even if a repeated call submits the exact same hash. Once accepted, the flag is set, the hash is stored, and the sender is added to `committers` for eventual cleanup.

BEFORE assigned `commits[msg.sender] = y` after checking only the start time. That allowed repeated assignments. AFTER rejects the second call before changing the record. The test property `echidna_one_commit_per_player` checks whether such a call is incorrectly accepted.

The contract does not prove that a participant knows a preimage of the submitted hash. It accepts arbitrary `bytes32` input. The test harness generates commitments from known numbers so both matching and nonmatching openings are reachable.

## 7. `reveal()` — enforce eligibility while preserving optimism (lines 78–86)
```solidity
    // A user who sent a commitment can reveal a value once. Its hash is checked only if someone complains
    function reveal(uint256 rev) public during(revealTime, complainTime) {
        Participant storage player = participants[msg.sender];
        // Can reveal only if committed and not yet opened
        require(player.committed && !player.opened);
        player.opened = true;
        player.opening = rev;
        revealed.push(msg.sender);
    }
```

The function is only available during Reveal. Its `require` means that the sender must have committed and must not already have opened. On success it marks the sender opened, records `rev`, and appends the address to the ordered reveal array.

BEFORE appended the caller without checking either eligibility or duplication. An address could appear repeatedly or join without committing. AFTER ensures one entry per committed address. The independent model checks both acceptance and the resulting list of participants.

### 7.1 Why there is no immediate hash verification
A conventional commit–reveal design might check `keccak256(abi.encode(rev))` against the commitment during `reveal()`. This contract deliberately does not. Accepting a potentially incorrect opening is an intended part of the optimistic protocol, not an omitted fix. The comparison happens in `complain()`.

The property `echidna_one_optimistic_reveal_per_committer` therefore expects the first reveal from a committed participant to succeed even if the opening is incorrect. A wrong opening that nobody challenges may still be included in the draw. That limitation is important when reasoning about fairness.

## 8. `complain()` — validate challenges (lines 88–97)
```solidity
    // Any user can challenge an incorrect opening. Each opening can be challenged only once
    function complain(address usr) public during(complainTime, resolveTime) {
        Participant storage player = participants[usr];
        // Can complain only if the user opened and has not been complained yet
        require(player.opened && !player.complained);
        // Verify that the opening is incorrect by comparing the hash of the revealed value with the commitment
        require(keccak256(abi.encode(player.opening)) != player.commitment);
        player.complained = true;
        compCount++;
    }
```

Unlike `commit()` and `reveal()`, this function accesses `participants[usr]`, where `usr` is the target of the complaint. The caller does not need to be that target or even a participant.

Three conditions are enforced before updating state:
1. The target must already have revealed (`player.opened`).
2. The target must not already have an outstanding complaint (`!player.complained`).
3. The hash of the recorded opening must differ from the commitment.

`abi.encode` converts the `uint256` opening into ABI-encoded bytes. `keccak256` computes a 32-byte hash. `!=` checks that the hashes differ. If they match, the complaint is invalid and reverts.

A valid complaint sets the target's `complained` flag and increments `compCount`. Because a second complaint is rejected, the count tracks outstanding challenged participants, not the number of attempted complaint transactions.

### 8.1 The empty conditional bug in BEFORE
```solidity
if (keccak256(abi.encode(rev))!=commits[usr]) {}
  complaints[usr] = true;
  compCount++;
```

The curly braces contain no instructions. The two following statements are outside the `if` and run regardless of the comparison result. AFTER replaces this structure with `require`, so invalid complaints cannot reach the updates. It also checks the target actually revealed and was not already challenged. These changes address `echidna_only_valid_new_complaints` and support the complaint consistency properties.

## 9. `resolve()` — only correct challenged openings (lines 99–109)
```solidity
    // The user whose opening was challenged can clear the complaint by providing the correct value
    function resolve(uint256 rev) public during(resolveTime, endTime) {
        Participant storage player = participants[msg.sender];
        // The user can resolve only if they have been complained about
        require(player.complained);
        // Verify that the provided value matches the commitment
        require(keccak256(abi.encode(rev)) == player.commitment);
        player.opening = rev;
        player.complained = false;
        compCount--;
    }
```

Only the challenged address can resolve its own complaint: the record is chosen using `msg.sender`. During Resolve, the first `require` checks the outstanding complaint and the second checks that the newly supplied opening hashes to the original commitment.

If the checks succeed, the function replaces the opening with the valid number, clears `complained`, and decreases the complaint counter by one. The participant stays in the same position in `revealed`; a resolution is not an additional revelation.

In BEFORE a correct-looking hash was sufficient to enter the update block, even if the caller did not have an outstanding complaint. It could incorrectly decrement the counter, or revert with arithmetic underflow if the count was zero. In addition, an incorrect hash could return successfully without updating anything. The test model expects invalid calls to revert rather than merely do nothing.

AFTER requires a genuine complaint before decrementing the counter. Given the invariant that `compCount` equals the number of flagged records, `player.complained == true` implies at least one outstanding complaint, and the subtraction is safe. A second resolution fails because the flag has already been cleared. This addresses `echidna_only_correct_disputed_openings_resolve` and the counter/flag/opening consistency requirements.

## 10. `endLottery()` — safe finalization and winner calculation (lines 111–129)
```solidity
    // Close the lottery. An empty round or a round with unresolved complaints ends without a winner
    function endLottery() public {
        // The lottery can be closed only if it is active and the end time has been reached
        require(active && block.timestamp >= endTime);
        uint256 count = revealed.length; // Player count based on revealed values
        
        // If there are revealed values and no unresolved complaints, compute the winner
        // Else the winner remains the default address (dummy player)
        if (count > 0 && compCount == 0) {
            uint256 index = 0;
            // Add the openings modulo the number of revealers to avoid overflow
            for (uint256 i = 0; i < count; i++) {
                index = addmod(index, participants[revealed[i]].opening, count); // += value % mod
            }
            // Getting the winner based on the sum of revealed values modulo the number of revealers
            winner = revealed[index];
        }
        active = false;
    }
```

### 10.1 Finalization is legal only during End
`require(active && block.timestamp >= endTime)` rejects finalization when idle or before the deadline. Once the function succeeds, `active = false` closes the round. Repeated finalization is rejected until another round is started and reaches its deadline.

### 10.2 Three possible outcomes
| Condition | Result |
|---|---|
| `revealed.length == 0` | Close without a winner |
| At least one revelation and `compCount > 0` | Close without a winner |
| At least one revelation and `compCount == 0` | Compute and store the winner |

The winner remains `address(0)` in the first two cases because it was reset by `startLottery()` and is assigned only in the successful draw branch. Note the contract does not revert merely because complaints remain; it closes normally without a winner, as the harness requires.

BEFORE always evaluated `total % revealed.length`. With an empty reveal array, modulo zero reverts and the round cannot end through that call. BEFORE also ignored outstanding complaints despite its explanatory comment. The corrected conditional prevents both issues. It supports the properties `echidna_empty_round_closes_without_winner` and `echidna_unresolved_round_has_no_winner`.

### 10.3 Arithmetic safety with `addmod`
If there are `n` revealers and their openings are `x0, x1, ..., x(n-1)`, the intended winner index is:
```text
index = (x0 + x1 + ... + x(n-1)) % n
winner = revealed[index]
```

BEFORE accumulated the complete sum in a `uint256`. Solidity 0.8.x checks additions for overflow, so two large openings can make the transaction revert even though the final remainder is representable.

AFTER uses the Solidity built-in `addmod(a, b, m)`, which computes `(a + b) % m` using mathematical precision for the addition, without overflowing at 256 bits. The modulus must be nonzero; the `count > 0` condition guarantees it here.

The mathematical identity is:
```text
(a + b) mod n = ((a mod n) + (b mod n)) mod n
```

For three openings `[10, 21, 8]`, the intermediate indices are `1`, `1`, `0`. The complete sum is 39; `39 % 3` is also zero. The first revealing address wins in both methods.

A boundary example: with two participants whose openings are `type(uint256).max` and `1`, the full sum is `2^256`, too large for a `uint256`. `addmod` first obtains `1` and then `0` modulo 2. The result is a valid index. The earlier formula is preserved while its intermediate overflow is avoided.

The independent oracle in the harness uses a different modular computation, reducing each term before summing. The two methods are mathematically equivalent for the tested domain. The corresponding property is `echidna_winner_matches_sum_mod_n`.

### 10.4 What is not cleared at finalization
The participant records, arrays, complaint flags and deadlines remain stored while idle. The next `startLottery()` clears them. This is intentional for the supplied code and compatible with the model, which retains its records until the next accepted start. The complaint count may be nonzero while idle following an unresolved round; it is reset at the next start.

## 11. Complete worked example
Suppose Alice, Bob and Carol commit to 10, 21 and 8. Each initially submits `keccak256(abi.encode(secret))` rather than the number itself. Assume the three hashes match those intended secrets.

| Elapsed time | Action | Result |
|---:|---|---|
| 0 s | Start round | State cleared, active becomes true |
| 1 s | Alice commits to 10 | Alice's commitment stored |
| 2 s | Bob commits to 21 | Bob's commitment stored |
| 3 s | Carol commits to 8 | Carol's commitment stored |
| 8 s | Carol reveals 8 | `revealed = [Carol]` |
| 9 s | Alice reveals 10 | `revealed = [Carol, Alice]` |
| 10 s | Bob reveals 99 (incorrect) | `revealed = [Carol, Alice, Bob]` |
| 16 s | Alice complains about Bob | Bob flagged; `compCount = 1` |
| 24 s | Bob resolves with 21 | Opening corrected; `compCount = 0` |
| 32 s | End round | Draw succeeds; active becomes false |

The final sum is `8 + 10 + 21 = 39`, and `39 % 3 = 0`. Carol wins because Carol is at index zero in revelation order. Commitment order and actor ID do not determine the index.

If Bob never resolves the complaint, the finalization still succeeds but the winner is the zero address. If nobody complains about Bob's incorrect opening, the optimistic protocol may use 99 in the calculation. The contract does not automatically validate every opening.

If Alice tries to commit twice, reveal twice, or resolve without an outstanding complaint, her call reverts. The same applies to a correct action attempted outside its phase.

## 12. How `LotteryProperties.sol` tests AFTER
The harness contains two contracts, 3 simulated participants, 6 fuzzing actions, 4 helper functions and 17 Boolean properties. It uses model-based testing: an independent representation of the expected lottery state is compared with the inherited implementation.

```solidity
pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

import "./after/OptLotteryAFTER.sol";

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
    uint64 private constant PERIOD = 8;
    LotteryActor[3] private actors;
    Player[3] private players;
    uint8[] private order;
    mapping(Check => bool) private failed;
    uint64 private startedAt;
    bool private running;

    constructor() OptLottery(PERIOD) {
        // Every player is assigned to a separate actor contract to fuzz calls
        for (uint256 i = 0; i < actors.length; i++) {
            actors[i] = new LotteryActor(address(this));
        }
    }
```

The import is `./after/OptLotteryAFTER.sol`. The contract declared in that file is `OptLottery`; the test contract is `LotteryProperties is OptLottery`. The harness can read the inherited internal fields, but not the implementation's private `active` and `committers` fields. The `Player` struct is separate from the contract's `Participant` struct. The model stores secrets because it generates commitments and openings itself; the real contract does not store the unrevealed secret.

`PERIOD` and `startedAt` are `uint64`. The model uses `block.timestamp - startedAt` in a `uint256` elapsed-time calculation. After the accepted start, `startedAt = uint64(block.timestamp)` records the model's start. The implementation itself has already checked that timestamp is representable.

### 12.1 Actors, action acceptance and rollback
Echidna calls one of the `action...` wrappers. The wrapper calculates whether the action should be allowed and passes ABI-encoded calldata to a `LotteryActor`. Each actor is a distinct address, allowing the implementation to distinguish callers using `msg.sender`.

The actor performs a low-level call (`lottery.call(data)`) and checks `accepted == allowed`. If an invalid call succeeds or a valid call fails, the actor reverts. `submit` catches this failure and sets the relevant `failed` flag. Unexpected acceptance is rolled back along with the nested call's effects, so the model need not adopt an invalid state. The sticky failure flag remains visible to a Boolean property.

```solidity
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
            return allowed; // true
        } catch {
            // If the action was not allowed, mark the corresponding check as failed
            if (!timely && phase != Phase.Idle) check = Check.Timing;
            failed[check] = true;
            return false;
        }
    }
```

`currentPhase()` uses the independent model's `running` flag and `startedAt`, not the implementation's deadlines. This lets the harness detect incorrect timing rather than repeating an implementation error in the oracle.

`submit()` combines the expected phase with action-specific validity. A wrong-phase mismatch normally becomes `Check.Timing`; start mismatches are assigned to `Check.Start`. A correctly rejected invalid action returns false without setting a failure flag; an accepted valid action returns true and permits a model update. The catch may also capture failures other than an explicit acceptance mismatch.

### 12.2 The six fuzzing actions
| Wrapper | Expected rule and model update |
|---|---|
| `actionStart()` | Only while idle; clear `players` and `order`, set `running`, record `startedAt` |
| `actionCommit(uint8,uint256)` | Only in Commit and not previously committed; derive a hash from the secret, record the secret and flag |
| `actionReveal(uint8,bool)` | Only in Reveal, committed and not opened; choose original secret or bitwise complement, record opening and order |
| `actionComplain(uint8,uint8)` | Only in Complain; target has opened incorrectly and has no existing challenge; set `challenged` |
| `actionResolve(uint8,bool)` | Only in Resolve, challenged and correct; replace opening and clear challenge |
| `actionEnd()` | Only in End; classify the outcome and check expected winner or zero address |

The numeric actor ID is reduced modulo three, so arbitrary fuzzed IDs select one of the three actors. The Boolean choice for revelations and resolutions produces either the model secret or `~secret`. The bitwise NOT operator flips all 256 bits, producing a different number. This explores both correct and incorrect openings without needing to guess a cryptographic preimage.

### 12.3 Independent finalization oracle
```solidity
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
```

`complaintCount()` counts the number of challenged players independently of `compCount`. `expectedWinner()` uses each opening modulo the entrant count, then takes the sum modulo that count. At most three distinct players appear in the model order, so each reduced term is at most two and the sum cannot overflow. The helper is called only for a nonempty draw with no outstanding model complaints.

`actionEnd()` compares the resulting inherited `winner` with the expected address. A revert on a valid end is also recorded as a mismatch. This means the winner property can detect inability to finalize as well as a wrong winner.

### 12.4 Checks against the participant struct
The harness reads the real values through `participants[address(actors[id])]`. The model uses its own `players[id]`. For instance, the commitment property compares the actual hash to the hash computed from the model secret or zero when no commitment exists. The following excerpts show the exact implementation of the three struct-based consistency checks:
```solidity
    function echidna_recorded_commitments_match_players() external view returns (bool) {
        if (!running) return true;
        for (uint8 id = 0; id < players.length; id++) {
            Player storage player = players[id];
            bytes32 expected = player.committed ? keccak256(abi.encode(player.secret)) : bytes32(0);
            if (participants[address(actors[id])].commitment != expected) return false;
        }
        return true;
    }
    function echidna_complaint_flags_match_players() external view returns (bool) {
        if (!running) return true;
        for (uint8 id = 0; id < players.length; id++) {
            if (participants[address(actors[id])].complained != players[id].challenged) return false;
        }
        return true;
    }
    function echidna_recorded_openings_match_players() external view returns (bool) {
        if (!running) return true;
        for (uint8 id = 0; id < players.length; id++) {
            Player storage player = players[id];
            if (participants[address(actors[id])].opening != player.opening) return false;
        }
        return true;
    }
```

The first property compares `.commitment`, the second `.complained`, and the third `.opening`. These checks apply while a round is active. The model's `challenged` corresponds to the implementation's `complained`. The test does not directly compare every `.committed` or `.opened` flag, but it tests the behavior that depends on those flags and checks the resulting arrays and recorded values.

### 12.5 Deadline arithmetic in the oracle
```solidity
    function echidna_round_deadlines_match() external view returns (bool) {
        return !running || 
            (startTime == startedAt 
            && revealTime == uint256(startedAt) + PERIOD
            && complainTime == uint256(startedAt) + 2 * PERIOD && resolveTime == uint256(startedAt) + 3 * PERIOD
            && endTime == uint256(startedAt) + 4 * PERIOD);
    }
```

The model's `startedAt` is a `uint64`, but it is widened to `uint256` before adding the expected offsets. Widening preserves the value and gives the oracle a larger arithmetic range for these comparisons. This is distinct from the contract's checked `uint64` deadline arithmetic. The test period is fixed at eight, so the intermediate multiplications by 2, 3 and 4 are safe. The property is skipped while idle, since old timestamps are allowed to remain stored.

## 13. All 17 properties and the corrections they test
The table lists the exact property names in `LotteryProperties.sol`, their purpose and the code responsible for meeting the model's requirement. The column labeled BEFORE records the statuses visible in the supplied baseline experiment. It does not claim that the current harness can compile directly against BEFORE: the current import and `Participant` accesses target AFTER.

| Property | BEFORE observed | What AFTER is designed to enforce |
|---|---|---|
| `echidna_phase_windows` | Failed | `active` and both phase boundaries; End checks its own lower bound |
| `echidna_start_only_when_idle` | Passing | `require(!active)` and `active = false` on end |
| `echidna_round_deadlines_match` | Passing | Correct successive deadline calculation with checked arithmetic |
| `echidna_one_commit_per_player` | Failed | `!player.committed` |
| `echidna_one_optimistic_reveal_per_committer` | Failed | `player.committed && !player.opened`; no immediate hash check |
| `echidna_only_valid_new_complaints` | Failed | Existing opening, no outstanding complaint, nonmatching hash |
| `echidna_only_correct_disputed_openings_resolve` | Failed | Outstanding complaint and matching hash |
| `echidna_empty_round_closes_without_winner` | Failed | `count > 0` gates the draw, not termination |
| `echidna_unresolved_round_has_no_winner` | Failed | `compCount == 0` gates the draw |
| `echidna_winner_matches_sum_mod_n` | Failed | `addmod` and correct ordered array selection |
| `echidna_reveal_count_matches_current_round` | Failed | One reveal per player; empty array at new start |
| `echidna_reveal_order_matches_players` | Failed | Append each eligible revealer once and clear the old array |
| `echidna_recorded_commitments_match_players` | Failed | Store the hash once, delete all previous participant records |
| `echidna_complaint_flags_match_players` | Failed | Valid complaints, correct resolutions and new-round cleanup |
| `echidna_recorded_openings_match_players` | Failed | Store and correct openings; clear stale records |
| `echidna_complaint_count_matches_players` | Failed | Increment/decrement only with corresponding flag transitions; reset on start |
| `echidna_no_winner_during_active_round` | Failed | Reset winner on start; declare winner only at finalization |

The 17 properties include nine sticky acceptance/outcome checks and eight direct consistency checks. Some state checks deliberately return true while idle. The reveal-order check only verifies that the model list is a matching prefix of the actual list; the separate reveal-count check rules out extra trailing entries. The complaint-count property is evaluated even while idle.

## 14. Echidna campaign results and execution
### 14.1 Observed results supplied with the project
The Echidna TUI screenshots report the following BEFORE and AFTER outcomes. These are transcriptions of the displayed campaigns, not results produced by this document. The screenshots do not include source hashes or a full configuration dump; therefore, the exact source inputs and all run settings cannot be independently established from the screenshots alone. No fresh campaign has been run on the supplied files for this guide.

| Statistic | BEFORE | AFTER |
|---|---:|---:|
| Echidna version | 2.4.0 | 2.4.0 |
| Total calls | 100,000 / 100,000 | 100,000 / 100,000 |
| Configured workers shown | 4 | 4 |
| Unique instructions | 4,537 | 5,120 |
| Unique code hashes | 2 | 2 |
| Corpus size | 9 sequences | 9 sequences |
| Passing properties | 2 | 17 |
| Failed properties | 15 | 0 |
| Seed | `3350935653804281808` | `2837218959386558704` |

All 17 named properties are displayed as passing in the AFTER screenshot. That means no counterexample was reported for them in the displayed campaign. The BEFORE screenshots demonstrate violations of 15 properties, not necessarily 15 independent underlying bugs: stale state, for example, can cause several different checks to fail. The campaigns use different random seeds; instruction counts are absolute executed instruction counts, not comparable percentages of total coverage. Passing tests do not prove complete security.

### 14.2 Running the supplied harness interactively
The import in the test file fixes the location of the target relative to `LotteryProperties.sol`. For instance, the following project layout matches it:
```text
project-root/
└── part1/
    ├── LotteryProperties.sol
    ├── echidna.yaml
    └── after/
        └── OptLotteryAFTER.sol
```

Use the filenames and directory above to satisfy the relative import. The original BEFORE source can be retained separately for comparison. The current harness is compiled against AFTER and is not drop-in compatible with BEFORE's separate mappings. Do not change the import to BEFORE and assume that the struct-based properties still compile.

Use the existing macOS environment (or set it up if necessary):
```bash
brew install uv
brew install echidna
uv venv --python 3.14 .venv
source .venv/bin/activate
uv pip install solc-select
solc-select use 0.8.22 --always-install
solc --version
echidna --version
```

The compatible compiler is pinned for reproducibility. The same six wrapper signatures are used in the YAML allowlist:
```yaml
testMode: property
testLimit: 100000
seqLen: 100
shrinkLimit: 5000
stopOnFail: false
coverage: true
maxTimeDelay: 4
allContracts: false
filterBlacklist: false
filterFunctions:
  - "LotteryProperties.actionStart()"
  - "LotteryProperties.actionCommit(uint8,uint256)"
  - "LotteryProperties.actionReveal(uint8,bool)"
  - "LotteryProperties.actionComplain(uint8,uint8)"
  - "LotteryProperties.actionResolve(uint8,bool)"
  - "LotteryProperties.actionEnd()"
```

This is the recommended configuration from the project, consistent with the supplied harness's 6 signatures. The allowlist prevents Echidna from directly calling inherited lottery functions and changing real state without updating the model. The short delay encourages exploration of the 8-second phases. It does not guarantee every boundary will be reached.

From the project root, run:
```bash
source .venv/bin/activate
echidna part1/LotteryProperties.sol --contract LotteryProperties --config part1/echidna.yaml
```

The interactive interface is used with no explicit output format, pipe or redirection. Results are viewed directly in the terminal. The command is guidance, not an executed test in this document.

## 15. Remaining assumptions and limitations
The corrections address the identified implementation problems, but several protocol and testing limitations remain:
- **Optimistic verification:** an incorrect opening can remain unchallenged. A valid complaint proves a mismatch, but the absence of complaints does not prove every opening is correct.
- **Withholding and strategic behavior:** committing does not force a participant to reveal. A participant who can predict the effect of revealing or withholding may influence the outcome or cause cancellation. Hashing alone does not provide unbiased randomness.
- **Public data:** commitments hide high-entropy secrets only under cryptographic assumptions; small or predictable secrets can be guessed. The protocol does not add a separate salt or round identifier to the commitment format.
- **Gas and liveness:** `startLottery()` loops over all prior committers and `endLottery()` loops over all revealers. The arrays have no fixed bound. Very large rounds can exceed the gas budget and make cleanup or finalization impractical. 3 actors do not establish scalability.
- **Timestamp range:** the positive `uint64` duration and timestamp guard do not guarantee that all future deadlines fit. Checked overflow reverts rather than silently wrapping, but an impractically large duration could prevent a successful start. The harness fixes the period at 8 and does not fuzz constructor inputs or near-maximum timestamps.
- **No automatic execution:** anyone may start or finalize, but a transaction is still required. There is no keeper or scheduler in this source.
- **No ETH or prize logic:** the recorded winner is not automatically paid. Financial safety properties are outside this contract's scope.
- **Limited observation:** the harness checks only 3 model actors, matching generated hashes, and correct/complement openings. It does not directly inspect all private state or test arbitrary raw commitments. Some invalid calls are rolled back by the actor before later actions can explore their consequences.
- **Fuzzing is not formal verification:** passing properties provide evidence about explored sequences. They do not prove all possible input sequences, network behaviors or security assumptions.

## 16. Solidity syntax reference and conclusion
| Syntax | Meaning in this application |
|---|---|
| `struct Participant` | Groups one participant's related state |
| `mapping(address => Participant)` | Associates an address with its own record |
| `Participant storage player` | Mutable reference to persistent storage |
| `player.opened` | Accesses a struct field |
| `delete participants[player]` | Resets the entire mapped record |
| `uint64` / `uint256` | Unsigned integers with different widths |
| `type(uint64).max` | Largest representable 64-bit unsigned integer |
| `uint64(block.timestamp)` | Explicit narrowing conversion after a range check |
| `uint256(startedAt)` | Widening conversion in the oracle |
| `immutable` | Constructor-assigned value fixed after deployment |
| `internal` / `private` | Solidity-level accessibility of state |
| `modifier` / `_` | Reusable guard and location of function body |
| `require` | Rejects an operation and reverts on a false condition |
| `msg.sender` | Immediate caller, used to identify a participant |
| `block.timestamp` | Timestamp of the executing block |
| `keccak256(abi.encode(...))` | Computes a commitment or checks an opening |
| `addmod(a,b,m)` | Overflow-safe modular addition |
| `address(0)` | Zero address used as the no-winner sentinel |
| `.push()` / `.length` | Append to an array or read its size |
| `try` / `catch` | Record unexpected actor failures in the harness |
| `abi.encodeCall` | Type-checked encoding of lottery calls |
| `~secret` | Bitwise complement used to generate a wrong opening |

The corrected lottery enforces round timing, participant eligibility, one-time actions and complaint validity. It isolates consecutive rounds using a single participant-record mapping and committer tracking. It handles empty and unresolved rounds without selecting a winner, and uses modular arithmetic to avoid overflow during valid draws. The model-based harness tests those rules independently through its 17 properties. These corrections establish a stronger implementation of the specified optimistic protocol, not a guarantee of absolute fairness or security.

### Source material
- `OptLotteryBEFORE.sol`: original vulnerable lottery implementation.
- `OptLotteryAFTER.sol`: supplied corrected contract, 130 source lines.
- `LotteryProperties.sol`: supplied test harness, 256 source lines.
- User-supplied Echidna terminal screenshots: observed campaign results.
- [Solidity documentation](https://docs.soliditylang.org/en/stable/) and [Echidna configuration reference](https://secure-contracts.com/program-analysis/echidna/configuration.html): reference links for language and tool usage.
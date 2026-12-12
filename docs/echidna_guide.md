# Echidna and `LotteryProperties.sol` — Beginner's Guide
Echidna tested 17 properties against the original lottery in the Part 1 baseline campaign. Sections 14–15 record the observed results, counterexamples and terminal screenshots. [Original lottery contract](../src/part1/before/OptLotteryBEFORE.sol)

## 1. Setup on macOS
Open Terminal and change to the project root.

```bash
brew install uv
brew install echidna
uv venv --python 3.14 .venv
source .venv/bin/activate
uv pip install solc-select
solc-select use latest --always-install
```

| Command | What it does |
|---|---|
| `brew install uv` | Installs the Python environment/package manager. |
| `brew install echidna` | Installs the smart contract fuzzer and its Homebrew dependencies. |
| `uv venv --python 3.14 .venv` | Creates an isolated Python 3.14 environment in `.venv`; uv can acquire the requested Python version if necessary. |
| `source .venv/bin/activate` | Activates the environment so its executables are found first. |
| `uv pip install solc-select` | Installs the Solidity compiler version manager in that environment. |
| `solc-select use latest --always-install` | Selects and, if necessary, installs the latest compiler available to solc-select. |

### 1.1 Use a consistent Solidity compiler
Both lottery contracts and the harness declare `pragma solidity ^0.8.22;`. A compiler from 0.8.22 up to (but excluding) 0.9.0 is compatible with that pragma, although a newer compiler may generate instructions that an older Echidna version cannot execute. For a reproducible experiment, use the same compatible compiler for both campaigns. A conservative option is to select 0.8.22 explicitly after the setup above:
```bash
solc-select use 0.8.22 --always-install
solc --version
echidna --version
command -v solc
command -v echidna
```

The `latest` command is included, but pinning 0.8.22 avoids comparing results obtained with different compiler versions. If installing 3.14 causes a Python dependency compatibility problem, a Python 3.12 virtual environment is a possible fallback; Solidity's compiler version is independent of the Python version. In a new terminal, reactivate the environment before running tests.

### 1.2 Project hierarchy
The relevant Part 1 files are arranged as follows.
```text
project-root/
└── src/
    └── part1/
        ├── LotteryProperties.sol
        ├── echidna.yaml
        ├── after/
        │   ├── OptLotteryAFTER.sol
        │   └── 1.png
        └── before/
            ├── OptLotteryBEFORE.sol
            ├── 1.png
            ├── 2.png
            ├── 3.png
            └── 4.png
```

The setup creates `.venv/` locally at the project root. The repository includes [`src/part1/echidna.yaml`](../src/part1/echidna.yaml), described in section 13. The campaigns display their results directly in the interactive terminal interface.

The BEFORE campaign used a version of the harness that read the original contract’s separate mappings. The code excerpts in this guide illustrate the same properties using the checked-in harness, which targets the corrected contract. [Current harness](../src/part1/LotteryProperties.sol)

The AFTER guide includes the command to run the checked-in harness and the results from the repaired contract. [AFTER campaign and run instructions](lottery_after_guide.md#14-echidna-campaign-results-and-execution)

Part 2 uses a separate harness with funded actors and checks for complaint rewards, settlement credits and withdrawals. [Part 2 Echidna guide](echidna_part2_guide.md)

---

## 2. What Echidna is and what a property means
Echidna is a smart contract fuzzer: it generates inputs and sequences of calls, executes them in a simulated EVM, and searches for violations of expected behavior. No real Ethereum account, ETH payment, or mainnet deployment is needed for this harness.

A **unit test** might choose specific inputs, for example Alice commits twice. A **property** describes something that should hold for all the explored inputs, for example each participant should be allowed to commit at most once in a round. A stateful fuzzer tries many sequences rather than just 1 predetermined case.

In Echidna's property mode, zero-argument Boolean functions whose names begin with `echidna_` express the checks. `true` means the check currently holds; `false` is a violation. Echidna can report a sequence of calls that falsifies a property and attempt to shrink that sequence. A passing fuzz campaign is evidence, not proof of correctness.

The test file contains:
- 2 contracts: `LotteryActor` and `LotteryProperties`.
- 6 public fuzzing actions, named `actionStart`, `actionCommit`, `actionReveal`, `actionComplain`, `actionResolve`, `actionEnd`.
- 4 private helpers: `currentPhase`, `submit`, `complaintCount`, `expectedWinner`.
- 17 Boolean Echidna properties.
- 3 simulated participants.

## 3. Test architecture: real contract versus reference model
The harness is model-based: it maintains its own representation of what should happen and compares that with what the tested implementation actually does.

```text
                    Echidna
                       |
               actionCommit(...)
                       |
               LotteryProperties
                  /          \
       expected model         LotteryActor
       players, order              |
       running, failed        low-level call
                  \          /
               inherited OptLottery
             participants, revealed, ...
                       |
                echidna_* checks
```

The expected state is separate from the inherited lottery state, although both live within the same deployed harness contract. The model updates only when an operation was expected to succeed and actually succeeded. A mismatch is recorded or exposed by comparing the state. This is the central design idea of the file.

### 3.1 Compiler, import and inheritance (lines 1–4, 23)
```solidity
pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

import "./after/OptLotteryAFTER.sol";
```

`pragma` selects compatible compiler versions. The SPDX comment describes licensing metadata. `import` brings the corrected contract into the compilation. At line 23, `contract LotteryProperties is OptLottery {` inherits the parent's functions and can access internal state such as `participants`, `revealed`, `compCount`, timestamps and `winner`.

## 4. `LotteryActor`: simulating different blockchain users (lines 6–21)
```solidity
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
```

A Solidity call's `msg.sender` is the immediate caller. If the harness always called the lottery directly through the same address, it would not realistically distinguish several users. Each actor is a separate deployed contract with its own address. The lottery therefore sees different `msg.sender` values.

- `address private immutable lottery`: records the harness/lottery address. `immutable` means it is fixed after construction.
- `constructor(address target)`: stores that address when an actor is created.
- `execute(bytes calldata data, bool allowed)`: receives encoded call data and the model's expectation.
- `require(msg.sender == lottery)`: only the designated harness can instruct the actor.
- `(bool accepted,) = lottery.call(data)`: sends the encoded call to the lottery; the first return value is the low-level success flag and the unused second return value is the returned bytes.
- `require(accepted == allowed)`: reverts the actor call if actual success differs from expected success.

| Expected `allowed` | Actual `accepted` | Actor behavior |
|---|---|---|
| true | true | Returns normally: valid success. |
| false | false | Returns normally: valid rejection. |
| true | false | Reverts: unexpected failure. |
| false | true | Reverts: unexpected acceptance; changes made inside that actor call are rolled back. |

A low-level call returning `true` only says that the call completed without reverting; it does not prove that the correct state changes happened. This is why the direct state-comparison properties are also needed.

The final `require` is crucial: if the target unexpectedly accepts an invalid operation, reverting the actor call also reverses its nested lottery changes. The enclosing harness catches that revert and sets a failure flag. This preserves the model for subsequent steps, but also means that this particular harness does not explore downstream effects of those rolled-back invalid changes.

## 5. State and initialization of `LotteryProperties` (lines 23–55)
```solidity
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
    uint64 private startedAt;
    bool private running;

    // Set the phase duration and deploy an actor for each player
    constructor() OptLottery(PERIOD) {
        for (uint256 i = 0; i < actors.length; i++) {
            actors[i] = new LotteryActor(address(this));
        }
    }
```

### 5.1 Enums and reference player
`enum Phase` contains the 6 possible model states: `Idle`, `Commit`, `Reveal`, `Complain`, `Resolve`, `End`. An enum gives descriptive names to a limited set of values.

`enum Check` names the 9 categories of action/outcome mismatches. It is the key type of the `failed` mapping.

| `Player` field | Meaning in the independent model |
|---|---|
| `committed` | Player has submitted a commitment in this round. |
| `opened` | Player has revealed an opening in this round. |
| `challenged` | A complaint against this player is outstanding. |
| `secret` | Original number used to construct the commitment. |
| `opening` | Number currently recorded as the player's revealed value. |

A `struct` groups these fields into 1 logical object. `secret` and `opening` can differ because this is an optimistic lottery: incorrect revelations are initially allowed and may be challenged later.

### 5.2 Model state variables
| Variable | Meaning |
|---|---|
| `PERIOD = 8` | Duration in seconds of each of the 4 timed phases; constant for testing. |
| `actors` | Fixed-size array of 3 actor contract references. |
| `players` | Fixed-size array of 3 corresponding model records. |
| `order` | Dynamic array of player IDs in accepted revelation order. |
| `failed` | Mapping from a `Check` category to a Boolean failure flag. Unset flags default to `false`. |
| `startedAt` | Timestamp of the latest accepted round start in the model. |
| `running` | Whether the model regards a round as active. |

The constructor calls the base constructor with `OptLottery(PERIOD)` so that the implementation receives the same eight-second period. The `for` loop deploys 3 actors via `new LotteryActor(address(this))` and stores them at IDs 0, 1, 2. `address(this)` is the address of the deployed harness. The short period makes simulated transitions easier to explore; it is not a recommendation for a real lottery.

`failed` is never cleared by `actionStart`. Once recorded in a particular execution sequence, a mismatch stays visible to the relevant property; model player data, in contrast, is reset for a new round.

## 6. Helper: `currentPhase()` (lines 60–68)
```solidity
function currentPhase() private view returns (Phase) {
    if (!running) return Phase.Idle;
    uint256 elapsed = block.timestamp - startedAt;
    if (elapsed < PERIOD)       return Phase.Commit;
    if (elapsed < 2 * PERIOD)   return Phase.Reveal;
    if (elapsed < 3 * PERIOD)   return Phase.Complain;
    if (elapsed < 4 * PERIOD)   return Phase.Resolve;
    return Phase.End;
}
```

The model calculates its phase using its own `running` flag and `startedAt`. Using the implementation's deadlines as the reference could hide a timing bug.

Let `t` be the timestamp recorded at the successful start of a round.

| Timestamp | Elapsed seconds | Expected phase |
|---|---:|---|
| Before a round or after a model round ends | — | Idle |
| `t` through `t + 7` | 0–7 | Commit |
| `t + 8` through `t + 15` | 8–15 | Reveal |
| `t + 16` through `t + 23` | 16–23 | Complain |
| `t + 24` through `t + 31` | 24–31 | Resolve |
| `t + 32` and later | 32+ | End |

The comparisons use `<`, not `<=`. At precisely 8 elapsed seconds the phase changes from Commit to Reveal. End does not have another eight-second upper boundary: it continues until a successful end action marks the model idle.

`block.timestamp` is simulated chain time during fuzzing. The test does not need to sleep for 8 real-world seconds. Echidna's timestamp-delay configuration controls exploration of these windows.

## 7. Helper: `submit()` (lines 71–84)
```solidity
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
```

This is the common entry point used by all 6 actions.

| Parameter | Meaning |
|---|---|
| `caller` | Which actor will perform the underlying call. |
| `data` | Encoded lottery function name and arguments. |
| `phase` | Phase in which the operation should be allowed. |
| `valid` | Additional action-specific conditions, supplied by the wrapper. |
| `check` | Category to mark if expected and actual acceptance differ. |

1. `timely` checks that the current model phase equals the required phase.
2. `allowed = timely && valid` is true only if both requirements hold.
3. `try caller.execute(data, allowed)` attempts the actor call.
4. If the actor returns normally, `submit` returns `allowed`. It can return **false** even if execution reached the `try` branch, because a correctly rejected invalid action also returns normally from the actor.
5. If the actor reverts, the `catch` block records the mismatch. Wrong-phase operations other than starting a round are classified as `Check.Timing`; otherwise the supplied category remains. The helper returns false so the wrapper does not update the model.

Example: a second commitment in the correct phase has `timely = true` but `valid = false`, so it should be rejected. If the real `commit` accepts it, `execute` reverts the nested changes, `submit` catches the revert, and `failed[Check.Commit]` becomes true.

Note that `catch` catches any failure from the actor call, not only the explicit acceptance mismatch. Unexpected execution problems can also result in a recorded failure.

## 8. The 6 fuzzing actions
Actions generate transactions. Properties check their consequences. Echidna chooses the action arguments and sequence; the harness translates those choices into calls to the inherited lottery. `abi.encodeCall(this.commit, (commitment))`, for example, produces type-checked ABI calldata for a call to `commit(bytes32)`. It does not itself execute the function.

### 8.1 `actionStart()` (lines 110–119)
```solidity
function actionStart() external {
    // The first actor can start the lottery only when it is idle
    if (!submit(actors[0], abi.encodeCall(this.startLottery, ()), Phase.Idle, true, Check.Start)) return;
    // Clear the previous round's players and reveal order
    delete players;
    delete order;
    // Mark the model round active and record its start time
    running = true;
    startedAt = uint64(block.timestamp);
}
```

Uses actor 0 to call `startLottery()`. Expected phase: Idle; no further validity condition. If `submit` returns false, the wrapper stops. Otherwise `delete players` resets every fixed-array player field to its default and `delete order` empties the dynamic array. The model records the current timestamp and becomes active. This does not itself clear the inherited lottery's participant storage. The properties check whether that storage agrees with the fresh model.

### 8.2 `actionCommit(uint8 id, uint256 secret)` (lines 122–133)
```solidity
function actionCommit(uint8 id, uint256 secret) external {
    // Select the player by ID
    id %= uint8(actors.length);
    Player storage player = players[id];
    // Hash the fuzzed secret so the model can later supply a matching opening
    bytes32 commitment = keccak256(abi.encode(secret));
    // Submit the commitment, expecting at most one successful commit per player
    if (!submit(actors[id], abi.encodeCall(this.commit, (commitment)), Phase.Commit, !player.committed, Check.Commit)) return;
    // Record the player's commitment and secret
    player.committed = true;
    player.secret = secret;
}
```

Echidna chooses the ID and the secret. `id %= uint8(actors.length)` reduces any ID to 0, 1 or 2 (e.g. 8 becomes 2). `Player storage player` is a reference to the model's stored record, so assignments modify it permanently. `keccak256(abi.encode(secret))` creates a commitment matching the chosen secret. The expected phase is Commit, and the player must not already have committed. On expected success, the model sets `committed` and saves the secret. This construction allows Echidna to generate matching openings rather than trying to guess a cryptographic preimage.

### 8.3 `actionReveal(uint8 id, bool correct)` (lines 136–151)
```solidity
function actionReveal(uint8 id, bool correct) external {
    // Select the player by ID
    id %= uint8(actors.length);
    Player storage player = players[id];

    // Use the secret for a correct opening or flip every bit for an incorrect opening
    uint256 value = correct ? player.secret : ~player.secret;
    // The player must have a commitment that has yet to be opened
    bool valid = player.committed && !player.opened;
    // Submit the opening through the selected actor
    if (!submit(actors[id], abi.encodeCall(this.reveal, (value)), Phase.Reveal, valid, Check.Reveal)) return;
    // Record the opening and track the player in reveal order
    player.opened = true;
    player.opening = value;
    order.push(id);
}
```

The Boolean `correct` controls which opening is generated. The ternary expression `correct ? player.secret : ~player.secret` selects the original secret or its bitwise complement. For a 256-bit unsigned value, `~x` flips all 256 bits and equals `type(uint256).max - x`; it always differs from `x`. The model accepts a revelation during Reveal if the player committed and has not already opened, even if the opening is incorrect. This is intentional optimistic behavior. On success the model records the opening and appends the ID to `order`.

### 8.4 `actionComplain(uint8 who, uint8 id)` (lines 154–165)
```solidity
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
```

`who` is the complaining actor and `id` is the target of the complaint. Both are reduced to available actor indices; they can even identify the same actor. The complaint is expected to succeed only during Complain, and only if the target has opened, has no existing challenge, and the recorded opening differs from the original secret. The actual call receives the target actor's address, not its numeric ID. On success, the model sets `challenged = true`. The harness uses the secret equality check as its independent oracle for generated commitments.

### 8.5 `actionResolve(uint8 id, bool correct)` (lines 168–182)
```solidity
function actionResolve(uint8 id, bool correct) external {
    // Select the player by ID
    id %= uint8(actors.length);
    Player storage player = players[id];

    // Use the secret for a correct opening or flip every bit for an incorrect opening
    uint256 value = correct ? player.secret : ~player.secret;
    // A resolution requires an outstanding complaint and the correct opening
    bool valid = player.challenged && correct;
    // Submit the resolution through the challenged actor
    if (!submit(actors[id], abi.encodeCall(this.resolve, (value)), Phase.Resolve, valid, Check.Resolution)) return;
    // Record the correct opening and clear the challenge
    player.opening = value;
    player.challenged = false;
}
```

Chooses an actor and either its original secret or the complement. The model expects success during Resolve only when the actor has an outstanding challenge and supplies the correct secret. On success it replaces `opening` with the correct number and clears `challenged`. Note a specification choice: an invalid resolution is expected to revert, not just return normally without changing state. The original implementation can return normally for an unmatched hash, so the harness may report a mismatch even when no storage was modified by that call.

### 8.6 `actionEnd()` (lines 185–198)
```solidity
function actionEnd() external {
    // Classify the round by its reveal count and unresolved complaints
    Check outcome = Check.Draw;
    if (order.length == 0) outcome = Check.Empty;
    else if (complaintCount() != 0) outcome = Check.Unresolved;
    // Submit the end action through the first actor
    if (!submit(actors[0], abi.encodeCall(this.endLottery, ()), Phase.End, true, outcome)) return;
    // Mark the model round inactive
    running = false;
    // Expect the zero address when the round has no winner
    address expected = outcome == Check.Draw ? expectedWinner() : address(0);
    // Flag a mismatch between the actual and expected winner
    if (winner != expected) failed[outcome] = true;
}
```

The model determines the expected outcome before calling `endLottery()` through actor 0.

| Condition | Check category | Expected winner |
|---|---|---|
| No entries in `order` | Empty | `address(0)` |
| Entries exist but at least 1 outstanding complaint | Unresolved | `address(0)` |
| Entries exist and no outstanding complaints | Draw | Address computed by `expectedWinner()` |

All 3 outcomes are expected to allow the round to close during End. An unexpected revert is recorded through `submit`; if the call succeeds, `running` becomes false and the actual `winner` is compared with the expected address. The harness does not explicitly check every inherited field at end; several checks are guarded by `running`, and other residual state can become visible in the next round.

## 9. Helpers for finalization
### 9.1 `complaintCount()` (lines 87–93)
```solidity
function complaintCount() private view returns (uint256) {
    uint256 count = 0;
    for (uint256 i = 0; i < players.length; i++) {
        if (players[i].challenged) count++;
    }
    return count;
}
```

Loops through the 3 model records and counts outstanding challenges. This independent count is compared with the inherited `compCount`; it also determines whether finalization should declare a winner. It counts challenged players, not the total number of complaint transactions.

### 9.2 `expectedWinner()` (lines 96–105)
```solidity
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
```

Let `n = order.length`. The intended winner index is `(opening_0 + ... + opening_(n-1)) % n`. To avoid overflowing when adding large uint256 values, the model adds each opening modulo `n`, then applies modulo `n` to the final sum. This is mathematically equivalent. Since there are at most 3 distinct model entrants, each term is at most 2 and the accumulation is small. This helper is called only for `Check.Draw`, so `n` is nonzero. `order[index]` selects the player ID at the computed position, and `actors[...]` converts it to the relevant participant address.

Example: revelation order `[2, 0, 1]`, openings `[10, 4, 8]`. The total is 22; `22 % 3 = 1`, so the winner is player ID 0, not player ID 1. The index refers to a position in the revelation order.

## 10. All 17 Echidna properties, explained
Each function below is a Boolean check. Some return `!failed[Check.X]` (no mismatch recorded in that category). Others inspect the actual inherited storage and compare it with model state. The excerpts preserve the existing code.

### 10.1 Phase windows (line 202)
```solidity
function echidna_phase_windows() external view returns (bool) { return !failed[Check.Timing]; }
```

Checks that no unexpected acceptance or rejection of an action is classified as a timing mismatch. The wrong-phase start case is deliberately classified under Start instead. Missing upper bounds or accepting actions while idle in the original implementation can trigger this flag. It relies on exploring relevant phases.

### 10.2 Start only when idle (line 203)
```solidity
function echidna_start_only_when_idle() external view returns (bool) { return !failed[Check.Start]; }
```

Checks that a start call succeeds when idle and fails when already running, according to the model. A second start during an active round is an example of a forbidden call.

### 10.3 Round deadlines match (lines 204–210)
```solidity
function echidna_round_deadlines_match() external view returns (bool) {
    return !running ||
        (startTime == startedAt
        && revealTime == uint256(startedAt) + PERIOD
        && complainTime == uint256(startedAt) + 2 * PERIOD && resolveTime == uint256(startedAt) + 3 * PERIOD
        && endTime == uint256(startedAt) + 4 * PERIOD);
}
```

While the model is active, the property widens `startedAt` to `uint256` and compares all 5 inherited timestamps with the expected schedule at offsets of 0, 8, 16, 24 and 32 seconds. If idle, it returns true without checking the timestamps. The phase-window property checks whether operations enforce the deadlines.

### 10.4 1 commitment per player (line 211)
```solidity
function echidna_one_commit_per_player() external view returns (bool) { return !failed[Check.Commit]; }
```

Checks for acceptance mismatches classified as Commit. For example, 2 commits by the same actor during Commit should not both succeed; a valid first commitment should succeed.

### 10.5 1 optimistic reveal per committer (line 212)
```solidity
function echidna_one_optimistic_reveal_per_committer() external view returns (bool) { return !failed[Check.Reveal]; }
```

Checks for acceptance mismatches classified as Reveal. An actor must have committed and must not have revealed already. The actual opening may be wrong: the optimistic design allows a complaint later.

### 10.6 Only valid new complaints (line 213)
```solidity
function echidna_only_valid_new_complaints() external view returns (bool) { return !failed[Check.Complaint]; }
```

Checks for acceptance mismatches classified as Complaint. A complaint should target an existing incorrect opening without an outstanding challenge. The original empty `if` body makes its complaint updates unconditional after the timestamp check.

### 10.7 Only correct disputed openings resolve (line 214)
```solidity
function echidna_only_correct_disputed_openings_resolve() external view returns (bool) { return !failed[Check.Resolution]; }
```

Checks for acceptance mismatches classified as Resolution. The actor must be challenged and use the correct secret. Returning normally for an invalid opening counts as acceptance, even if nothing is changed.

### 10.8 Empty round closes without winner (line 215)
```solidity
function echidna_empty_round_closes_without_winner() external view returns (bool) { return !failed[Check.Empty]; }
```

A round with no recorded revelations must close normally with `winner == address(0)`. An unexpected revert also fails the check. The original implementation can attempt modulo 0 on an empty `revealed` array.

### 10.9 Unresolved round has no winner (line 216)
```solidity
function echidna_unresolved_round_has_no_winner() external view returns (bool) { return !failed[Check.Unresolved]; }
```

A round with revelations and at least 1 outstanding model complaint must close normally without a winner. The original `endLottery` does not check `compCount` before declaring the winner.

### 10.10 Winner matches sum modulo n (line 217)
```solidity
function echidna_winner_matches_sum_mod_n() external view returns (bool) { return !failed[Check.Draw]; }
```

A nonempty round without complaints must close successfully and select the address calculated by `expectedWinner`. A revert, including a possible checked arithmetic overflow in the real total, also counts as a mismatch. This is a formula check, not a proof of fairness.

### 10.11 Reveal count matches current round (lines 218–220)
```solidity
function echidna_reveal_count_matches_current_round() external view returns (bool) {
    return !running || revealed.length == order.length;
}
```

When active, compares the number of real revealed entries to the number of model entries in `order`. It can detect duplicates or residual entries from earlier rounds if those states are reached. It skips idle state.

### 10.12 Reveal order matches players (lines 221–228)
```solidity
function echidna_reveal_order_matches_players() external view returns (bool) {
    if (!running) return true;
    if (revealed.length < order.length) return false;
    for (uint256 i = 0; i < order.length; i++) {
        if (revealed[i] != address(actors[order[i]])) return false;
    }
    return true;
}
```

When active, checks the real array is at least as long as the model and compares corresponding actor addresses. Extra trailing entries alone are not rejected by this property; the separate count property checks exact length.

### 10.13 Recorded commitments match players (lines 229–237)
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
```

For each of the 3 actors during an active round, checks the inherited commitment against the hash of the model secret if committed, or `bytes32(0)` otherwise. Stale commitments in a new round may violate this check.

### 10.14 Complaint flags match players (lines 238–244)
```solidity
function echidna_complaint_flags_match_players() external view returns (bool) {
    if (!running) return true;
    for (uint8 id = 0; id < players.length; id++) {
        if (participants[address(actors[id])].complained != players[id].challenged) return false;
    }
    return true;
}
```

During an active round, checks each actor's inherited complaint Boolean against the model's `challenged` flag. It detects disagreement about which participants currently have outstanding complaints.

### 10.15 Recorded openings match players (lines 245–252)
```solidity
function echidna_recorded_openings_match_players() external view returns (bool) {
    if (!running) return true;
    for (uint8 id = 0; id < players.length; id++) {
        Player storage player = players[id];
        if (participants[address(actors[id])].opening != player.opening) return false;
    }
    return true;
}
```

During an active round, compares each actor's inherited reveal value with the model's current `opening` (default 0 for untouched records). A resolved opening should match the corrected number. It does not independently distinguish a missing opening from a 0 opening; other checks track revelation membership.

### 10.16 Complaint count matches players (lines 253–255)
```solidity
function echidna_complaint_count_matches_players() external view returns (bool) {
    return compCount == complaintCount();
}
```

Compares actual `compCount` against the independent count of challenged players. Unlike several storage checks, this is evaluated even when the model is idle.

### 10.17 No winner during active round (lines 256–258)
```solidity
function echidna_no_winner_during_active_round() external view returns (bool) {
    return !running || winner == address(0);
}
```

While the model is running, requires the real winner to be the `address(0)`. The original contract does not reset `winner` at the start of a new round, so an earlier winner can violate this property if a second round is reached. When idle, this property returns true.

## 11. Worked examples: how Echidna can find a violation
These are explanatory traces inferred from the source; they are not actual Echidna output.

### 11.1 A valid round (expected model behavior)
| Time relative to start | Action | Model result |
|---|---|---|
| 0 s | `actionStart()` | Start round and clear model records. |
| 1 s | `actionCommit(0, 10)` | Actor 0 commits to 10. |
| 2 s | `actionCommit(1, 21)` | Actor 1 commits to 21. |
| 8 s | `actionReveal(0, true)` | Opening 10; order `[0]`. |
| 9 s | `actionReveal(1, true)` | Opening 21; order `[0, 1]`. |
| 32 s | `actionEnd()` | Expected winner: actor 1 (`31 % 2 = 1`). |

### 11.2 Duplicate commitment (original contract)
```text
actionStart()
actionCommit(0, 10)    # within Commit
actionCommit(0, 20)    # still within Commit
```

The second commitment should be invalid. The original implementation only checks the starting timestamp and assigns `commits[msg.sender] = y`, so it accepts the duplicate. The actor detects the unexpected acceptance and reverts its nested state changes. The harness catches this and sets `failed[Check.Commit] = true`. `echidna_one_commit_per_player()` then returns false.

### 11.3 Incorrect opening and valid challenge (expected model)
```text
Commit:    actionCommit(0, 10)
Reveal:    actionReveal(0, false)
Complain:  actionComplain(1, 0)
Resolve:   actionResolve(0, true)
End:       actionEnd()
```

Assuming each call succeeds as expected, the model allows the incorrect opening initially, marks actor 0 as challenged, then restores its opening to 10 and clears the challenge. 1 entrant means `10 % 1 = 0`, so the expected winner is actor 0. A complaint against an already correct opening, a duplicate complaint or a wrong resolution should not be accepted under this model.

### 11.4 Empty round (original contract)
Start a fresh round, submit no revelations, and call `actionEnd()` during End. The model expects successful termination without a winner. The original computes `total % revealed.length` and can revert because the length is 0. The failure is classified as Empty, provided the model is in End. A failure from calling `actionEnd()` prematurely would instead be classified as Timing.

## 12. What these tests establish and how to read results
The original source contains lower-bound-only phase checks, allows overwriting commitments and repeated reveals, has an empty `if` body in `complain`, does not require an outstanding complaint in `resolve`, does not explicitly block winner declaration on outstanding complaints, and leaves several inherited state variables unchanged on round end. The existing properties are designed to reveal mismatches related to those behaviors. The [AFTER guide](lottery_after_guide.md) describes the corresponding fixes.

Echidna's interactive terminal user interface (TUI) is built into the executable. It displays the current test statuses, minimized counterexamples, statistics and coverage information while the campaign runs. No additional graphical application is needed.

| Interface field | Meaning |
|---|---|
| `Workers` | Active fuzzing workers compared with the configured total. |
| `Seed` | Random seed used by the campaign. |
| `Calls/s` and `Gas/s` | Execution throughput. |
| `Total calls` | Calls performed compared with the configured testing budget. |
| `Unique instructions` | Distinct EVM instructions reached by the campaign. |
| `Corpus size` | Interesting sequences retained for further exploration. |
| `Slither succeeded` | Preliminary static analysis completed successfully, not a proof of contract security. |
| `Tests` | The property results; the supplied harness defines 17 properties. |
| `FAILED!` / `ReturnFalse` | A Boolean property was falsified. |
| `Call sequence` | A counterexample showing the calls that reproduce a failure. |
| `Log` | Progress messages, new coverage and worker activity. |

When the campaign finishes, inspect the properties and counterexamples in the interface before exiting. The completion screen in Echidna 2.4.0 indicates that `Ctrl+C` or `Esc` exits the interface. A passing property means no counterexample was found during this campaign, not that the property has been proved. A successful process launch is not itself a passing security result, and a compiler or configuration error is not a discovered lottery bug.

For the university report, distinguish:
- **Expected behavior:** the independent model's rules.
- **Observed behavior:** the actual counterexample and property status obtained by running Echidna.
- **Explanation:** how the original source allows or rejects the operation.
- **After testing:** whether the same property is still falsified when run against the corrected source.

Some limitations of the current code:
- 3 fixed actors, generated matching commitments, and Boolean choices of correct/complement openings limit the input domain.
- Timing and multi-round exploration depend on the generated sequences and timestamp delays.
- Several properties skip checks while idle; some check only the first 3 actor records.
- Unexpected acceptance is rolled back, so later consequences of that invalid state are not explored by that trace.
- The harness expects invalid actions to revert; an implementation that safely returns without changing state may still be reported as a mismatch.
- A valid winner formula is not a proof of uniform randomness, protection from strategic withholding, scalability, or absence of all vulnerabilities.
- A passing fuzz campaign does not constitute exhaustive formal verification.

## 13. Recommended Echidna configuration (no Solidity edits)
Because `LotteryProperties` inherits `OptLottery`, its ABI includes the original public functions (`startLottery`, `commit`, `reveal`, `complain`, `resolve`, `endLottery`). If Echidna calls these directly, the independent model is not updated and the results can be misleading. Configure an action allowlist so the fuzzer uses the 6 intended wrappers. Property functions are evaluated separately by property mode.

The checked-in configuration is [`src/part1/echidna.yaml`](../src/part1/echidna.yaml):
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

| Option | Purpose |
|---|---|
| `testMode` | Evaluates Boolean `echidna_` properties. |
| `testLimit` | Fuzzing transaction budget. |
| `seqLen` | Maximum transaction sequence length before resetting the sequence state. |
| `shrinkLimit` | Budget for reducing a discovered failing sequence. |
| `stopOnFail` | Allows the campaign to continue looking for other failures. |
| `coverage` | Enables coverage-guided fuzzing. |
| `maxTimeDelay` | Limits generated timestamp advances to 4 seconds, helping explore eight-second windows. It does not guarantee every boundary will be tested. |
| `allContracts` | Keeps independently deployed contracts out of the default fuzz target set. |
| `filterBlacklist: false` | Interprets the function list as an allowlist. |
| `filterFunctions` | Lists exactly the 6 action signatures in the current file. |
| `format` (omitted) | Leaves output selection at its default: the interactive TUI when a terminal is available. |

Use the same compiler, configuration and transaction budget for both campaigns. If collecting coverage artifacts or controlling randomness, configure those consistently too; separate campaigns may produce different sequences. No output format override or `corpusDir` is needed for viewing the results interactively. Coverage-guided fuzzing remains enabled; the corpus is not explicitly persisted to disk.

### Documentation consulted for setup/configuration
- [Official Echidna repository](https://github.com/crytic/echidna)
- [Echidna installation](https://secure-contracts.com/program-analysis/echidna/introduction/installation.html)
- [Echidna configuration reference](https://secure-contracts.com/program-analysis/echidna/configuration.html)
- [Echidna function filtering](https://secure-contracts.com/program-analysis/echidna/basic/filtering-functions.html)
- [solc-select repository](https://github.com/crytic/solc-select)

Sections 3–12 draw on `LotteryProperties.sol`, `OptLotteryAFTER.sol` and the original `OptLotteryBEFORE.sol`.

---

## 14. Actual Echidna results on `OptLotteryBEFORE.sol` (with YAML)
This section records the **actual experimental results** shown in the 4 screenshots supplied after running Echidna against the vulnerable implementation with the YAML configuration. Unlike the illustrative traces in section 11, the property statuses and counterexamples in this section come from a completed fuzzing campaign. The explanations of their causes are interpretations of the existing Solidity code and reference model.

### 14.1 Campaign setup and execution
The baseline campaign targeted a version of `LotteryProperties` that inherited `OptLottery` from [`src/part1/before/OptLotteryBEFORE.sol`](../src/part1/before/OptLotteryBEFORE.sol). It used the YAML configuration described in section 13, as reported by the user.

The output was inspected directly in Echidna's interactive terminal interface, without redirecting it to a text file.

The screenshots confirm the tool version, call budget, worker count and results. They do not independently establish the installed Solidity compiler version or every effective YAML option. The displayed action calls are consistent with the action-based harness.

### 14.2 Observed campaign statistics
| Statistic | Actual displayed value | Interpretation |
|---|---:|---|
| Echidna version | 2.4.0 | Version of the fuzzing tool. |
| Workers | 0/4 | All 4 workers had stopped at the captured end of the run. |
| Seed | `3350935653804281808` | Random seed displayed for this campaign. |
| Total calls | 100,000 / 100,000 | The configured fuzzing call budget was reached. |
| Calls/s | 1,075 | Displayed execution throughput. |
| Gas/s | 114,119,473 | Displayed simulated EVM gas throughput, not a monetary cost. |
| Unique instructions | 4,537 | Distinct executed EVM instructions reached; not a coverage percentage. |
| Unique codehashes | 2 | 2 distinct code hashes recorded by Echidna. |
| Corpus size | 9 sequences | Interesting transaction sequences retained for exploration. |
| New coverage | 13 s ago | Time since the last new coverage at the captured moment. |
| Slither | Succeeded | Preliminary analysis succeeded; this does not prove security. |
| Tests | 17 | Number of Boolean properties evaluated. |

The seed is useful for documenting the run, but identical counterexamples are not guaranteed on replay, especially with multiple workers or different versions, compiler settings or scheduling.

### 14.3 Overall result
**15 of 17 properties failed; 2 of 17 were passing.**

| Result | Count | Percentage of properties |
|---|---:|---:|
| Failed | 15 | 88.24% |
| Passing | 2 | 11.76% |
| Total | 17 | 100% |

These percentages describe the property results, not the percentage of insecure source code or code coverage. The 15 failures are not necessarily 15 independent bugs: several properties expose different symptoms of the same missing round reset.

### 14.4 Results for every existing property
The following table is ordered to match section 10, rather than the order in which the TUI displays the counterexamples.

| Property | Actual result | What the counterexample indicates |
|---|---|---|
| `echidna_phase_windows` | FAILED | A reveal is accepted while the lottery is idle. |
| `echidna_start_only_when_idle` | passing | No start-phase acceptance mismatch was found. |
| `echidna_round_deadlines_match` | passing | No mismatch in active-round deadline values was found. |
| `echidna_one_commit_per_player` | FAILED | The same actor can commit twice in 1 round. |
| `echidna_one_optimistic_reveal_per_committer` | FAILED | A reveal is accepted from an actor who never committed. |
| `echidna_only_valid_new_complaints` | FAILED | A complaint is accepted against an actor who never revealed. |
| `echidna_only_correct_disputed_openings_resolve` | FAILED | An invalid resolution call returns successfully. |
| `echidna_empty_round_closes_without_winner` | FAILED | Finalization fails for a round with no revelations. |
| `echidna_unresolved_round_has_no_winner` | FAILED | A round with an outstanding complaint does not satisfy the expected finalization outcome. |
| `echidna_winner_matches_sum_mod_n` | FAILED | A two-entrant draw violates the expected successful finalization; the values imply arithmetic overflow in the original sum. |
| `echidna_reveal_count_matches_current_round` | FAILED | Old revelation entries remain when a new round starts. |
| `echidna_reveal_order_matches_players` | FAILED | The inherited revelation array disagrees with the model's new-round order. |
| `echidna_recorded_commitments_match_players` | FAILED | A commitment from a previous round remains in storage. |
| `echidna_complaint_flags_match_players` | FAILED | An old complaint flag remains in a new round. |
| `echidna_recorded_openings_match_players` | FAILED | An opening from a previous round remains in storage. |
| `echidna_complaint_count_matches_players` | FAILED | The inherited complaint counter disagrees with the reset model. |
| `echidna_no_winner_during_active_round` | FAILED | A previous winner remains recorded in a new active round. |

All 15 failures are displayed as `FAILED! with ReturnFalse`. The other 2 are displayed as `passing`, meaning no counterexample was found during this campaign, not that those properties have been formally proved.

### 14.5 How to read the actual counterexamples
The TUI reports a sequence of calls that leads to the property returning `false`. A few conventions are important:
- `actionStart()` and the other `action...` functions are the existing test wrappers, not the original lottery entry points themselves.
- `*wait* Time delay: N seconds` advances simulated blockchain time. Delays printed alongside calls also advance time before those calls. These are not real-world sleeps.
- A displayed wait can combine time advances in a reduced counterexample; a wait larger than 4 seconds does not by itself establish that the configured `maxTimeDelay` was ignored.
- `Block delay` is the simulated advance in block number, distinct from the timestamp advance used by this model.
- Actor IDs are reduced modulo 3 by the wrappers. For example, IDs 42 and 6 both refer to actor 0, and ID 14 refers to actor 2.
- `false` in `actionReveal(id, false)` or `actionResolve(id, false)` selects the bitwise complement of the model secret. It does not mean that Echidna skipped the action.
- A `ReturnFalse` result is the property returning false; it does not necessarily mean the original lottery function returned a Boolean or reverted.

In the compact traces below, `wait N s` represents simulated elapsed time. Some long integer arguments are abbreviated where their exact value is not needed to explain the bug. These are readable summaries of the screenshots, not executable replay scripts; the screenshots remain the source of the full printed sequences.

### 14.6 Timing, commitments and revelations
#### Phase windows — FAILED
The screenshot shows the shortest counterexample:
```text
1. LotteryProperties.actionReveal(0,false)
```

No `actionStart()` precedes the call. The model is Idle and expects it to be rejected. In the original contract, `revealTime` starts at 0 and the lower-bound timestamp check can succeed even before a lottery has started. The actor observes unexpected acceptance, rolls back the nested changes, and `submit()` records `failed[Check.Timing]`.

This single call demonstrates that the contract's timestamp condition does not adequately enforce an active round.

#### 1 commitment per player — FAILED
The screenshot shows:
```text
1. LotteryProperties.actionStart()
2. LotteryProperties.actionCommit(0,0)
3. LotteryProperties.actionCommit(0,0)
```

Both commitments are from actor 0 and use the same secret. The model allows the first and rejects the second. The actual contract accepts the second because it assigns to `commits[msg.sender]` without checking whether the sender already committed.

Even though the second hash is identical, the action is forbidden by the one-commitment rule. The property checks acceptance, not only whether the stored hash changes.

#### 1 optimistic reveal per committer — FAILED
The screenshot shows:
```text
1. LotteryProperties.actionStart()
2. *wait* Time delay: 8 seconds
3. LotteryProperties.actionReveal(0,false)
```

At 8 seconds the Reveal phase starts, but actor 0 has not committed. The model expects rejection because `player.committed` is false. The original `reveal()` does not enforce that prerequisite and accepts the call.

The observed counterexample demonstrates a missing commitment prerequisite. Although the same property also checks repeated revelations, this specific trace does not contain a repeated reveal.

### 14.7 Complaints and resolutions
#### Only valid new complaints — FAILED
The screenshot shows:
```text
1. LotteryProperties.actionStart()
2. *wait* Time delay: 13 seconds
3. LotteryProperties.actionComplain(0,0)  Time delay: 3 seconds
```

At 16 elapsed seconds the model enters Complain. Actor 0 complains about itself, but it has not committed or revealed. The complaint is therefore invalid under the model.

The original `complain()` has an empty conditional body; its updates to the complaint flag and count occur outside that conditional. As a result, passing the timestamp check is enough for the invalid complaint to be accepted.

This trace demonstrates a complaint against a non-revealing participant, not every possible complaint-validation defect.

#### Only correct disputed openings resolve — FAILED
The screenshot shows:
```text
1. LotteryProperties.actionStart()
2. *wait* Time delay: 22 seconds
3. LotteryProperties.actionResolve(0,false)  Time delay: 2 seconds
```

At 24 elapsed seconds the Resolve phase begins. Actor 0 has no outstanding complaint and supplies an incorrect opening. The model expects the call to revert.

The original implementation can return normally when the hash comparison fails, without modifying state. A low-level call that returns normally is counted as accepted by `LotteryActor`, so this is a mismatch under the harness's rule.

This result must be interpreted carefully: it establishes a violation of the harness's rejection semantics, not that the incorrect opening was necessarily stored or that the complaint counter was changed by this particular trace.

### 14.8 Finalization and winner calculation
#### Empty round closes without winner — FAILED
The screenshot shows:
```text
1. LotteryProperties.actionStart()
2. *wait* Time delay: 29 seconds
3. LotteryProperties.actionEnd()  Time delay: 3 seconds
```

At 32 elapsed seconds the End phase begins. No actor has revealed anything, so the model expects the round to close successfully and leave the winner as `address(0)`.

The original implementation computes the winner using `total % revealed.length`. With an empty array, `revealed.length` is 0, so the modulo operation reverts. The harness records the unexpected rejection under `Check.Empty`.

The consequence is a liveness problem: a fresh round with no revelations cannot finalize normally.

#### Unresolved round has no winner — FAILED
The screenshot's sequence contains the following operations (the long committed secret is abbreviated):
```text
actionStart()
wait 2 s
actionCommit(0, <secret>)    [delay 3 s]
wait 2 s
actionReveal(0,false)        [delay 3 s]
wait 6 s
actionComplain(0,0)          [delay 3 s]
wait 15 s
actionEnd()
```

Actor 0 commits, provides an incorrect opening, and receives a valid complaint during the Complain phase. No resolution occurs before finalization. At 34 elapsed seconds the model expects successful closure without a winner.

The original `endLottery()` does not check the outstanding complaint count before selecting a winner. With 1 recorded entrant, the winner formula selects that entrant even though the dispute remains open. This explains the observed mismatch with the expected `address(0)`.

#### Winner matches sum modulo n — FAILED
The screenshot contains the following 13-step counterexample, with its large second secret preserved:
```text
1.  actionStart()
2.  actionCommit(0,0)
3.  wait 2 s
4.  actionCommit(2,8371118181175268853135452088532468592508658846692896949973841209875974)
5.  wait 6 s
6.  actionReveal(0,false)
7.  actionResolve(0,false)   [delay 1 s]
8.  actionReveal(2,false)    [delay 3 s]
9.  actionResolve(0,false)   [delay 3 s]
10. wait 6 s
11. actionCommit(0,0)        [delay 4 s]
12. wait 7 s
13. actionEnd()
```

The essential sequence is that 2 different participants commit and reveal during the appropriate phases, neither opening is challenged, and the round is finalized at 32 elapsed seconds. The extra wrong-phase calls are not needed to explain the arithmetic issue; unexpected acceptance is rolled back by the actor.

Let `M = type(uint256).max`. Actor 0 commits to 0, then reveals `~0 = M`. Actor 2 commits to a number `s` strictly smaller than `M`, then reveals `~s = M - s`, which is positive.

The real contract attempts to add:
```text
M + (M - s)
```

This exceeds `M`, the largest representable `uint256`. Solidity's checked addition therefore reverts. The reference model avoids this overflow by reducing each opening modulo the number of entrants before summing.

This is a source-based diagnosis of the displayed trace, rather than a separately captured panic message: the screenshot reports the property failure, not an EVM panic code. It shows why the finalization property tests both the correctness of a selected winner and the ability to calculate one without reverting.

The incorrect openings are permitted initially by the optimistic model; their presence alone is not a violation of the draw property.

### 14.9 Multi-round state consistency
7 of the failed properties concern state consistency, including the active-round winner. Many share the same root cause: the harness resets its model when a new round starts, but the original contract retains data from the earlier round.

The model executes:
```solidity
delete players;
delete order;
```

These are existing harness instructions; they do not clear the inherited lottery's state.

| Failed property | Old implementation state involved | Expected state in a new round |
|---|---|---|
| `echidna_no_winner_during_active_round` | `winner` | `address(0)`. |
| `echidna_recorded_openings_match_players` | `reveals` | Default 0 for actors who have not opened. |
| `echidna_recorded_commitments_match_players` | `commits` | Default hash with all bytes set to 0 for actors who have not committed. |
| `echidna_reveal_count_matches_current_round` | `revealed.length` | 0 until the first new opening. |
| `echidna_reveal_order_matches_players` | `revealed` | New-round revelation order only. |
| `echidna_complaint_flags_match_players` | `complaints` | False for actors with no current complaint. |
| `echidna_complaint_count_matches_players` | `compCount` | Count of current outstanding complaints (initially 0). |

#### Previous winner, openings, commitments and revelation count
The screenshots contain separate counterexamples with the same general shape:
```text
actionStart()
actionCommit(0, <secret>)
wait until Reveal
actionReveal(0,false)
wait until End
actionEnd()
actionStart()
```

The final `actionStart()` is the critical step. It makes the model active again with empty player records and an empty order. The inherited lottery still contains previous-round state. Depending on the property being evaluated, the mismatch appears as an old winner, commitment, opening or revelation count.

For the winner and revelation-count traces, the screenshots show the round starting, commitment at 5 elapsed seconds, revelation at 12 seconds, finalization at 32 seconds, and a new start immediately afterwards.

#### Complaint flags and complaint count
The screenshots show separate two-round traces that include an incorrect opening and an accepted complaint before the first round ends. No successful resolution appears before the next start.

```text
actionStart()
actionCommit(0, <secret>)
wait until Reveal
actionReveal(0,false)
wait until Complain
actionComplain(0,0)
wait until End
actionEnd()
actionStart()
```

After the second start, the model's `challenged` flags and complaint count are reset. The original complaint flag and `compCount` can remain nonzero. The 2 properties check different aspects of the same residual complaint state: one compares each actor's Boolean, while the other compares the aggregate count.

#### Revelation order
The actual screenshot contains a longer, 21-step counterexample with multiple attempted starts, commitments, revelations, complaints, resolutions and endings. Its final calls include a commitment by actor ID 2 followed by a reveal using ID 14 (which also maps to actor 2).

The order property checks that the real `revealed` array begins with the same actor addresses as the model's `order`. A stale prefix from an earlier round can cause that comparison to fail as new revelations are added. Unlike the count property, it does not fail merely because extra trailing entries exist.

The longer trace is consistent with the missing reset explanation. The screenshots do not expose storage after each individual call; the precise first diverging array element is not independently established here.

### 14.10 The 2 passing properties
| Passing property | Interpretation of this run |
|---|---|
| `echidna_round_deadlines_match` | No tested active round produced timestamps different from the model's `startedAt`, `startedAt + 8`, `+16`, `+24`, `+32` schedule. |
| `echidna_start_only_when_idle` | No tested start action produced a mismatch between the actual acceptance and the model's idle-only start rule. |

It is important that `echidna_round_deadlines_match` passes while `echidna_phase_windows` fails. These properties test different things: the implementation can calculate the correct deadlines but fail to enforce them when participants call the action functions.

### 14.11 Main findings and limits of the experiment
The observed results support the following groups of defects or specification mismatches:
| Category | Evidence in this campaign |
|---|---|
| Phase enforcement | Reveal before the first round starts. |
| Participant eligibility and uniqueness | Duplicate commitment; reveal without commitment. |
| Complaint validation | Complaint accepted for a participant with no opening. |
| Resolution acceptance semantics | Invalid resolution returns normally rather than reverting. |
| Empty-round finalization | Modulo by 0 when there are no revelations. |
| Disputed-round finalization | Outstanding complaint does not prevent winner declaration. |
| Arithmetic safety | Large openings imply overflow when summing the real winner inputs. |
| Round isolation | Old winners, commitments, openings, complaints and revelation entries conflict with fresh model state. |

These categories group related findings; they are not a claim that every possible vulnerability in each category was discovered. In particular, the experiment does not prove that the lottery is fair, that the winner cannot be manipulated, or that all phase boundaries and participant counts were explored.

The BEFORE campaign provides the baseline for comparison with the [AFTER campaign results](lottery_after_guide.md#141-observed-results-supplied-with-the-project).

Source of experimental observations: 4 user-supplied screenshots of the same completed Echidna 2.4.0 TUI run, identified by seed `3350935653804281808` and the 100,000-call budget. The interpretations use the existing source excerpts in this guide. The campaign was not independently rerun for this document.

---

## 15. Actual Echidna results on `OptLotteryBEFORE.sol` (with YAML) screenshots
<img src="../src/part1/before/1.png" alt="screenshot1" width="1000">
<img src="../src/part1/before/2.png" alt="screenshot1" width="1000">
<img src="../src/part1/before/3.png" alt="screenshot1" width="1000">
<img src="../src/part1/before/4.png" alt="screenshot1" width="1000">
# Understanding `OptLottery` — A Beginner's Solidity Guide

**Source file:** `OptLotteryBEFORE.sol` (92 lines)  
**Contract:** `OptLottery`  
**Compiler requirement:** `^0.8.22`  
**Audience:** Beginners learning Solidity, smart contracts and commit–reveal protocols.

This guide explains the original contract in source order. Code snippets reproduce the relevant original statements; line numbers refer to the supplied `.sol` file. Explanations, examples and suggested improvements are separate from the original code. No changes have been made to the source contract.

> **Important:** This is an educational walkthrough, not a security audit. The original code contains logic and security problems. Do not use it to manage real money. The examples below are reasoned from the source, not results of compilation or execution.

## Table of contents

1. [What does the contract do?](#1-what-does-the-contract-do)
2. [Blockchain concepts to know](#2-blockchain-concepts-to-know)
3. [Compiler directive and contract declaration](#3-compiler-directive-and-contract-declaration)
4. [State variables](#4-state-variables)
5. [Constructor](#5-constructor)
6. [Lottery phases and timeline](#6-lottery-phases-and-timeline)
7. [`startLottery()`](#7-startlottery)
8. [`commit()`](#8-commit)
9. [`reveal()`](#9-reveal)
10. [`complain()`](#10-complain)
11. [`resolve()`](#11-resolve)
12. [`endLottery()`](#12-endlottery)
13. [Complete worked example](#13-complete-worked-example)
14. [Solidity syntax reference](#14-solidity-syntax-reference)
15. [Security and correctness problems](#15-security-and-correctness-problems)
16. [Testing the original contract](#16-testing-the-original-contract)
17. [Function summary](#17-function-summary)

---

## 1. What does the contract do?

`OptLottery` is an attempt to implement a decentralized lottery using a **commit–reveal protocol**. Participants first commit to a number without publishing the number itself, then reveal it later. The numbers are added together and the result is used to select one of the addresses that revealed a value.

The intended workflow is:

```text
Deploy contract
      |
      v
startLottery()
      |
      v
Commit: submit a hash of a secret number
      |
      v
Reveal: publish the original number
      |
      v
Complain: report an opening that does not match its hash
      |
      v
Resolve: supply a correct opening
      |
      v
End: calculate the winning address
```

A hash acts like a digital fingerprint of some data. A commitment is meant to prevent a participant from changing their chosen number after seeing other participants' numbers. This requires correct verification and enforcement of the phases, which the original contract does not fully implement.

The complaint mechanism is optimistic: the intended design accepts openings initially and checks disputed ones later rather than checking every opening immediately.

**What the contract does not implement:** there is no entry fee, ETH deposit, prize pool, token transfer, payout, participant eligibility rule or guaranteed random winner. It only attempts to calculate and store a winning address.

---

## 2. Blockchain concepts to know

| Concept | Beginner explanation |
| --- | --- |
| Smart contract | Code deployed to a blockchain, with functions and persistent data. |
| Address | A 20-byte identifier for an Ethereum account or contract. |
| Transaction | A signed operation that can invoke a contract and change its state. |
| State | Data stored by the contract between calls. |
| Gas | The cost of executing operations on the EVM. |
| Deployment | Creating a contract on the blockchain; its constructor executes once. |
| Hash | A fixed-size fingerprint calculated from input bytes. |
| Commitment | A hash submitted before revealing the underlying input. |
| Opening / reveal | The original input supplied to demonstrate that it matches a commitment. |
| Revert | A failed execution that rolls back the state changes of that call; gas may still be spent. |

### `msg.sender` and `block.timestamp`

Two built-in expressions appear repeatedly in this contract:

```solidity
msg.sender
block.timestamp
```

- `msg.sender` is the immediate caller of the function, usually the wallet that submitted the transaction in simple examples. If another contract calls this contract, it is that other contract's address.
- `block.timestamp` is the timestamp of the block executing the call, expressed in seconds since the Unix epoch. It is not a timer that executes code automatically.

Each participant normally calls functions from their own wallet. For example, Alice calling `commit()` records data under Alice's address, while Bob calling it records data under Bob's address.

The blockchain is public. Solidity visibility such as `internal` or `private` does not make stored data confidential.

---

## 3. Compiler directive and contract declaration

**Original lines 1–4**

```solidity
pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

contract OptLottery {
```

| Syntax | Meaning |
| --- | --- |
| `pragma solidity ^0.8.22;` | Requests a compatible compiler from version 0.8.22 up to, but not including, 0.9.0. |
| `//` | Begins a single-line comment. |
| `SPDX-License-Identifier: UNLICENSED` | Declares the source's licensing identifier; it does not affect the lottery logic. |
| `contract` | Defines a smart contract. |
| `OptLottery` | The name chosen for this contract. |
| `{ ... }` | Curly braces group the contract's declarations and functions. |
| `;` | Terminates a statement or declaration. |

The final closing brace on line 92 closes the contract.

---

## 4. State variables

**Original lines 5–18**

State variables are declared inside the contract but outside functions. They persist across transactions. The variables in this contract have no explicit visibility modifier, so they are `internal` by default and do not have automatically generated public getter functions.

### 4.1 Commitments, reveals and complaints

```solidity
mapping (address => bytes32) commits;
mapping (address => uint) reveals;
mapping (address => bool) complaints;
uint256 compCount;
address[] revealed;
```

| Variable | Type | Purpose | Initial/default value |
| --- | --- | --- | --- |
| `commits` | `mapping(address => bytes32)` | Stores each caller's submitted commitment hash. | 32 zero bytes for an unset address |
| `reveals` | `mapping(address => uint)` | Stores each caller's latest revealed number. | `0` for an unset address |
| `complaints` | `mapping(address => bool)` | Records whether an address is marked as complained about. | `false` for an unset address |
| `compCount` | `uint256` | Intended to count unresolved complaints. | `0` |
| `revealed` | `address[]` | Stores addresses appended when `reveal()` is called. | Empty array |

#### What is a mapping?

A `mapping` is a key–value data structure, similar to a dictionary. In this example, the key is an Ethereum address:

```solidity
mapping(address => uint) reveals;
```

Imagine that Alice, Bob and Carol reveal numbers:

| Key (address, shown symbolically) | Value |
| --- | ---: |
| Alice | 4 |
| Bob | 7 |
| Carol | 9 |

The expression `reveals[usr]` reads the value associated with `usr`. The statement `reveals[msg.sender] = 4;` stores `4` under the caller's address.

A mapping has no built-in list of its keys, and an unset key returns the default value. For example, an unset `reveals[usr]` returns `0`, which is indistinguishable from an explicitly stored zero without additional tracking.

#### Why use `bytes32` for commitments?

`bytes32` is a fixed-size 32-byte value (256 bits). `keccak256()` returns a `bytes32` hash, so it fits the output exactly. It is different from `uint256`: both occupy 256 bits, but one is a byte sequence and the other represents an unsigned integer.

#### Why use both a mapping and an array?

```solidity
address[] revealed;
```

The dynamic array can be indexed and iterated over:

```text
Index:       0       1       2
revealed: [Alice,   Bob,   Carol]
```

`revealed.length` gives the number of array entries. The contract uses this array to visit the addresses and choose the winner; it uses the mapping to look up each address's number.

An array can contain the same address multiple times. A mapping, by contrast, stores only one current value per key. This distinction is especially important here because `reveal()` does not prevent duplicate entries.

### 4.2 Time variables and winner

```solidity
uint256 startTime;
uint256 revealTime;
uint256 complainTime;
uint256 resolveTime;
uint256 endTime;
uint256 period;
address winner;
```

| Variable | Meaning |
| --- | --- |
| `startTime` | Timestamp assigned when a lottery starts; zero is used as the not-started marker. |
| `revealTime` | Intended start of the reveal phase. |
| `complainTime` | Intended start of the complaint phase. |
| `resolveTime` | Intended start of the resolution phase. |
| `endTime` | Earliest intended time to compute a winner. |
| `period` | Duration of each interval, in seconds. |
| `winner` | Address selected by `endLottery()`. |

`uint` is shorthand for `uint256`, an unsigned integer with values from zero to `2^256 - 1`. It cannot represent negative values. Uninitialized integers start at zero and the default address is `address(0)` (`0x0000000000000000000000000000000000000000`).

---

## 5. Constructor

**Original lines 20–30**

```solidity
constructor(uint p) {
  period = p;

  startTime = 0;
  endTime = 0;
  complainTime = 0;
  compCount = 0;
}
```

A `constructor` executes once, when a contract is deployed. It is not called again to start each lottery.

- `uint p` declares the deployment parameter `p`.
- `period = p;` saves that input in a persistent state variable.
- The next four assignments explicitly initialize variables to zero. Solidity already supplies those zero defaults; `revealTime` and `resolveTime` also start at zero even though the constructor does not assign them.

Example: deploying with `p = 60` creates a period of 60 seconds. Deploying with `p = 300` creates a five-minute period.

The constructor does not check whether `p` is greater than zero. A zero period makes all phase boundaries coincide. The contract has no owner variable, and no function allows `period` to be changed after deployment.

---

## 6. Lottery phases and timeline

The contract calculates four consecutive time intervals of length `period`, followed by an end phase.

```text
startTime      revealTime      complainTime      resolveTime      endTime
    |---------------|---------------|----------------|---------------|
       COMMIT           REVEAL          COMPLAIN          RESOLVE       END
         p                p                 p                p
```

For example, assume `startLottery()` executes at 12:00:00 and `period = 60`:

| Intended phase | Start (inclusive) | End (exclusive) |
| --- | --- | --- |
| Commit | 12:00:00 | 12:01:00 |
| Reveal | 12:01:00 | 12:02:00 |
| Complain | 12:02:00 | 12:03:00 |
| Resolve | 12:03:00 | 12:04:00 |
| End | 12:04:00 | No further boundary defined |

These are the **intended** intervals, not the intervals enforced by the original implementation. The actual functions only check a lower time bound. Once a phase opens, its function remains callable during later phases. Before the first lottery starts, the boundaries are all zero, so the timestamp checks can already pass.

Nothing happens automatically when a deadline arrives. Someone must submit a transaction to call each function, including `endLottery()`.

---

## 7. `startLottery()`

**Original lines 33–46**

```solidity
function startLottery() public {
  require (startTime == 0);
  startTime = block.timestamp;
  revealTime = startTime+period;
  complainTime = revealTime+period;
  resolveTime = complainTime+period;
  endTime = resolveTime+period;
}
```

### Purpose

Starts a lottery by creating all five timestamps.

### How the syntax works

| Expression | Meaning |
| --- | --- |
| `function startLottery()` | Declares a function with no arguments. |
| `public` | The function may be called externally or from within the contract. |
| `require(condition)` | Reverts if the condition is false. |
| `==` | Tests equality; it does not change a value. |
| `=` | Assigns a value. |
| `+` | Adds two numbers. |

`require (startTime == 0);` prevents another call to `startLottery()` while `startTime` remains nonzero. Any address can start a lottery: there is no owner check.

The following statements set the current time and calculate all subsequent boundaries:

```text
revealTime   = startTime + period
complainTime = startTime + 2 * period
resolveTime  = startTime + 3 * period
endTime      = startTime + 4 * period
```

**Actual limitation:** this function does not clear participants, commitments, reveals, complaints or the previous winner. Restarting is not the same as starting with clean state.

---

## 8. `commit()`

**Original lines 48–52**

```solidity
function commit(bytes32 y) public {
  require(block.timestamp >= startTime);
  commits[msg.sender] = y;
}
```

### Purpose

Registers a commitment hash for the caller. `y` is a parameter containing an already calculated hash, not the secret number itself.

### How a commitment is calculated

For this particular contract, a matching commitment is:

```solidity
keccak256(abi.encode(uint256(42)))
```

| Expression | Meaning |
| --- | --- |
| `uint256(42)` | Treats the number 42 as an unsigned 256-bit integer. |
| `abi.encode(...)` | Encodes the value according to Ethereum ABI rules; one `uint256` occupies 32 bytes. |
| `keccak256(...)` | Computes a 32-byte Keccak-256 hash from those bytes. |

The participant should calculate the commitment off-chain and submit only the hash to `commit(y)`. Later, they call `reveal(42)` with the original number. Hashing the text `"42"`, or using a different encoding, is not the same operation as hashing the ABI-encoded integer.

```text
Secret number -> ABI encoding -> Keccak-256 -> bytes32 commitment
     42                                      H(42)
```

Here `H(42)` is shorthand for `keccak256(abi.encode(uint256(42)))`, not literal Solidity code.

`commits[msg.sender] = y;` writes the submitted hash to storage under the caller's address. A second call by the same caller overwrites the first hash.

### Actual limitations

The `>=` operator means greater than or equal to. The function checks only that the timestamp is at least `startTime`. It never checks that the lottery is active or that the reveal phase has not started. It also never prevents overwriting a commitment. Consequently, the intended promise of committing before seeing other participants' numbers is not enforced.

Hashing a small number alone is not reliable secrecy: someone can guess likely numbers and compare their hashes. A real commitment design generally includes a high-entropy secret salt, and binds the commitment to a participant and round. The supplied contract does not implement salts.

---

## 9. `reveal()`

**Original lines 54–60**

```solidity
function reveal(uint256 rev) public {
  require(block.timestamp >= revealTime);
  revealed.push(msg.sender);
  reveals[msg.sender] = uint(rev);

}
```

### Purpose

Publishes the caller's original number and adds the caller's address to the participant array.

1. `require(block.timestamp >= revealTime);` checks that the reveal start timestamp has been reached.
2. `revealed.push(msg.sender);` appends the caller to the end of the dynamic storage array.
3. `reveals[msg.sender] = uint(rev);` records the revealed number. The `uint(rev)` conversion is redundant here because `uint` and `uint256` are the same type.

Example: Alice calls `reveal(42)` on a clean contract during the intended phase:

```text
revealed = [Alice]
reveals[Alice] = 42
```

Bob then calls `reveal(7)`:

```text
revealed = [Alice, Bob]
reveals[Alice] = 42
reveals[Bob]   = 7
```

The number itself becomes public when the reveal transaction is published.

### Actual limitations

There is no check that a caller has committed, no direct verification against `commits[msg.sender]`, no upper deadline and no one-reveal-per-address check. Although delayed validation may be intentional in an optimistic protocol, it needs a working dispute mechanism and a finalization condition.

If Alice calls `reveal(10)` again, the state becomes:

```text
revealed = [Alice, Bob, Alice]
reveals[Alice] = 10
reveals[Bob]   = 7
```

The old value of 42 is overwritten, but the array contains Alice twice. Both Alice entries will refer to her latest value of 10 when the total is calculated. Array length is therefore not necessarily the number of distinct participants.

---

## 10. `complain()`

**Original lines 62–69**

```solidity
function complain(address usr) public {
  require(block.timestamp >= complainTime);
  uint rev = reveals[usr];
  if (keccak256(abi.encode(rev))!=commits[usr]) {}
    complaints[usr] = true;
    compCount++;
}
```

### Intended purpose

Allow any user to report another address whose revealed number does not match its commitment. The parameter `usr` is the address being complained about, not necessarily the caller.

`uint rev = reveals[usr];` creates a local variable holding the number currently stored for that address. The `if` statement computes its hash and compares it with the original commitment using `!=`, meaning not equal.

If Alice originally committed to 42 but revealed 99, the expected comparison would be:

```text
H(99) != H(42)  ->  mismatch
```

### Critical bug: the empty `if` block

The source contains `{}` immediately after the condition. That is an empty code block. It executes nothing when the condition is true, and the next two statements are **outside** the conditional. Indentation does not determine scope in Solidity; braces do.

The original behavior is equivalent to:

```solidity
if (keccak256(abi.encode(rev)) != commits[usr]) {
    // Nothing happens here.
}
complaints[usr] = true;
compCount++;
```

Consequently, every successful call marks the address and increments the count, even if its opening is valid or the address did not participate. `compCount++` adds one to the counter. Repeating a complaint increases the counter repeatedly despite the Boolean flag already being true.

A minimal **illustrative correction to this specific bug**, not a complete fix, would be:

```solidity
if (keccak256(abi.encode(rev)) != commits[usr]) {
    complaints[usr] = true;
    compCount++;
}
```

A full correction would also verify participation, enforce the complaint window and avoid incrementing for an already active complaint.

---

## 11. `resolve()`

**Original lines 71–79**

```solidity
function resolve(uint rev) public {
  require(block.timestamp >= resolveTime);
  if (keccak256(abi.encode(rev))==commits[msg.sender]) {
    complaints[msg.sender] = false;
    reveals[msg.sender] = rev;
    compCount--;
  }
}
```

### Intended purpose

Allow a complained-about participant to submit a number that correctly opens their commitment.

1. Check that the resolution start timestamp has been reached.
2. Hash the supplied number and check if it matches the caller's stored commitment.
3. If the hash matches, set the caller's complaint flag to `false`.
4. Replace the caller's stored reveal with the supplied number.
5. Decrease `compCount` by one using `--`.

For example, suppose Alice committed to 42, revealed 99, and was marked as complained about. If she calls `resolve(42)` and `compCount` is 1, the result is:

| Variable | Before | After |
| --- | --- | --- |
| `complaints[Alice]` | `true` | `false` |
| `reveals[Alice]` | `99` | `42` |
| `compCount` | `1` | `0` |

This assumes a matching stored commitment and a successful call.

### Actual limitations

The function does not check `complaints[msg.sender]` before decrementing the counter. A caller with a matching commitment can attempt resolution even if they were not complained about, or after their complaint was already cleared. This can make the counter disagree with the actual flags.

If `compCount` is zero and the hash matches, `compCount--` attempts to compute `0 - 1`. Solidity 0.8.x checks unsigned arithmetic underflow by default. The call reverts, including the preceding updates to the flag and reveal. If the hash does **not** match, the `if` body is skipped and the call succeeds without changing these variables (assuming the timestamp check passed).

The function does not add the address to `revealed`, and it also lacks an upper time bound.

---

## 12. `endLottery()`

**Original lines 81–91**

```solidity
function endLottery() public {
  require(block.timestamp >= endTime);
  uint total = 0;
  for (uint i = 0; i < revealed.length; i++)
    total+= reveals[revealed[i]];
  winner = revealed[total%revealed.length];
  startTime = 0;
  revealTime=0;
  endTime = 0;
}
```

### Purpose

Calculate a total from the stored revealed numbers and use the remainder of division by the array length to select the winning address.

### Step 1: check the time

```solidity
require(block.timestamp >= endTime);
```

Checks that the stored end timestamp has been reached. It does not check that the lottery is active or that complaints are resolved.

### Step 2: initialize the total

```solidity
uint total = 0;
```

`total` is a local unsigned integer. It is recreated every time the function is called, unlike a state variable.

### Step 3: loop through the participants

```solidity
for (uint i = 0; i < revealed.length; i++)
  total+= reveals[revealed[i]];
```

| Part | Meaning |
| --- | --- |
| `uint i = 0` | Start the index at zero. |
| `i < revealed.length` | Continue while the index is inside the array. |
| `i++` | Increase the index by one after each iteration. |
| `revealed[i]` | Read the address at position `i`. |
| `reveals[revealed[i]]` | Look up that address's latest number in the mapping. |
| `total += ...` | Add that number to the running total. |

### Step 4: calculate the winning index

```solidity
winner = revealed[total%revealed.length];
```

`%` is the modulo operator: it returns the remainder of integer division. For a positive length `n`, `total % n` always produces an index from `0` to `n - 1`.

For example, if the total is 20 and there are three entries:

```text
20 / 3 = 6, remainder 2
20 % 3 = 2
winner = revealed[2]
```

The third array entry wins, because Solidity arrays begin at index zero. The result is deterministic; it is not an independent source of secure randomness.

If `revealed.length` is zero, the modulo operation has a zero divisor and the call reverts. The loop can also revert on integer overflow or run out of gas if the array becomes too large.

### Step 5: reset selected timestamps

```solidity
startTime = 0;
revealTime=0;
endTime = 0;
```

This allows another call to `startLottery()` because its equality check can pass. But it leaves `complainTime`, `resolveTime`, the mappings, the participant array, `compCount` and the winner untouched.

### Important mismatch with the source comment

The original comment says a winner will not be declared if complaints remain unresolved. The function contains no `require(compCount == 0)` or equivalent validation. It can therefore calculate and store a winner even when the complaint count is nonzero.

It also has no `returns` declaration, no public getter for `winner`, no event and no payout. It stores the chosen address internally. Because `endTime` becomes zero, another call to `endLottery()` can pass the time check immediately after a successful finalization.

---

## 13. Complete worked example

This example assumes a freshly deployed contract, a positive period, cooperative participants, one commitment and one reveal each, and no complaints. It demonstrates the intended path through the original code, not a guarantee of fairness.

### A. Deploy and start

Deploy with `p = 60`, then call `startLottery()`. Assume it executes at 12:00:00. The end timestamp is 12:04:00.

### B. Commit

Each participant privately chooses a number and computes its ABI-encoded Keccak-256 hash off-chain.

| Participant | Private number | Commitment passed to `commit()` |
| --- | ---: | --- |
| Alice | 4 | `H(4)` |
| Bob | 7 | `H(7)` |
| Carol | 9 | `H(9)` |

`H(n)` means `keccak256(abi.encode(uint256(n)))`. Only the hash is submitted at this stage.

### C. Reveal

At or after 12:01:00, Alice calls `reveal(4)`, Bob calls `reveal(7)` and Carol calls `reveal(9)`, in that transaction order. The contract stores:

```text
revealed = [Alice, Bob, Carol]

reveals[Alice] = 4
reveals[Bob]   = 7
reveals[Carol] = 9
```

### D. Complaint and resolution windows

During the intended complaint and resolution intervals, there are no complaints in this cooperative example. `compCount` remains zero.

### E. End the lottery

At or after 12:04:00, any caller invokes `endLottery()`.

| Iteration | `i` | Address | Number | Running total |
| --- | ---: | --- | ---: | ---: |
| 1 | 0 | Alice | 4 | 4 |
| 2 | 1 | Bob | 7 | 11 |
| 3 | 2 | Carol | 9 | 20 |

```text
revealed.length = 3
total = 20
winning index = 20 % 3 = 2
winner = revealed[2] = Carol
```

Carol's address is stored as the winner. No ETH or tokens are transferred.

Notice that changing the order of reveal transactions changes which address occupies index 2, even if the sum stays the same. The contract has no independent shuffle or random draw.

---

## 14. Solidity syntax reference

These are the keywords, types, operators and built-ins actually used in the original code.

| Syntax | Category | Meaning in this contract |
| --- | --- | --- |
| `pragma solidity` | Compiler directive | Sets allowed compiler versions. |
| `contract` | Keyword | Defines `OptLottery`. |
| `mapping` | Type syntax | Associates addresses with stored values. |
| `address` | Value type | Identifies a participant or winner. |
| `bytes32` | Value type | Holds a commitment hash. |
| `uint`, `uint256` | Value type | Holds numbers, counts and timestamps. |
| `bool` | Value type | Holds a complaint flag. |
| `true`, `false` | Boolean literals | Set or clear a flag. |
| `address[]` | Dynamic array type | Stores addresses in reveal order. |
| `constructor` | Keyword | Initializes deployment parameters. |
| `function` | Keyword | Declares callable logic. |
| `public` | Visibility keyword | Allows internal and external function calls. |
| `require()` | Built-in function | Reverts when a condition is false. |
| `if` | Keyword | Executes a body only if the condition is true. |
| `for` | Keyword | Repeats a statement or block. |
| `msg.sender` | Global property | Immediate caller's address. |
| `block.timestamp` | Global property | Executing block's Unix timestamp in seconds. |
| `abi.encode()` | Built-in encoding function | Encodes values into bytes. |
| `keccak256()` | Built-in hash function | Calculates a 32-byte fingerprint. |
| `.push()` | Array method | Appends an address to `revealed`. |
| `.length` | Array property | Counts array entries. |
| `[key]` | Index/key access | Reads or writes a mapping value or array element. |
| `=` | Assignment | Stores a value. |
| `==`, `!=` | Comparison | Tests equality or inequality. |
| `>=`, `<` | Comparison | Tests time boundaries and loop conditions. |
| `+`, `+=` | Arithmetic/assignment | Adds numbers or updates the running total. |
| `++`, `--` | Increment/decrement | Adds or subtracts one. |
| `%` | Modulo | Calculates the winning array index. |
| `{ ... }` | Block delimiters | Determines the scope of declarations and control flow. |

### State vs. local variables vs. parameters

```solidity
uint256 compCount;                // State variable: persists in storage
function resolve(uint rev) public { // Parameter: supplied by the caller
    // ...
}
```

In `endLottery()`, `uint total = 0;` is a local variable; in `complain()`, `uint rev = reveals[usr];` is also local. The loop index `i` exists within the `for` loop's scope. These are not persistent state variables.

All six ordinary functions are `public`, nonpayable and state-changing in the source. They do not have `view`, `pure` or `returns` declarations. Calling them as transactions can cost gas even if a particular call makes no state changes.

---

## 15. Security and correctness problems

This section is an analysis of the supplied implementation, not a claim that the source has already been repaired. It lists issues to study before implementing a production lottery.

| Issue | Source lines | Actual effect |
| --- | --- | --- |
| Empty complaint `if` body | 66–68 | Every successful complaint increments the count and sets the flag, regardless of validity. |
| No complaint gate at finalization | 81–87 | A winner can be stored with unresolved complaints. |
| No active-round checks | 49–56, 63–64, 72–73, 82–83 | Timestamp guards may pass before a lottery starts; zero reset timestamps permit calls after finalization. |
| No upper phase bounds | 50, 56, 64, 73 | Earlier functions remain available after their intended phase ends. |
| Commitment overwrites | 49–52 | A caller can replace their commitment instead of being bound to the original. |
| Uncommitted or invalid reveals | 55–58 | Anyone meeting the time check can append an address and store any number. |
| Duplicate reveals | 57–58 | The same address can appear repeatedly; its latest number is counted for every entry. |
| Repeated or nonparticipant complaints | 63–68 | Boolean flags and the complaint counter can become inconsistent. |
| Resolution without a complaint | 72–78 | Matching callers can decrement the counter without an active complaint; zero causes a revert. |
| Empty participant array | 87 | Modulo by zero reverts. |
| Unbounded loop / checked sum | 85–86 | A large array can exhaust gas; a large sum can overflow and revert. |
| Incomplete round reset | 88–90 | Old participants, numbers, commitments, flags and counts persist into future rounds. |
| No positive-period validation | 21–23 | A period of zero collapses the intended phases. |
| Weak commitment hiding | 49–51, 65–66 | Unsalted low-entropy numbers may be guessed by hashing candidates. |
| Predictable and influenceable outcome | 55–58, 85–87 | Reveals and ordering determine the result; participants can potentially bias it. |
| No result getter or event | 18, 87 | Other applications lack a direct getter or dedicated event for the stored winner. |

### 15.1 Enforcing the intended time windows

For example, a future version could require an active lottery and both phase boundaries in `commit()`:

```solidity
require(startTime != 0, "Lottery not started");
require(block.timestamp >= startTime, "Too early");
require(block.timestamp < revealTime, "Commit phase ended");
```

Similar checks could apply to the reveal, complaint and resolution windows. This excerpt is an illustrative improvement, not a drop-in complete implementation. A real design also needs an explicit round lifecycle, including finalization rules.

### 15.2 Tracking participants and complaints correctly

Possible design improvements include explicit `hasCommitted` and `hasRevealed` flags, so a valid zero reveal does not look like a missing reveal. A round identifier can namespace mappings so data from one round is not treated as data from another. A complaint should be counted once, and resolution should decrease the count only for an active complaint.

Requiring `compCount == 0` before finalization would match the original comment, but it can also prevent the lottery from ever ending if a participant refuses to resolve a valid complaint. A complete protocol must define what happens to unresolved or missing openings, for example disqualification or cancellation under clearly specified rules.

### 15.3 Improving commitment secrecy and winner selection

A stronger commitment design typically uses a secret random salt and binds the commitment to its context, such as the round, participant and contract. Any change to the hash format requires consistent changes to off-chain commitment generation and every on-chain verification.

Even a correctly enforced commit–reveal scheme can have a **last-revealer problem**: a participant who sees other reveals might decide whether to reveal their own value based on the possible outcome. The original contract also permits later modifications and duplicate reveals, making its result especially unreliable. Fairness requires a carefully designed protocol or suitable verifiable randomness mechanism; a hash and modulo alone do not guarantee it.

### 15.4 Making results accessible

An explicit `public` declaration for a winner variable would generate a read-only getter; an event could record finalization for off-chain clients. These are proposed design changes, not features of the supplied contract. Neither one would make the lottery random or secure by itself.

---

## 16. Testing the original contract

The following are proposed learning exercises for a local development environment (for example, Remix VM with a compiler compatible with `^0.8.22`). They have not been executed for this guide. Use simulated accounts, not real funds.

Because the state variables are internal and there are no getters, do not expect them to appear as ordinary read buttons in Remix. To inspect state, use a debugger or a separate test-only derived contract exposing getters. The original source should remain unchanged if you want to test exactly its behavior.

For generating a matching hash in a separate test helper, use the same encoding as the lottery:

```solidity
function commitmentFor(uint256 number) external pure returns (bytes32) {
    return keccak256(abi.encode(number));
}
```

`pure` indicates that this helper does not read or modify contract state; `returns (bytes32)` declares its output type. It is not present in the supplied contract. For real commitments, calculate hashes privately off-chain rather than publishing a secret as a transaction argument.

| Test | Expected behavior of the original code |
| --- | --- |
| Deploy with `p = 60`, start once, then start again immediately | First start succeeds; second reverts because `startTime` is nonzero. |
| Call `commit()` on a freshly deployed contract before starting | Can succeed because `startTime` is zero. |
| Reveal twice from the same address after `revealTime` | Both calls can succeed; the array gets two entries and the mapping retains the second value. |
| Complain about a valid reveal after `complainTime` | Flag becomes true and the counter increases despite the matching hash. |
| Repeat that complaint | Counter increases again. |
| Resolve with an incorrect number after `resolveTime` | No changes to the complaint, reveal or count; call does not revert solely because the hash is wrong. |
| Resolve with a matching number when the count is zero | Reverts on checked underflow. |
| End after `endTime` with at least one reveal, a nonzero complaint count and a sum that fits | Can finalize even though complaints are unresolved. |
| End after `endTime` with no revealed addresses | Reverts on modulo by zero. |
| Start another lottery after successful finalization | Can start, but the previous participant array and mappings are retained. |

---

## 17. Function summary

| Function | Input | State it modifies on the normal execution path | Intended role |
| --- | --- | --- | --- |
| `constructor(uint p)` | Period in seconds | `period`, `startTime`, `endTime`, `complainTime`, `compCount` | Set up deployment. |
| `startLottery()` | None | All five timestamps | Schedule a round. |
| `commit(bytes32 y)` | Commitment hash | `commits[msg.sender]` | Commit to a number. |
| `reveal(uint256 rev)` | Original number | `revealed`, `reveals[msg.sender]` | Publish an opening. |
| `complain(address usr)` | Address being reported | `complaints[usr]`, `compCount` | Flag a disputed opening. |
| `resolve(uint rev)` | Correct opening | `complaints[msg.sender]`, `reveals[msg.sender]`, `compCount` if the hash matches | Resolve a complaint. |
| `endLottery()` | None | `winner`, `startTime`, `revealTime`, `endTime` | Calculate and store a winning address. |

The main Solidity lessons from this contract are persistent storage, mapping and array behavior, function parameters, caller identity, timestamp checks, hashes, conditional block scope, checked arithmetic and loop-based calculations. The most important protocol lesson is that the code must enforce the intended behavior: comments and variable names alone do not create security guarantees.

**Source:** `OptLotteryBEFORE.sol`, supplied by the user. Examples and improvement proposals are explanatory additions, not changes to that file.
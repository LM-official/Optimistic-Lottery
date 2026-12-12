# Blockchain, Ethereum and the OptLottery Application
> A beginner-friendly guide to what a blockchain is, how it works, and why it is used to implement a lottery in Solidity.

**Reference application:** `OptLotteryBEFORE.sol`, contract `OptLottery`, written for Solidity `^0.8.22`.

This guide introduces blockchain concepts from scratch and connects them directly to the lottery contract. No previous experience with blockchain or Solidity is required. The explanations of Ethereum describe its general architecture; the application-specific discussion is based on the supplied source code. Where the intended lottery protocol differs from the implementation, the distinction is made explicit.

---

## Table of contents
1. [What is a blockchain?](#1-what-is-a-blockchain)
2. [Traditional databases vs blockchains](#2-traditional-databases-vs-blockchains)
3. [How a block is created and linked](#3-how-a-block-is-created-and-linked)
4. [Cryptographic hashing](#4-cryptographic-hashing)
5. [Nodes, decentralization and consensus](#5-nodes-decentralization-and-consensus)
6. [Ethereum and the Ethereum Virtual Machine](#6-ethereum-and-the-ethereum-virtual-machine)
7. [Accounts, wallets and digital signatures](#7-accounts-wallets-and-digital-signatures)
8. [How transactions work](#8-how-transactions-work)
9. [Gas and transaction fees](#9-gas-and-transaction-fees)
10. [What is a smart contract?](#10-what-is-a-smart-contract)
11. [How Solidity interacts with a blockchain](#11-how-solidity-interacts-with-a-blockchain)
12. [Why use a blockchain for a lottery?](#12-why-use-a-blockchain-for-a-lottery)
13. [The commit–reveal protocol](#13-the-commitreveal-protocol)
14. [The 5 phases of OptLottery](#14-the-5-phases-of-optlottery)
15. [A complete example with 3 participants](#15-a-complete-example-with-3-participants)
16. [What blockchain does and does not guarantee](#16-what-blockchain-does-and-does-not-guarantee)
17. [Limitations of the original application](#17-limitations-of-the-original-application)
18. [On-chain vs off-chain components](#18-on-chain-vs-off-chain-components)
19. [Glossary](#19-glossary)
20. [Summary and references](#20-summary-and-references)

---

## 1. What is a blockchain?
A **blockchain** is a shared ledger: a record of transactions maintained by a network of computers rather than exclusively by a single database administrator.

A ledger is simply a record of activity. A bank, for example, keeps a ledger of deposits, transfers and withdrawals. A public blockchain such as Ethereum allows independent computers to verify a common record according to agreed rules.

The name comes from the way transactions are grouped into **blocks** and the way each block is cryptographically linked to its predecessor.

```text
[Block 1] <--- [Block 2] <--- [Block 3] <--- [Block 4]
```

Each arrow means that a later block references the hash of an earlier block. This makes unauthorized changes to accepted history detectable.

A blockchain combines several ideas:
| Concept | Meaning |
|---|---|
| Distributed ledger | Multiple computers maintain or verify a shared record. |
| Cryptography | Mathematical techniques protect integrity and authenticate transactions. |
| Consensus | Network rules determine which history is accepted. |
| State | The current result of applying accepted transactions, such as account balances and contract variables. |
| Transactions | Signed instructions that request changes to blockchain state. |

Not all blockchains are public or equally decentralized. This guide focuses on the public Ethereum-style environment for which the Solidity lottery is designed.

### Why this matters for OptLottery
Rather than trusting a lottery operator to maintain the list of participants and decide the result, users can submit transactions to a shared network. The smart contract records commitments, revelations, complaints and the resulting winner according to its programmed rules.

---

## 2. Traditional databases vs blockchains
In a conventional online lottery, participants send entries to a server. The server stores them in a database and runs software to select a winner.

```text
Traditional application

 Alice ----\
 Bob -------+--> Lottery server --> Private database
 Carol ----/           |
                       +--> Calculates winner
```

Users generally need to trust the operator not to change entries, hide results or run a different selection algorithm from the advertised one. Independent audits and cryptographic proofs can improve a centralized system, but they must be designed and provided separately.

In a public blockchain application, the shared network validates the transactions and the smart contract's execution.

```text
Blockchain application

 Alice ----\             +-- Ethereum node A
 Bob -------+--> Network +-- Ethereum node B
 Carol ----/             +-- Ethereum node C
                          |
                          +-- Shared OptLottery state
```

| Property | Traditional database | Public Ethereum blockchain |
|---|---|---|
| Control | Usually 1 organization | Shared protocol and independent network participants |
| Writes | Authorized database operations | Valid transactions and contract rules |
| History | Administrators may be able to edit it | Accepted history becomes increasingly difficult to reverse |
| Visibility | Configurable, often private | On-chain transactions and state are generally public |
| Execution | Application server | Deterministic smart contract execution verified by the network |
| Speed and cost | Often fast and inexpensive | Transactions require inclusion in blocks and pay fees |
| Corrections | Administrators may directly fix records | Corrections require permitted transactions or other explicitly designed mechanisms |

A blockchain is not automatically better than a database. It is most useful where multiple parties need a verifiable shared record and do not want 1 operator to have unilateral control over that record.

---

## 3. How a block is created and linked
A block groups transactions and contains information that commits to the resulting state and links to the previous block.

A simplified representation is:
```text
Block N
+----------------------------------+
| Previous block hash              |
| Timestamp                        |
| Transaction list                 |
| Commitments to execution results |
| Other protocol information       |
+----------------------------------+
                |
                v
          Block N hash
```

Actual Ethereum blocks have a more detailed structure. The diagram is a conceptual model, not an exact Ethereum block format.

Suppose a block includes these lottery transactions:
| Transaction | Action |
|---|---|
| 1 | Alice calls `commit(...)`. |
| 2 | Bob calls `commit(...)`. |
| 3 | Carol calls `commit(...)`. |

The transactions are executed in the order specified by the block. Each successful transaction may update the lottery's state. The resulting block commits cryptographically to the execution results.

If someone alters an old transaction, the cryptographic commitments and block hash would no longer match. Later blocks also reference earlier hashes. Nodes reject invalid changes under the network's protocol rules.

This is why blockchains are described as **tamper-resistant** rather than literally impossible to change. Short-lived competing histories and reorganizations can occur before finality; security also depends on the network's consensus assumptions.

---

## 4. Cryptographic hashing
A cryptographic hash function transforms input data into a fixed-length output called a **hash** or **digest**.

```text
Input data --> Hash function --> Fixed-length digest
```

Ethereum uses Keccak-256 extensively. Solidity exposes it through `keccak256()`, which returns a 32-byte value (`bytes32`).

Useful properties of cryptographic hashing include:
| Property | Explanation |
|---|---|
| Deterministic | Exactly the same input produces the same digest. |
| Fixed-length output | Keccak-256 always produces 256 bits. |
| Preimage resistance | Given a hash, finding an input that produces it should be computationally difficult for suitable inputs. |
| Collision resistance | Finding 2 distinct inputs with the same digest should be computationally difficult. |
| Avalanche effect | A small input change typically produces a very different digest. |

A hash is **not encryption**. There is no decryption key to recover the original message. However, an attacker can guess an input, hash the guess and compare it with the original digest. Hashing a small number does not make it secret.

### How the lottery uses hashing
The supplied contract checks a revealed number using:
```solidity
keccak256(abi.encode(rev))
```

This expression performs 2 operations:
1. `abi.encode(rev)` converts the unsigned integer `rev` into the standard Ethereum ABI byte representation.
2. `keccak256(...)` computes the digest of those bytes.

For this contract, a participant's commitment should be computed from the same `uint256` value and ABI encoding, normally outside the blockchain before calling `commit(bytes32 y)`.

For example, the expression `keccak256(abi.encode(uint256(42)))` can illustrate the encoding in Solidity. It is not a secure real lottery secret: 42 can be guessed easily.

The input must match byte-for-byte. Hashing the text `"42"`, for example, is not the same operation as hashing the ABI-encoded integer `42`.

The lottery hash is used to verify an opening. It is distinct from the hashes that link blockchain blocks, and neither use automatically generates unbiased randomness.

---

## 5. Nodes, decentralization and consensus
### Nodes
A node is a computer running blockchain software. Depending on its role and configuration, it can receive transactions, verify blocks, maintain state or provide access to blockchain information.

Ethereum full nodes independently verify execution and consensus rules. They do not have to trust a lottery website's claim about the contract result.

### Consensus
Consensus is the mechanism through which the network agrees on an accepted blockchain history. Without consensus, different computers could accept different transaction orders or incompatible versions of the lottery state.

Ethereum uses **Proof of Stake (PoS)**. Validators lock ETH as stake and participate in proposing and attesting to blocks. Protocol rules determine the canonical chain and finality; certain forms of validator misconduct can result in penalties.

A simplified view:
```text
User transactions
       |
       v
Block proposal
       |
       v
Network checks execution and consensus rules
       |
       v
Accepted chain and eventual finality
```

Bitcoin's Proof of Work uses a different mechanism, based on computational work. The OptLottery contract itself does not implement either consensus mechanism: it relies on the chain on which it is deployed.

### Consensus is not lottery fairness
Ethereum validators agree on valid execution and transaction ordering. They do not decide whether `OptLottery` is a well-designed or fair lottery. If the contract permits an unfair action, the network can faithfully execute that action.

---

## 6. Ethereum and the Ethereum Virtual Machine
Ethereum is a blockchain platform that supports programmable applications called smart contracts. Ether (ETH) is its native asset and is used, among other things, to pay transaction fees.

The **Ethereum Virtual Machine (EVM)** is the execution environment for smart contract bytecode. Solidity is a high-level language that a compiler translates into bytecode and related deployment information.

```text
OptLotteryBEFORE.sol
        |
        v
Solidity compiler (solc)
        |
        +--> Deployment / runtime bytecode
        +--> ABI (interface for calling functions)
        |
        v
Deployment transaction
        |
        v
Contract address on Ethereum
        |
        v
Users send calls to the deployed contract
```

The **ABI** (Application Binary Interface) specifies how function calls, arguments and return values are encoded. A wallet, script or frontend uses the ABI to construct calls such as `reveal(42)`.

The EVM is deterministic: given the same preceding state and execution context, valid execution produces the same result. This is crucial for the lottery because each verifying node must agree on the updated commitment records and winner.

Deterministic execution also means that ordinary private server-side randomness is not available automatically to Solidity contracts.

---

## 7. Accounts, wallets and digital signatures
Ethereum has 2 basic kinds of accounts:
| Account type | Description |
|---|---|
| Externally owned account (EOA) | Controlled by a cryptographic private key; can authorize transactions. |
| Contract account | Contains deployed code and state; executes when called, rather than independently originating ordinary transactions. |

An Ethereum address is a 20-byte identifier, usually displayed as `0x` followed by 40 hexadecimal characters.

A wallet manages keys and helps a user sign transactions. It is not the place where the blockchain's ETH balance or contract records are physically stored. Those are part of blockchain state.

```text
Private key --> Public key --> Ethereum address
     |
     +--> Signs a transaction
```

The private key must remain secret. A digital signature lets the network verify authorization without the user publishing that private key.

### Identity in OptLottery
The contract associates commitments with the immediate caller's address:
```solidity
commits[msg.sender] = y;
```

Here `msg.sender` identifies the account that directly called the function. If Alice calls from her EOA, it is Alice's address. If she calls through an intermediary smart contract, it is that intermediary's address.

An address is not proof of a real-world identity. 1 person can control several addresses. The supplied lottery does not implement one-person-one-entry identity verification.

---

## 8. How transactions work
A transaction is an authorized instruction submitted to the blockchain. For a state-changing contract function, the transaction normally contains a destination contract address, encoded function arguments, fee information, a nonce and a signature.

Consider Alice submitting a lottery commitment.

```text
1. Alice chooses a secret number locally.
2. Her application computes its commitment hash.
3. Her wallet encodes commit(hash) and signs a transaction.
4. The transaction is sent to an Ethereum node.
5. It may wait in a pending transaction pool.
6. A block proposer includes it in a block.
7. The network verifies the execution.
8. If successful, the contract records Alice's commitment.
```

The transaction is not guaranteed to execute immediately or in the order Alice expects. Publicly broadcast pending transactions may be observed before inclusion, and private submission routes also exist.

The contract records the commitment using the mapping assignment `commits[msg.sender] = y` only if execution succeeds.

### Transactions vs read-only calls
| State-changing transaction | Read-only simulation (`eth_call`) |
|---|---|
| Submitted to the network for inclusion | Typically executed locally by a node |
| Usually signed by an account | Does not normally require a signed transaction |
| Can change persistent state | Does not persist changes |
| Requires gas fees | Does not charge an on-chain transaction fee |

`startLottery`, `commit`, `reveal`, `complain`, `resolve` and `endLottery` in the supplied contract are state-changing functions. Sending successful transactions to them can update state.

If `require(...)` fails, the call reverts. In a direct transaction to the lottery, its attempted changes are rolled back, although gas already consumed is still charged. A transaction that was included but reverted is different from one that has not been included at all.

---

## 9. Gas and transaction fees
**Gas** measures the computational resources needed to execute Ethereum operations. Reading storage, writing storage, hashing and looping all have gas costs. Fees compensate for network resources and help prevent unlimited computation.

On Ethereum, a transaction's execution fee is generally:
```text
Gas used × effective gas price
```

The effective gas price includes a protocol base fee and a priority fee under the usual Ethereum fee mechanism. Actual costs vary with network conditions and the operations executed.

| Unit | Meaning |
|---|---|
| wei | Smallest ETH denomination |
| gwei | 1,000,000,000 wei; often used for gas prices |
| ETH | 1,000,000,000,000,000,000 wei |

### Gas in OptLottery
The winner calculation iterates over every entry in the `revealed` array:
```solidity
uint total = 0;
for (uint i = 0; i < revealed.length; i++)
    total += reveals[revealed[i]];
```

If the array contains 10 entries, the loop runs 10 times. If it contains 10,000 entries, it runs 10,000 times. Its work grows with the number of entries (`O(n)`).

With sufficiently many entries the finalization transaction could exceed practical or protocol gas limits. The present code also permits duplicate entries and never clears the array, making this risk worse over repeated rounds.

Gas is 1 reason why smart contracts must be designed differently from ordinary server applications.

---

## 10. What is a smart contract?
A smart contract is a program deployed on a blockchain. Its code specifies how callers can inspect or change its state. It is not necessarily a legal contract.

A small Solidity example:
```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

contract Counter {
    uint256 public count;

    function increment() external {
        count += 1;
    }
}
```

When a user submits a successful transaction calling `increment()`, the EVM increments `count` and the network accepts the updated state. The `public` variable automatically exposes a getter function.

Important characteristics:
- The rules are in deployed bytecode, which nodes can execute and verify.
- Contract state persists between transactions.
- Ordinary deployed code cannot simply be edited in place by a website administrator. Some systems deliberately implement upgrade mechanisms; `OptLottery` has none in the supplied source.
- A smart contract does not wake up by itself when the clock reaches a deadline. An external transaction must trigger its execution.
- A programming mistake can be executed just as faithfully as correct logic.

`OptLottery` is therefore the program implementing the lottery rules, not the blockchain itself. Solidity describes the rules; Ethereum executes and records them.

---

## 11. How Solidity interacts with a blockchain
The supplied contract contains several Solidity features that directly connect its logic to the blockchain.

| Code | Blockchain meaning |
|---|---|
| `contract OptLottery` | Defines the program to compile and deploy. |
| `constructor(uint p)` | Initializes the phase duration when deployed. |
| `mapping(address => bytes32) commits` | Stores a commitment hash per caller address. |
| `mapping(address => uint) reveals` | Stores a revealed number per address. |
| `mapping(address => bool) complaints` | Records whether an address has a complaint flag. |
| `address[] revealed` | Stores the ordered list of reveal calls' addresses. |
| `address winner` | Stores the computed winner address. |
| `msg.sender` | Identifies the immediate caller. |
| `block.timestamp` | Supplies the timestamp of the block executing a call. |
| `require(...)` | Rejects execution when a condition is false. |
| `keccak256(...)` | Computes a cryptographic digest. |
| `public` | Allows functions to be called externally or internally. |

These state variables persist in contract storage. Because they have no explicit visibility modifier, their visibility defaults to `internal`, so the compiler does not generate public getters for them.

**Important:** internal visibility is not confidentiality. Ethereum storage and transaction data are generally observable by people with the appropriate tooling. A real lottery secret must be kept off-chain until the reveal phase.

Likewise, `block.timestamp` is a consensus-constrained timestamp, not an independent precise wall clock. Transactions execute only when included, so the contract should not promise exact execution at a deadline.

---

## 12. Why use a blockchain for a lottery?
A lottery involves participants who may not trust one another or a central organizer. They need a way to agree on which entries were submitted, which rules apply and how the winner was determined.

A blockchain can provide a common, independently verifiable environment for this process.

| Lottery requirement | How blockchain helps | Remaining responsibility |
|---|---|---|
| Record entries | Accepted transactions and contract state provide a shared record. | The contract must define valid entries and enforce deadlines. |
| Prevent unilateral changes | There is no ordinary database administrator who can simply edit the deployed contract's storage. | Functions must not permit unauthorized or unintended changes. |
| Verify participation | Calls are associated with authenticated blockchain addresses. | The application must decide whether 1 address equals 1 entry. |
| Calculate a winner | The EVM executes the same selection algorithm for verifying nodes. | The algorithm must actually be fair and manipulation-resistant. |
| Resolve disputes | Participants can submit verifiable evidence to contract functions. | Complaint and resolution logic must be correct. |
| Audit the result | Observers can inspect transaction history and state. | The application should expose useful getters and events. |

The central idea is to replace some trust in an organizer with trust in publicly verifiable rules, cryptography and the underlying network. This is often called **trust minimization**. It does not mean that no assumptions or risks remain.

### Does this particular lottery hold money?
The original and corrected Part 1 contracts select a winning address. On an Ethereum network, callers pay transaction fees to execute their actions. Those network fees are separate from the lottery itself.

Part 2 adds a payable entry of 0.1 ETH and a separate 0.02 ETH reveal bond. A successful draw credits the winner with the entry fees. A valid complaint credits the caller with compensation and a capped gas refund taken from the challenged participant's bond. Prizes, refunds and rewards are claimed through `withdraw()`. [Paid Lottery guide](paid_lottery_guide.md)

```solidity
function withdraw() external {
    uint256 amount = credit[msg.sender];
    require(amount != 0);
    credit[msg.sender] = 0;
    (bool paid,) = payable(msg.sender).call{value: amount}("");
    require(paid);
}
```

---

## 13. The commit–reveal protocol
### Why is randomness difficult on a blockchain?
A traditional application can obtain random numbers privately on a server. But participants may not be able to verify that the server generated them honestly.

A public smart contract has a different challenge. Its execution must be deterministic and verifiable, while its ordinary state and transaction inputs are public. It cannot simply call a private random-number function and have every node independently generate the same trustworthy result.

A **commit–reveal protocol** attempts to address this problem by letting participants choose secret values and commit to them before they are disclosed.

### Stage A: Commitment
Alice privately chooses a number `r` and computes its hash `h`:
```text
r = secret integer
h = Keccak256(ABI_encode(r))
```

Alice sends `h` to the contract, not `r`:
```solidity
function commit(bytes32 y) public {
    require(block.timestamp >= startTime);
    commits[msg.sender] = y;
}
```

The intended property is that Alice is bound to the committed number while other participants cannot feasibly discover it in advance. This depends on the security of the hash, sufficiently unpredictable secret inputs and rules preventing Alice from replacing her commitment later.

### Stage B: Revelation
After commitments should have closed, Alice publishes the original number by calling:
```solidity
function reveal(uint256 rev) public {
    require(block.timestamp >= revealTime);
    revealed.push(msg.sender);
    reveals[msg.sender] = uint(rev);
}
```

A verifier can then hash the revealed number and compare it with the original commitment:
```solidity
keccak256(abi.encode(rev)) == commits[usr]
```

If the hashes match, the number opens the commitment. If they do not, it is an invalid opening (assuming the original commitment was correctly recorded and not subsequently replaced).

In the supplied code, `reveal()` does not perform that comparison. The check is placed in the later complaint and resolution functions instead. The complaint implementation is faulty, as explained in Section 17.

```text
COMMIT                         REVEAL

Private number r               Public number r
      |                               |
      v                               v
Compute hash h                 Compute hash again
      |                               |
      v                               v
Publish h ------------------> Compare with stored h
                                      |
                           Match / mismatch
```

### Stage C — Resolve a disputed opening
Once the resolution window begins, a participant can submit an opening. The original contract replaces the stored opening and decrements the complaint count when the hash matches the commitment.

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

### Hiding and binding
| Property | Meaning in the intended protocol |
|---|---|
| Hiding | Other participants should not be able to learn the secret before revelation. |
| Binding | After committing, a participant should not be able to choose a different opening. |

A hash of a predictable number does not provide effective hiding. For a real application, secrets should be generated using a cryptographically secure random-number generator. A revised commitment format could also include a random salt, the participant address, contract address and round identifier to help bind commitments to their proper context. The supplied contract hashes only the integer, so adding those fields would require changing the corresponding on-chain verification code.

Even a correctly implemented commit–reveal protocol needs a strategy for participants who refuse to reveal. A participant who learns everyone else's secrets may be able to decide whether revealing their own value benefits them. This is known as the **last-revealer problem**.

The present code does not prevent this behavior.

---

## 14. The 5 phases of OptLottery
The constructor stores the phase duration, `period`, in seconds. Calling `startLottery()` initializes the timestamps.

```solidity
constructor(uint p) {
  period = p;
  startTime = 0;
  endTime = 0;
  complainTime = 0;
  compCount = 0;
}

function startLottery() public {
  require (startTime == 0);
  startTime = block.timestamp;
  revealTime = startTime+period;
  complainTime = revealTime+period;
  resolveTime = complainTime+period;
  endTime = resolveTime+period;
}
```

If `t0` is the timestamp at which a lottery starts and `p` is the period, the intended schedule is:
```text
 t0          t0+p        t0+2p       t0+3p       t0+4p
  |------------|------------|------------|------------|---->
      COMMIT        REVEAL      COMPLAIN      RESOLVE     END
```

There are 4 waiting intervals of length `p`, followed by eligibility for finalization.

| Phase | Function | Intended time window | Intended purpose |
|---|---|---|---|
| Start | `startLottery()` | When no round is active | Initialize a round and its deadlines. |
| Commit | `commit(y)` | `[t0, t0+p)` | Publish commitments without revealing secrets. |
| Reveal | `reveal(rev)` | `[t0+p, t0+2p)` | Open previous commitments. |
| Complain | `complain(usr)` | `[t0+2p, t0+3p)` | Challenge invalid openings. |
| Resolve | `resolve(rev)` | `[t0+3p, t0+4p)` | Supply the correct opening. |
| End | `endLottery()` | From `t0+4p` onward | Compute the winner, ideally only if unresolved complaints are absent. |

The intervals above describe the intended protocol, **not the time restrictions actually enforced** by the supplied code. Its phase functions check only lower time boundaries, so earlier functions remain callable in later phases. The initially 0 timestamps also allow several phase functions to be called before the first round starts.

### Example of time scheduling
If `p = 60` seconds and the start transaction executes at 12:00:00:
| Phase | Earliest intended start |
|---|---|
| Commit | 12:00:00 |
| Reveal | 12:01:00 |
| Complain | 12:02:00 |
| Resolve | 12:03:00 |
| End | 12:04:00 |

The blockchain does not automatically invoke `endLottery()` at 12:04:00. Someone must submit a transaction that executes successfully at or after the required timestamp.

The start and finalization functions are public and have no owner restriction. This can reduce dependence on a single organizer, but it does not ensure that someone will actually submit the required transactions.

---

## 15. A complete example with 3 participants
This example illustrates a successful single round under cooperative behavior. Small numbers are used only to make the arithmetic understandable; they are not secure secrets. Hashes are represented symbolically rather than inventing hexadecimal values.

### Step 1: Start the round
Someone calls `startLottery()`. The contract records the start timestamp and computes the reveal, complaint, resolution and end timestamps.

### Step 2: Participants commit
| Participant | Private number (not published yet) | Public commitment |
|---|---:|---|
| Alice | 7 | `H(7)` |
| Bob | 11 | `H(11)` |
| Carol | 19 | `H(19)` |

Here `H(x)` means `keccak256(abi.encode(uint256(x)))`. Each participant submits only their own hash in a separate `commit()` transaction. The contract stores the resulting association in `commits`.

### Step 3: Participants reveal
Assume the participants reveal in the order Alice, Bob, Carol and each submits exactly once. Their transactions execute in that same order.

```text
revealed = [Alice, Bob, Carol]

reveals[Alice] = 7
reveals[Bob]   = 11
reveals[Carol] = 19
```

Because transaction order is part of the blockchain history, observers can determine the resulting array order. It may differ from the order in which the users originally clicked a button in a frontend.

### Step 4: Check openings and allow disputes
An observer can compare each original commitment with the hash of the corresponding revealed number. All 3 openings are correct in this example. Assume no complaints are submitted.

The intended protocol provides complaint and resolution phases to handle incorrect openings. In the actual contract, the winner calculation does not check whether complaints remain unresolved.

### Step 5: Calculate the winner
Once the round reaches `endTime`, someone calls `endLottery()` to record the winner.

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

The steps are:
```text
Total = 7 + 11 + 19 = 37
Number of entries = 3
Index = 37 % 3 = 1
```

The `%` operator calculates the remainder of integer division. Array indices start at 0.

| Index | Participant |
|---:|---|
| 0 | Alice |
| 1 | Bob |
| 2 | Carol |

The contract stores **Bob** in `winner`, because `revealed[1]` is Bob's address.

All verifying nodes agree on this result when given the same preceding state and execution context. However, the arithmetic only demonstrates deterministic winner selection. It does not prove that the inputs, the ordering or the resulting odds are fair.

### What has been recorded on-chain?
The transaction history includes the start, commitment, revelation and finalization calls. The resulting contract state includes the stored winner. There is no dedicated winner event or public `winner` getter in the supplied version, so a user-facing application would need additional tooling or contract changes to display it conveniently.

---

## 16. What blockchain does and does not guarantee
| Blockchain can provide | Blockchain does not automatically provide |
|---|---|
| A common, verifiable transaction history | A guarantee that the lottery rules are correct |
| Cryptographic transaction authorization | Proof that each address belongs to a different person |
| Deterministic contract execution | Unbiased random numbers |
| Tamper resistance under consensus assumptions | Absolute immunity from every chain-level attack |
| Persistent contract state | Private storage for secrets |
| Public evidence of submitted calls | Guaranteed inclusion of a transaction at a deadline |
| Execution of programmed restrictions | Restrictions that the programmer forgot to implement |
| The ability to verify a recorded winner | A guarantee that a prize exists or will be paid |

### Transparency and fairness are different
If a lottery calculates a winner with a biased algorithm, putting it on a blockchain may make that algorithm and its execution easier to inspect. It does not remove the bias.

Similarly, if someone sends an invalid opening but the contract accepts it, the blockchain will record the accepted operation. Nodes check the protocol and the deployed program's rules, not the organizer's intended rules as described in source-code comments.

### Immutability and correctness are different
A historical transaction is difficult to reverse after finality, but state variables can still change through valid contract functions. In this application, a caller can overwrite their own commitment because the code explicitly permits the assignment. That is a permitted state change, not a successful attack against blockchain cryptography.

---

## 17. Limitations of the original application
The following observations are based on direct inspection of the supplied `OptLotteryBEFORE.sol`. They are not a formal security audit. The original source has not been modified, compiled or executed for this guide.

| Source location | Observation | Why it matters |
|---|---|---|
| Lines 21–29 | `period` can be 0. | Intended phase separation can disappear. |
| Lines 49–79 | Phase functions have lower time bounds only and no explicit active-round requirement. | Calls can occur outside intended phases, including some before the first round starts. |
| Lines 49–52 | Commitments can be overwritten. | A participant is not necessarily bound to a value chosen before revelation. |
| Lines 55–60 | Reveal calls need not prove a prior valid commitment, and every call appends an address. | Uncommitted or invalid values can enter the calculation; duplicates can distort it. |
| Lines 63–69 | The hash mismatch `if` statement has an empty body. The next 2 statements execute regardless of the comparison. | Even a correct opening can be complained about; repeat complaints also inflate `compCount`. |
| Lines 72–78 | Resolution does not require an active complaint. | The counter can become inconsistent, and decrementing 0 reverts under Solidity 0.8 checked arithmetic. |
| Lines 82–91 | Finalization never checks `compCount`. | Unresolved complaints do not prevent winner selection, despite the comment above the function. |
| Lines 84–87 | There is no check for a nonempty `revealed` array. | If there are no entries, modulo by 0 causes the transaction to revert. |
| Lines 84–86 | The sum uses checked arithmetic and a loop over all entries. | Very large values can overflow and many entries can make execution too expensive. |
| Lines 87–90 | The contract resets only 3 timestamps. It does not clear the participant array, mappings or complaint count. | Data from old rounds can affect future rounds. |
| Across the contract | No mechanism forces participants to reveal or penalizes withholding; input order and entries can be manipulated. | Deterministic execution does not guarantee unbiased selection. |
| Across the contract | No public getters for state, no dedicated events and no prize logic. | Interfaces, monitoring and real-money operation require more work. |

### Example: an incorrect complaint check
The original `complain()` has an empty `if` body.

```solidity
function complain(address usr) public {
  require(block.timestamp >= complainTime);
  uint rev = reveals[usr];
  if (keccak256(abi.encode(rev))!=commits[usr]) {}
    complaints[usr] = true;
    compCount++;
}
```

The `{}` is an empty block. Solidity ignores indentation when determining the body of this `if`. Both assignments therefore run whenever the preceding `require` succeeds, regardless of the hash comparison.

This illustrates a core lesson of smart contracts: network nodes follow the actual code, not its visual indentation or explanatory comments.

### Design improvements to consider
A more robust lottery would need explicit round identifiers, active-round checks, nonoverlapping phase windows, unique eligible entries, immutable commitments within a round, correct complaint accounting and safe finalization. It would also need a randomness design that addresses withholding and ordering manipulation. A carefully designed commit–reveal protocol or an independently verifiable randomness service are possible approaches, each with its own assumptions and trade-offs.

The Part 1 fixes enforce phase windows and participant eligibility, validate complaints and resolutions, and clear round state before reuse. Part 2 adds ETH accounting and tests the resulting credits, refunds and withdrawals. The guides also discuss limits on computation and participation. [Corrected Part 1 guide](lottery_after_guide.md), [Part 2 Echidna guide](echidna_part2_guide.md)

The goal of this guide is understanding blockchain and the application's architecture, not providing a production-ready correction to the contract.

---

## 18. On-chain vs off-chain components
A typical decentralized application (DApp) has both blockchain and conventional software components.

```text
 OFF-CHAIN                              ON-CHAIN
 +-----------------------+              +----------------------+
 | Website / script      |              | Ethereum network     |
 |                       |              |                      |
 | Generate secret       |              | Deployed OptLottery  |
 | Compute commitment    |  signed      |                      |
 | Show phases/results   | -----------> | Store commitments    |
 | Wallet signs calls    | transactions | Store revelations    |
 |                       |              | Handle complaints    |
 | Read blockchain data  | <----------- | Calculate winner     |
 +-----------------------+   RPC data   +----------------------+
```

| Task | Where it belongs | Reason |
|---|---|---|
| Generate a secret number | Off-chain, in a secure client | A secret must not be published before revelation. |
| Compute a commitment | Off-chain | Only the digest should be sent during commitment. |
| Sign a transaction | Off-chain, in a wallet | Private keys must stay private. |
| Store commitments and openings | On-chain | Participants can independently verify submitted data. |
| Enforce deadlines and validate entries | On-chain | Frontend checks alone can be bypassed by direct contract calls. |
| Compute and record the winner | On-chain in this design | The result can be reproduced from the accepted state and algorithm. |
| Display results and user instructions | Off-chain | A website can provide a convenient interface without controlling the rules. |

The source file defines only the on-chain contract. It does not include a website, wallet integration, secret-generation script or automated transaction scheduler. The diagram describes a possible application architecture, not additional components already implemented in the supplied files.

An **RPC** (Remote Procedure Call) endpoint lets an application submit transactions and query blockchain data. A frontend can use an Ethereum node through this interface. A blockchain explorer is another way to inspect transactions and contract information.

For learning, the contract can be deployed in a simulated EVM environment without using real ETH. Deployment on a public network would introduce real transaction fees and network conditions.

---

## 19. Glossary
| Term | Beginner-friendly definition |
|---|---|
| ABI | The standard interface used to encode and decode contract calls and values. |
| Address | A 20-byte identifier for an Ethereum account. |
| Block | A collection of transactions and related protocol information. |
| Blockchain | A shared ledger whose blocks are cryptographically linked. |
| Bytecode | Compiled instructions executed by the EVM. |
| Calldata | Encoded input supplied to a contract call. |
| Commitment | A value published before its secret opening is disclosed. |
| Consensus | Rules for agreeing on the accepted blockchain history. |
| DApp | An application that uses decentralized infrastructure, often smart contracts. |
| Deployment | Creating a contract account containing compiled code. |
| Digital signature | Cryptographic evidence that a private key authorized a message or transaction. |
| ETH | Ethereum's native asset, used to pay transaction fees. |
| EVM | Ethereum's deterministic smart contract execution environment. |
| Finality | A protocol condition after which reversing accepted history is especially difficult under the network's security assumptions. |
| Gas | A measure of computational resources consumed by Ethereum execution. |
| Hash | Fixed-length digest produced from input data. |
| Keccak-256 | The hash function used by the lottery's commitment verification. |
| Mapping | A Solidity key-value data structure. |
| Mempool | A node's pool of pending transactions that may be included in blocks. |
| Modulo | The remainder of integer division; written `%` in Solidity. |
| Node | A computer running blockchain software. |
| Off-chain | Outside the blockchain's recorded execution and state. |
| On-chain | Part of blockchain transactions, execution or state. |
| Opening / revelation | Publishing the secret value associated with a commitment. |
| Private key | A secret cryptographic value used to authorize transactions. |
| Proof of Stake | A consensus approach based on validators staking assets. |
| Revert | Termination of a failed call with rollback of its attempted state changes. |
| RPC | An interface for requesting operations or data from a node. |
| Smart contract | A program deployed to a blockchain and executed when called. |
| Solidity | A high-level language for EVM smart contracts. |
| State | The current data maintained by the blockchain or a contract. |
| Storage | Persistent smart contract data. |
| Transaction | An authorized instruction submitted for blockchain execution. |
| Validator | A participant in Ethereum's Proof-of-Stake consensus. |
| Wallet | Software or hardware that helps users manage keys and sign transactions. |

---

## 20. Summary and references
Blockchain provides the shared infrastructure on which the lottery operates. Ethereum provides programmable execution, and Solidity is the language used to define the lottery's rules.

```text
Blockchain  = shared and verifiable history
Ethereum    = blockchain with smart contract execution
EVM         = execution environment
Solidity    = programming language
OptLottery  = application implementing lottery rules
```

The intended lottery collects commitments, reveals their original values, allows complaints and resolutions, and uses those values to compute a winner. Ethereum provides a shared record and deterministic execution so the process can be independently verified rather than relying solely on a private lottery server.

The principal reason for using blockchain here is **verifiable coordination among participants who may not trust each other or a central operator**. Blockchain alone does not guarantee confidentiality, unbiased randomness, correct dispute handling, timely execution or safe payouts. These are properties the protocol and contract must explicitly achieve.

### References for further study
**Application source:** `OptLotteryBEFORE.sol` (92 lines), supplied by the user. Source line references in Section 17 refer to this original version.

**General conceptual reading:** The following official documentation links are provided for further study; this guide is a source-based application explanation combined with general Ethereum knowledge, not a live documentation review.

- [Ethereum: What is Ethereum?](https://ethereum.org/en/what-is-ethereum/)
- [Ethereum developer documentation](https://ethereum.org/en/developers/docs/)
- [Ethereum: Blocks](https://ethereum.org/en/developers/docs/blocks/)
- [Ethereum: Transactions](https://ethereum.org/en/developers/docs/transactions/)
- [Ethereum: Gas and fees](https://ethereum.org/en/developers/docs/gas/)
- [Ethereum: Proof of Stake](https://ethereum.org/en/developers/docs/consensus-mechanisms/pos/)
- [Solidity 0.8.22 documentation](https://docs.soliditylang.org/en/v0.8.22/)
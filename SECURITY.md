# Security policy

## Reporting a vulnerability

Please do not open a public issue for a security problem. Report it privately
through the "Report a vulnerability" button on this repository's Security tab,
which opens a private advisory with the maintainers. We will acknowledge the
report and work with you on a fix and a coordinated disclosure.

## Scope

This repository is the interface standard, its reference implementations, and
its tests.

The standard itself is the `DatapointProvider` interface. Its one read choice
calls the distributor's implementation with the reader's authority, so a
consumer's exposure to a distributor is that distributor's package: a consumer
vets it as it decides to trust the distributor's data. The choice itself
refuses a returned `distributor` that is not a signatory of the provider
contract, so no implementation can publish under another distributor's name.
The properties the interface asks of every implementation are that the
`distributor` is never taken from a payload, that a payload which does not
authenticate fails the choice, and that the choice fails once ledger time is
past `expiresAt`. A defect in an implementation is fixed by its distributor
upgrading its package.

The reference pull implementation's security-relevant surface is concentrated
in the `canton-data-standard-codecs` utility library, where an off-ledger ECDSA
signature over a structural hash of the payload is checked on-ledger. It is a
library distributors may share, not part of the standard, and we still treat
defects in it as vulnerabilities:

- the structural hash in `DataStandard.Codecs.StructuralHash` and the signed
  envelope in `DataStandard.Codecs.Envelope`, where a mismatch between an
  off-ledger signer and the on-ledger check is a correctness and trust issue.
  Injectivity is the security property the scheme has to hold: a
  non-injective hash would let two distinct payloads collide on the same
  digest, and so let a signature be reused for a payload the distributor never
  signed. The type tags on `DataValue` nodes and the count prefixes in the
  combinators exist for exactly this reason, and the golden vectors in
  `tests-codecs` pin the scheme,
- the decoding of an `EncodedDatapoint` payload in
  `DataStandard.Codecs.Encoded`, and
- `verifyDataPoint` in `DataStandard.Codecs.Verify`, including the replay
  window (`expiresAt`).

Because the codecs package is an upgradable utility package, a defect here is
fixable in a new version without an ecosystem migration. An interface package
is not, which is why the interface package holds no logic beyond the call into
the implementation and the signatory check on what it returns.

The reference producers and consumers are illustrative, not production code.

## Known risks

These follow from the design and are not defects to report. Each is documented
where a producer or consumer meets it.

- **A distributor runs code with the reader's authority.** The read choice runs
  the distributor's implementation with the actor's authority, and only vetted
  packages run. A consumer that exercises a provider chosen by its
  counterparty, as a party holding assets, lends that authority to code the
  counterparty picked. Where the distributor is itself the counterparty, such
  as a market maker quoting its own prices, choosing the provider yourself
  does not help: read as a party that holds nothing worth taking. See the
  consumer guide, "What you trust".
- **A data point chosen by a counterparty is chosen to suit it.** Every check
  can pass on genuine data while the counterparty picks, among all the data
  points the consumer's gates accept, the one that favours it. See the
  consumer guide, "Checks that are yours, not the standard's".
- **The reference pull provider does not bind its key to a party.** The signed
  envelope carries no distributor, so a party that copies a distributor's
  public key into its own provider serves that distributor's payloads under its
  own name. See the producer guide, "The reference implementation".
- **The reference structural hash truncates times to milliseconds.** The
  reference decode accepts a finer `DVTime`, so whoever submits a signed
  payload can change the sub-millisecond part of its times without breaking the
  signature. See the producer guide, "The reference implementation".

## Supported versions

The standard is pre-release, on the `0.4.0` version line: every package is at
`0.4.0` (see [CHANGELOG.md](CHANGELOG.md)). Fixes land on the current version
line until the first tagged release, after which this section will track which
versions receive security updates.

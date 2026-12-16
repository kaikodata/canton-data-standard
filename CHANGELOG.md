# Changelog

Notable changes to the Canton Data Standard packages, newest first. All packages
share one version line while the standard is pre-release, except that a package
whose compiled form (its package id) and dependencies are unchanged keeps its
previous version, and so its identity.

## [0.4.0] — Unreleased

### Added

- `canton-data-standard-datapoint-v1` — **the standard is now one interface,
  `DatapointProvider`, with one non-consuming read choice,
  `DatapointProvider_Decode`**, for pushed and pulled data alike. The choice
  takes `encodedDatapoint : EncodedDatapoint`, `extraArgs : ExtraArgs` and
  `actor`, and returns a `DatapointView`. Its body calls the interface method
  `datapointProvider_decodeImpl`, so each distributor's own implementation
  runs. For a pushed data point the `EncodedDatapoint` is empty and the choice
  returns the data point the contract holds. For a pulled one it carries the
  payload and its proof of origin in the distributor's own encoding: the
  implementation authenticates it and returns the view, or fails. A consumer
  references a data point as `(ContractId DatapointProvider, EncodedDatapoint)`
  in both models, reads both with the same choice, and depends on
  `types-v1` and `datapoint-v1` only.
- `DatapointProvider_Decode` refuses a returned `distributor` that is not a
  signatory of the provider contract (`"distributor is not a signatory of the
  provider"`). The check sits in the interface's choice body, where no
  implementation can skip it, so a provider cannot publish under another
  distributor's name. A provider signed by its distributor is unaffected.
- `SECURITY.md` lists the known risks of the design: the reader's authority
  lent to a provider its counterparty chose, a counterparty choosing the data
  point that suits it, and two limits of the reference pull provider.
- `DatapointView.expiresAt : Time`, mandatory in both delivery models. A pushed
  data point had no expiry before. An implementation fails the read once ledger
  time is past it (the boundary instant is still served), and a distributor
  archives an expired publication instead of leaving it on the ledger.
- `extraArgs : ExtraArgs` on the read choice, a `context` (`ChoiceContext`) and
  a `meta` (`Metadata`) modelled on the token standard's, built on the
  standard's own `DataValue`. It lets an implementation take further inputs
  without the interface changing. The reference implementations read nothing
  from it.
- `canton-data-standard-types-v1` — `DataValue` gains `DVContractId`, a
  contract id of any template, carried at the marker interface `DataContract`
  (`DataContractId`), the token standard's `AV_ContractId` and `AnyContract`
  under this standard's names. A choice context can now hand an implementation
  a contract to read, such as the entitlement a pull read is gated on, which
  `types-v1` being never upgraded would otherwise rule out until a `-v2`.
  Every `AnyValue` now converts to a `DataValue`. `DataStandard.Codecs.Values`
  has `ToDataValue`/`FromDataValue` instances for `ContractId t`, through
  `coerceContractId`, and `lookupFieldEither` names the type `ContractId`.
- `canton-data-standard-codecs` — the structural hash refuses a `DVContractId`
  (`"a contract id has no structural hash: a signed payload cannot carry
  one"`, `contractIdHasNoHash`): inside a transaction a contract id renders as
  `"<contract-id>"`, so any hash of it would cover every contract id alike. A
  signed payload never carries one; a pull provider refuses it before checking
  the signature.
- `DatapointProviderView`, the interface view: `distributor`, and
  `datapoint : Optional DatapointView`, which is `Some` for a contract that
  holds its data point, so a query store or an interface-filtered stream still
  reads pushed data from the view, and `None` for a pull provider.
- `canton-data-standard-codecs` — `DataStandard.Codecs.Encoded`:
  `encodeSignedDataPoint` and `decodeSignedDataPoint`, the encoding of a signed
  payload and its signature as an `EncodedDatapoint`'s values (`publishedAt`,
  `expiresAt`, `schemaVersion`, `values`, `signature`). The decode is strict.
- `examples/signed-datapoint-producer`, the reference pull implementation: a
  `SignedDatapointProvider` template that holds a public key and verifies
  through the codecs library under `v3-datapoint-hash`. It replaces
  `examples/distributor-key-producer`.
- `canton-data-standard-codecs` — codec id `v3-datapoint-hash`
  (`v3DataPointHashCodecId`): a distributor signs the envelope's root hash
  under a variant tagged with the codec id,
  `sha256("v3-datapoint-hash|1|<root>")`, instead of the bare root. A signature
  made under a v3 key can no longer be presented as one made in another
  protocol under the same key, or the reverse, unless that protocol signs a
  32-byte digest its caller supplies: the tag is in the hash's input, not in
  the signed bytes. The root hash is computed as
  before. Pinned by new golden vectors, and by a signature fixture from the
  Python reference signer. Off-ledger signers must implement the tag before
  publishing a key under the new id.
- `canton-data-standard-codecs` — `DataStandard.Codecs.Envelope.signingHash`,
  the hash a signature under a given codec id commits to (`None` for a codec
  the package does not implement), and `signingHashOfRoot`, the same from a
  root hash alone, which re-verifies stored evidence from its `canonicalHash`
  and the key's codec id.
- `canton-data-standard-types-v1` — `DataValue` gains `DVRelTime`, a duration
  such as a funding interval or a tenor, with `ToDataValue`/`FromDataValue`
  instances in `DataStandard.Codecs.Values` and the type name `RelTime` in
  `lookupFieldEither`'s errors.
- `canton-data-standard-codecs` — structural hash tag `relTime`, the duration
  as integer microseconds (`convertRelTimeToMicroseconds`), its full precision,
  pinned by new golden vectors. Unlike `time`, which hashes in milliseconds,
  nothing is truncated. Off-ledger signers must implement the tag before
  emitting a duration. The producer guide now tabulates every scalar's tag and
  rendering.

### Changed

- **Breaking:** `PublishedDataPoint`, `PublishedDataPointView` and
  `PublishedDataPoint_Fetch` are replaced by `DatapointProvider`,
  `DatapointView` and `DatapointProvider_Decode`, in the same package and
  module (`canton-data-standard-datapoint-v1`, `DataStandard.DataPointV1`). A
  producer implements `datapointProvider_decodeImpl` and gives every data
  point an `expiresAt`; a consumer exercises `DatapointProvider_Decode` with an
  empty `EncodedDatapoint` where it exercised `PublishedDataPoint_Fetch`. The
  read choice now runs the distributor's code with the reader's authority: a
  consumer trusts a distributor's package as it trusts the distributor.
- **Breaking:** verification moves from the consumer to the distributor. A
  consumer of pulled data no longer reads a key and calls `verifyDataPoint` in
  its own choice: it passes the payload to `DatapointProvider_Decode` and the
  distributor's implementation verifies it. A verification fix therefore ships
  by the distributor upgrading its package, and consumers do not rebuild.
- **Breaking:** the hash logic is no longer part of the standard. The signature
  scheme, the hash, the wire encoding and the codec ids are internal to each
  distributor, and the interface packages name none of them.
  `canton-data-standard-codecs` stays in the repository as a library
  distributors may share, and the reference pull provider uses it, but nothing
  in it is normative: its golden vectors pin the library, not the standard.
  The hashes themselves are unchanged, so every golden vector and every
  external-signer fixture still holds.
- **Breaking:** `SignedDataPoint` and `VerifiedDataPoint` move from
  `canton-data-standard-types-v1` to `canton-data-standard-codecs`, module
  `DataStandard.Codecs.Envelope`. They are library types now, and so no longer
  serializable: a template stores an `EncodedDatapoint` instead.
  `VerifiedDataPoint` gains `expiresAt`. The types package holds `DataValue`,
  `Values`, `InstrumentId` and `Metadata` only.
- **Breaking:** `canton-data-standard-codecs` — `verifyDataPoint` takes the
  distributor, the public key and the codec id directly
  (`verifyDataPoint distributor publicKey payloadCodec now payload signature`),
  which is what `verifyDataPointWith` did. `verifyDataPointWith` and the
  `DistributorKeyView` form are removed, and with the view the `signMethod` and
  `hashMethod` checks and their `"unsupported sign method"` and `"unsupported
  hash method"` messages. Failures are checked in the order `"unsupported
  payload codec"`, `"published after expiry"`, `"payload expired"`, `"invalid
  signature"`. The package no longer depends on an interface package.
- `examples/datapoint-consumer` is the one reference consumer for both models:
  its `AcceptTrade` choice takes the provider's contract id, the
  `EncodedDatapoint` and the `extraArgs` as arguments, settles off a pushed
  price and off a signed one, and the package depends on the two interface
  DARs only. `examples/distributor-key-consumer` is removed. The other
  examples and the test fixtures implement or read `DatapointProvider`.
- **Breaking:** `canton-data-standard-utils-v1` is renamed
  `canton-data-standard-types-v1`, and its module `DataStandard.Utils`
  `DataStandard.TypesV1`. The package is now never smart-contract-upgraded,
  like the interface packages: the interface's views are built from its
  types, so a new version of it is a new version of that interface anyway, and
  a breaking change to it is a new `-v2` package. Its `daml.yaml` loses the
  `upgrades:` baseline, and `make upgrade-check`, which checked only this
  package, is removed from the Makefile and from `make ci` together with
  `upgrade-baselines/`. The types themselves are unchanged apart from
  `DVRelTime` and the `AnyValue` to `DataValue` rename below, and the
  structural hash does not depend on package or module names, so hashes are
  unchanged too. Code importing
  `DataStandard.Utils` imports `DataStandard.TypesV1`, and a `data-dependency`
  on the `canton-data-standard-utils-v1` DAR becomes one on
  `canton-data-standard-types-v1`.
- **Breaking:** the helper code moves from `canton-data-standard-utils-v1` to
  `canton-data-standard-codecs`, new module `DataStandard.Codecs.Values`: the
  `ToDataValue` and `FromDataValue` classes and their instances, `insertField`,
  `insertOmittableField`, `lookupField`, `emptyMetadata`, `sequenceOptional`
  and `traverseTextMap`. Apart from the `AnyValue` to `DataValue` rename
  below, names, signatures and behaviour are unchanged, so hashes are too.
  The types package now holds type
  definitions only, so a fix to a helper ships as a codecs release and never touches the
  types every interface package depends on. Code calling a helper imports it
  from `DataStandard.Codecs.Values` instead of `DataStandard.Utils`, and a
  push-path producer or consumer that calls one gains a `data-dependency` on
  `canton-data-standard-codecs`, which it did not need before.
- **Breaking:** the value type `AnyValue` is renamed `DataValue`, so it can be
  in scope beside the token standard's `Splice.Api.Token.MetadataV1.AnyValue`
  without a qualified import. Its constructors keep their meaning and change
  prefix from `AV` to `DV` (`AVInt` becomes `DVInt`, `AVNull` becomes
  `DVNull`, and so on, `DVInstrumentId` included). In
  `canton-data-standard-codecs`, the `ToAnyValue` and `FromAnyValue` classes
  become `ToDataValue` and `FromDataValue`, their methods `toAny` and `fromAny`
  become `toDataValue` and `fromDataValue`, `anyValueType` becomes
  `dataValueType`, and `lookupFieldEither` names the type `DataValue` in its
  errors. The structural hash tags (`int`, `text`, ...) do not depend on the
  constructor names, so hashes are unchanged and every golden vector still
  holds. Payloads on the wire do change: the ledger API and the JSON API name
  a variant by its constructor, so an off-ledger producer or consumer that
  builds or reads `DataValue` JSON by hand changes each tag from `AV*` to
  `DV*` (`{"tag": "AVText", ...}` becomes `{"tag": "DVText", ...}`).
- `canton-data-standard-codecs` — **breaking:** `dataPointHashCodecId` is
  removed, replaced by `v2DataPointHashCodecId` (`"v2-datapoint-hash"`, the
  value it held) and `v3DataPointHashCodecId` (`"v3-datapoint-hash"`). Code
  that publishes a key fails to compile until it names the codec its signer
  implements: a signer that signs the bare root keeps `v2DataPointHashCodecId`,
  and moves to `v3DataPointHashCodecId` only together with its signer.
- `canton-data-standard-codecs` — `verifyDataPoint` verifies both codec ids,
  chosen by the codec id its caller passes: under `v2-datapoint-hash` it checks
  a signature over the bare root, and a signature over the bare root fails
  under `v3-datapoint-hash` (`"invalid signature"`). Any other codec is
  `"unsupported payload codec"`. Domain separation therefore holds for an
  implementation that pins v3, as the reference pull provider does.
- `VerifiedDataPoint.canonicalHash` stays the payload's structural root hash
  under both codecs, so it is the same join key for the same payload whichever
  codec signed it. `DataStandard.Codecs.Envelope.signingHashOfRoot` gives the
  hash a signature covers from it and the codec id.
- Every package is at 0.4.0, the examples and tests included.
  `canton-data-standard-types-v1` starts at 0.4.0 on the same version line. It
  replaces `utils-v1` 0.3.0 without upgrading it: a participant vets it as a
  new package name.
- `canton-data-standard-datapoint-v1` 0.4.0 defines a different interface from
  0.3.0 under the same package name. Interfaces never upgrade, and an
  interface's package id is its identity, so a consumer on 0.4.0 cannot read a
  data point published through 0.3.0, nor the reverse: **producers and
  consumers must move to 0.4.0 together**, as they did for 0.3.0. A producer
  moves by publishing a template that implements `DatapointProvider`.
  Smart-contract upgrading never removes an `interface instance`, so an
  upgrade of a template implementing the 0.3.0 `PublishedDataPoint` cannot
  swap that instance for a 0.4.0 one: the 0.4.0 implementation goes in a new
  package name, or in an upgrade that keeps both instances. A participant that
  already has `datapoint-v1` 0.3.0 refuses the 0.4.0 DAR as an upgrade of it.
  This is a breaking interface change taken as a version bump instead of a
  `-v2` package because the standard is still pre-release.
- `dars/` holds the 0.4.0 DARs only. Contracts published under 0.3.0 are read
  with the 0.3.0 DARs, attached to the
  [v0.3.0 release](https://github.com/kaikodata/canton-data-standard/releases/tag/v0.3.0),
  for as long as such contracts are live.
- `canton-data-standard-codecs` defines the `ToDataValue` and `FromDataValue`
  classes, and each codecs version has its own package id, so each version
  defines its own classes: an instance written against codecs 0.4.0 is not an
  instance of another version's class. Every package in one build takes the
  same codecs version.

### Removed

- `canton-data-standard-distributor-key-v1`, with the `DistributorKey`
  interface, `DistributorKeyView` and `DistributorKey_Fetch`. A distributor's
  key is internal to its `DatapointProvider` implementation and no longer
  published through the standard. `DistributorKey` contracts built on 0.3.0
  stay readable with the 0.3.0 DARs.
- From the standard's normative content: the signed envelope, the codec ids
  `v2-datapoint-hash` and `v3-datapoint-hash`, `verifyDataPoint` and the golden
  vectors. They remain in `canton-data-standard-codecs` and its tests as a
  shared library.
- `examples/distributor-key-producer` and `examples/distributor-key-consumer`,
  replaced by `examples/signed-datapoint-producer` and the single
  `examples/datapoint-consumer`.

### Deprecated

- `canton-data-standard-codecs` — `v2-datapoint-hash` is deprecated.
  `verifyDataPoint` accepts it through 0.4.x and refuses it from 0.5.0
  (`"unsupported payload codec"`). `signingHashOfRoot` keeps answering for it
  after that, so evidence signed under v2 stays re-verifiable. An
  implementation that still signs under v2 moves its signer and its provider
  to `v3-datapoint-hash` together, as a key rotation.

## [0.3.0] — 2026-11-05

### Added

- `canton-data-standard-utils-v1` — `AnyValue` gains `AVParty` and
  `AVInstrumentId`, with `ToAnyValue`/`FromAnyValue` instances, so a payload can
  carry a party and an instrument id through `insertField`/`lookupField`. The
  new `InstrumentId` record mirrors the token standard's
  `Splice.Api.Token.HoldingV2.InstrumentId` (`admin`, `id`) without importing
  it.
- `canton-data-standard-utils-v1` — `AnyValue` gains `AVDate`, with
  `ToAnyValue`/`FromAnyValue` instances, so a calendar date the source gives
  without a time of day (a maturity, ex-dividend or index level date) is carried
  as a Daml `Date` instead of a `Time` at midnight UTC.
- `canton-data-standard-utils-v1` — `AnyValue` gains `AVNull`, a field sent
  with no value, and `ToAnyValue`/`FromAnyValue` instances for `Optional a`
  (`None` as `AVNull`, `Some v` as `v`), so a schema can declare an optional
  field such as `Optional Int` (`AVInt` or `AVNull`) instead of a sentinel. A
  field set to `AVNull` and an absent field are different payloads with
  different hashes: each schema must state which form every optional field
  uses.
- `canton-data-standard-codecs` — structural hash tag `null`, a variant with no
  fields (`sha256("null|0")`), pinned by new golden vectors. Off-ledger signers
  must implement the tag before emitting a null.
- `canton-data-standard-codecs` — `LookupError` gains `NoValue`, returned by
  `lookupFieldEither` for an `AVNull` field read at a type that is not
  `Optional`. `ExpectedType` names `Optional a`, and `anyValueType` names a
  collection mixing one type with nulls after its `Optional`, at every depth
  (`[[Optional Int]]` for inner lists with gaps).
- `canton-data-standard-utils-v1` — `insertOmittableField` writes an optional
  field in the absent form, leaving the key out for `None`, beside
  `insertField`, which writes `None` as `AVNull`. `canton-data-standard-codecs`
  — `lookupOmittableFieldEither` reads that form back: `Right None` for an
  absent key, `NoValue` for an `AVNull`.
- `canton-data-standard-codecs` — structural hash tags `party` (the full party
  id text) and `instrumentId` (the record `admin`, `id`), pinned by new golden
  vectors. Off-ledger signers must implement both tags before emitting either
  value.
- `canton-data-standard-codecs` — structural hash tag `date`, the date as
  integer days since 1970-01-01 (`dateToDays`), pinned by new golden vectors.
  Off-ledger signers must implement the tag before emitting a date.
- `canton-data-standard-codecs` — `DataStandard.Codecs.Lookup.lookupFieldEither`,
  a `lookupField` that says why it found nothing: `Missing` for an absent field,
  `WrongType` (naming the expected and actual types) for one held at another
  type. Same strict read, with no coercion; `lookupField` is unchanged.
- `make upgrade-check`, part of `make ci`: utils-v1 is checked as a
  smart-contract upgrade of its last release, kept in `upgrade-baselines/`.

### Changed

- `canton-data-standard-datapoint-v1` 0.3.0 is rebuilt against utils-v1 0.3.0,
  so `PublishedDataPoint` has a new package id, and an interface's package id is
  its identity. A consumer on 0.2.0 cannot fetch a data point from a producer on
  0.3.0, even one whose payload uses none of the new values: **producers and
  consumers must move to 0.3.0 together.** This is a breaking interface change
  taken as a version bump rather than a `-v2` package because the standard is
  still pre-release.
- `canton-data-standard-distributor-key-v1` moves to 0.3.0 with the rest of the
  version line. Its source is unchanged, but the version is part of the package
  id, so `DistributorKey` gets a new identity: distributors must re-publish and
  re-disclose their key contracts under 0.3.0 for consumers on codecs 0.3.0.
- `quote-1` semantics clarified, with no change to its fields
  ([#18](https://github.com/kaikodata/canton-data-standard/issues/18)): `price`
  is a reference price with no trade size attached, derived by a methodology
  the distributor documents in `metadata` on the push path and out of band on
  the pull path, where a signed payload carries no `metadata`; a price
  executable at a given size belongs under a schema of its own. For a price
  derived from a pool or an order book, `priceTime` is the time of the last
  trade or book change the price reflects, not the time the distributor read
  it.
- `quote-consumer` and `distributor-key-consumer` bound the age of the quote's
  `priceTime` as well as `publishedAt` (`"price too stale"`), so a fresh
  publication of a market that has stopped trading is rejected. The market age
  has its own bound, `maxPriceAge`, beside `maxQuoteAge`, so a buyer can demand
  a recent publication and still accept a quiet market. A `priceTime` after
  `publishedAt` is rejected (`"price time after publication"`), so a negative
  market age cannot read as fresh.

## [0.2.0] — 2026-09-16

### Interfaces

- `canton-data-standard-datapoint-v1` — the `PublishedDataPoint` interface: a
  key/value payload (`values`), `publishedAt`, `schemaVersion` and `metadata`,
  read through the `PublishedDataPoint_Fetch` choice.
- `canton-data-standard-distributor-key-v1` — the `DistributorKey` interface: a
  long-lived contract publishing a distributor's secp256k1 public key, its hash
  and signature methods, and the payload codec its signatures cover.
- `canton-data-standard-utils-v1` — the shared data types: `AnyValue`/`Values`,
  `Metadata`, and the signed and verified payload records (`SignedDataPoint`,
  `VerifiedDataPoint`).
- `canton-data-standard-codecs` — the utility library, and the only executable
  code in the standard: the structural hash, the `v2-datapoint-hash` envelope,
  the `verifyDataPoint` signature checks, and the `Quote` record with its
  `Values` codec. No `-v1` suffix, because any two versions of a utility package
  are upgrade-compatible.

### Examples

- `datapoint-producer` / `datapoint-consumer` — publishing and reading a
  key/value payload through the interface, field by field.
- `quote-producer` / `quote-consumer` — the same interface for a price quote,
  encoded and decoded through the codecs library's `Quote`.
- `distributor-key-producer` / `distributor-key-consumer` — the pull path: the
  distributor publishes a key and signs a quote off-ledger; the consumer
  verifies inside its own choice through the codecs library, then decodes.
- `switching-distributor-direct`, `switching-distributor-marketmaker` and
  `switching-consumer` — one consumer reading the same feed from two
  structurally different distributors unchanged, and cross-checking the two.

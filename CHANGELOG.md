# Changelog

Notable changes to the Canton Data Standard packages, newest first. All packages
share one version line while the standard is pre-release, except that a package
whose compiled form (its package id) and dependencies are unchanged keeps its
previous version, and so its identity.

## [0.4.0] — Unreleased

### Added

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

- **Breaking:** `canton-data-standard-utils-v1` is renamed
  `canton-data-standard-types-v1`, and its module `DataStandard.Utils`
  `DataStandard.TypesV1`. The package is now never smart-contract-upgraded,
  like the interface packages: `PublishedDataPoint`'s view is built from its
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
- `canton-data-standard-codecs` — `verifyDataPoint` verifies both codec ids
  during the transition, chosen by the key's `payloadCodec`: a
  `v2-datapoint-hash` key still verifies its bare-root signatures, and a
  signature over the bare root fails under a `v3-datapoint-hash` key
  (`"invalid signature"`). Any other codec is still `"unsupported payload
  codec"`. Domain separation therefore holds only for keys a distributor
  publishes under v3: a consumer that requires it checks
  `kv.payloadCodec == v3DataPointHashCodecId` before verifying, or pins the
  codec through `verifyDataPointWith`.
- `canton-data-standard-codecs` — **breaking:** `verifyDataPoint` checks the
  key's declared scheme under both codec ids: `signMethod` must be
  `"secp256k1"` and `hashMethod` `"SHA-256"`, compared exactly, the values
  `DistributorKeyView` documents. A key declaring any other scheme, including
  another spelling of the same one (`"SHA256"`, `"sha-256"`, `"SECP256K1"`),
  fails with the new messages `"unsupported sign method"` or `"unsupported
  hash method"`, instead of being checked as secp256k1 over SHA-256 anyway. A
  key that verified under 0.3.0 with such a spelling fails under 0.4.0 until
  its distributor republishes it with the exact values. Failures are now checked in the
  order `"unsupported payload codec"`, `"unsupported sign method"`,
  `"unsupported hash method"`, `"published after expiry"`, `"payload
  expired"`, `"invalid signature"`. Keys that already publish these two values,
  as the examples and Kaiko's products do, verify as before.
  `verifyDataPointWith` takes no key view and checks no scheme.
- `canton-data-standard-codecs` — **breaking:** `verifyDataPointWith` takes the
  key's codec id after the public key, since a caller that pins the key also
  pins what it signs, and checks it first (`"unsupported payload codec"`).
- `VerifiedDataPoint.canonicalHash` stays the payload's structural root hash
  under both codecs, so it is the same join key for the same payload whichever
  codec signed it. It does not name the codec: evidence kept for re-verifying
  later stores the key's `payloadCodec` beside the
  `canonicalHash`/`signature`/`publicKey` triple, as
  `examples/distributor-key-consumer`'s `SignedQuoteTradeSettlement` now does.
- `canton-data-standard-codecs` and `canton-data-standard-datapoint-v1` move
  to 0.4.0, with the examples and tests, and `canton-data-standard-types-v1`
  starts at 0.4.0 on the same version line. It replaces `utils-v1` 0.3.0
  rather than upgrading it: a participant vets it as a new package name.
- `canton-data-standard-datapoint-v1` 0.4.0 is rebuilt against types-v1 0.4.0.
  Its source changes only in the import of `DataStandard.TypesV1`, but
  `PublishedDataPoint` gets a new package id, and
  an interface's package id is its identity. Interfaces never upgrade, so the
  0.3.0 and 0.4.0 `PublishedDataPoint` are two interfaces that share a name. A
  consumer on 0.4.0 cannot fetch a data point published through 0.3.0, nor the
  reverse: **producers and consumers must move to 0.4.0 together**, as they did
  for 0.3.0. A producer moves by publishing a template that implements the
  0.4.0 interface. Smart-contract upgrading never removes an
  `interface instance`, so an upgrade of a template implementing 0.3.0 cannot
  swap that instance for a 0.4.0 one: the 0.4.0 implementation goes in a new
  package name, or in an upgrade that keeps both instances. A participant that
  already has `datapoint-v1` 0.3.0 refuses the 0.4.0 DAR: `dpm upgrade-check
  --participant` fails with `NOT_VALID_UPGRADE_PACKAGE`, because
  `PublishedDataPointView`'s fields now take their types from `types-v1`
  instead of `utils-v1`, a different package name. This is a breaking
  interface change taken as a version bump rather than a `-v2` package because
  the standard is still pre-release.
- `dars/` holds the 0.4.0 DARs only. Contracts published under 0.3.0 are read
  with the 0.3.0 DARs, attached to the
  [v0.3.0 release](https://github.com/kaikodata/canton-data-standard/releases/tag/v0.3.0),
  for as long as such contracts are live.
- `canton-data-standard-codecs` defines the `ToDataValue` and `FromDataValue`
  classes, and each codecs version has its own package id, so each version
  defines its own classes: an instance written against codecs 0.4.0 is not an
  instance of another version's class. Every package in one build takes the
  same codecs version.
- `canton-data-standard-distributor-key-v1` keeps its 0.3.0 identity: its
  source changes only in a doc comment, whose `payloadCodec` example now reads
  `"v3-datapoint-hash"` instead of the nonexistent `"v2-quote-hash"`. The edit
  swaps one comment line for one, so no source location moves and the package
  id stays `6fffac23…`; adding or removing a line would change it. The
  committed 0.3.0 DAR is rebuilt so its embedded source carries the corrected
  comment. The package does not depend on the types package either, so
  `DistributorKey` contracts built on 0.3.0 stay readable by consumers
  depending on codecs 0.4.0. The one exception is a producer whose `DistributorKey` spells
  `signMethod` or `hashMethod` other than `"secp256k1"` and `"SHA-256"`: it
  republishes the key before its consumers move to codecs 0.4.0.

### Deprecated

- `canton-data-standard-codecs` — `v2-datapoint-hash` is deprecated.
  `verifyDataPoint` and `verifyDataPointWith` accept it through 0.4.x and
  refuse it from 0.5.0 (`"unsupported payload codec"`). `signingHashOfRoot`
  keeps answering for it after that, so evidence signed under v2 stays
  re-verifiable. Removing it from verification protects only consumers built
  on 0.5.0: a consumer built on any earlier release accepts bare-root
  signatures for as long as a v2 key is trusted. Distributors should therefore
  publish a fresh key under `v3-datapoint-hash` and archive their v2 keys
  without waiting for 0.5.0.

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

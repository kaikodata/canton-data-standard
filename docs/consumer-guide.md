# Consumer guide

How to read published data through the standard while staying independent of
every distributor's package.

## Depend only on the interface

Your `daml.yaml` takes `data-dependencies` on the standard's DARs and nothing
from any distributor:

```yaml
data-dependencies:
  - <path-to>/canton-data-standard-utils-v1-0.4.0.dar
  - <path-to>/canton-data-standard-datapoint-v1-0.4.0.dar
  - <path-to>/canton-data-standard-codecs-0.4.0.dar
```

`utils-v1` holds the types. `lookupField` and the other helpers that read a
payload are in `canton-data-standard-codecs`, module
`DataStandard.Codecs.Values`, beside `lookupFieldEither` in
`DataStandard.Codecs.Lookup`.

Take the DARs from [`dars/`](../dars) or from a tagged release, or build them
with `dpm build --all`. `dars/` holds the current version only. A data point
published through an earlier release's interface is read with that release's
DARs, attached to its
[GitHub release](https://github.com/kaikodata/canton-data-standard/releases),
because each version of `PublishedDataPoint` is its own interface.

Every package in your build takes the same `canton-data-standard-codecs`
version: each codecs version defines its own `ToAnyValue` and `FromAnyValue`
classes, so an instance written against one version is not an instance of
another.

Reference publications as `ContractId PublishedDataPoint` — the interface,
never a template — so your code never names a distributor's package. What
remains is the payload schema: the interface does not fix the keys inside
`values`, so you read the keys you agreed on with the distributor and
`schemaVersion` identifies that agreement. Switching to another distributor
publishing the same schema is then a decision about which `distributor` party
you trust.

There is one interface, and a price quote comes through it like everything
else. What a quote gets instead of an interface of its own is a codec: see
[reading a price quote](#reading-a-price-quote) below.

## Reading inside your workflow

Read through the interface's `_Fetch` choice and extract typed fields with
`lookupField`:

```daml
import DataStandard.Codecs.Values (lookupField)
import DataStandard.DataPointV1

choice AcceptTrade : ContractId TradeSettlement
  controller buyer
  do
    v <- exercise priceDataCid PublishedDataPoint_Fetch with actor = buyer
    publishedPair <- case (lookupField "assetPair" v.values : Optional Text) of
      Some p -> pure p
      None   -> abort "published data missing field: assetPair"
    assertMsg "asset pair mismatch" (publishedPair == assetPair)
    ...
```

The full consumer is [`examples/datapoint-consumer`](../examples/datapoint-consumer).

Use the choice, not a plain `fetch`. Daml authorizes a `fetch` only when one of
the fetched contract's stakeholders is in the authorizing set; if you hold a
publication by disclosure you are not a stakeholder, and the `fetch` fails.
`PublishedDataPoint_Fetch` is authorized by you, its `actor`. Both paths work
if you are an observer.

## Getting the contract

A publication is visible to you in one of two ways, and the difference decides
what else you can do with it.

**Explicit disclosure.** The distributor hands you the contract's
`template_id`, `contract_id` and `created_event_blob` off-ledger, and you
attach them to your command submission (`disclosed_contracts` on the Ledger
API, `submit (actAs you <> disclose d)` in Daml Script). See
[explicit contract disclosure](https://docs.canton.network/appdev/deep-dives/explicit-contract-disclosure).
Disclosure is tamper-evident, since a contract id is a hash of the contract's
contents. It does not make you a stakeholder: the contract is not in your
participant's active contract set and you cannot query for it, only use ids the
distributor gives you.

**Observer.** The distributor names your party as an observer. You are then a
stakeholder, the contract lands on your participant, and you can query for it
and `fetch` it directly. This costs the distributor storage and streaming per
observer, so it is offered for small, known audiences rather than by default.

Neither gives you recency, so check `publishedAt` against your own staleness
policy. Distributors archive stale publications on refresh, so a stale contract
id also fails outright.

## Checks that are yours, not the standard's

The standard authenticates who published: `distributor` is the party that
signed the contract and cannot be forged. Everything else is your decision.

- **Distributor identity.** Confirm `distributor` is a party you trust for this
  feed. The field is authentic, but the publication is often chosen by your
  counterparty rather than by you.
- **Feed identity.** Verify the payload describes the feed you expect.
- **Staleness.** Bound the age of `publishedAt`, and for a quote the age of
  `priceTime` too: a fresh publication can carry the price of a market that
  stopped trading hours ago. Give the two ages separate bounds, since you may
  want a quote published in the last minute yet still accept a market that last
  traded half an hour ago. Reject a `publishedAt` in the future and a
  `priceTime` after `publishedAt`, so that a negative age cannot read as fresh.
  The reference consumers do this with `maxQuoteAge` and `maxPriceAge` gates
  rather than leaving it to prose.
- **Schema.** Handle `None` from `lookupField`, and gate on `schemaVersion` if
  you support several distributor schemas. `None` covers a field that was not
  sent, one sent at another type, and one sent as `AVNull`; when you need to
  tell them apart, use `lookupFieldEither` from `DataStandard.Codecs.Lookup`,
  which returns `Missing`, `WrongType` with the expected and actual types, or
  `NoValue`.
- **Optional fields.** Read a field the schema declares optional at an
  `Optional` type: `lookupField "bid" v.values : Optional (Optional Decimal)` is
  `Some (Some p)` for a value, `Some None` for `AVNull`, and `None` for an
  absent key. Absent and `AVNull` are different payloads with different hashes,
  and the schema says which form each optional field uses. To check the form
  rather than accept both, read an `AVNull`-form field with `lookupFieldEither`
  at `Optional a` (an absent key is `Missing`) and an absent-form field with
  `lookupOmittableFieldEither` at `a` (an `AVNull` is `NoValue`). On the pull
  path, rebuild the payload in exactly the schema's form, with `insertField` or
  `insertOmittableField`, or the signature will not verify.

Unknown `values` fields and unknown `metadata` keys are normal; ignoring what
you do not understand is what keeps an old consumer working against a newer
distributor.

## Reading a price quote

A price quote is a `PublishedDataPoint` carrying `feedId`, `price` and
`priceTime` under the schema `quote-1`. Instead of reading the three keys with
`lookupField` calls of your own, hand the payload to `valuesToQuote`, from the
same `canton-data-standard-codecs` package:

```daml
import DataStandard.Codecs.Quote (Quote(..), quoteSchemaVersion, valuesToQuote)

v <- exercise quoteCid PublishedDataPoint_Fetch with actor = buyer
assertMsg "not a quote publication" (v.schemaVersion == quoteSchemaVersion)
quote <- case valuesToQuote v.values of
  Left err -> abort ("not a quote payload: " <> err)
  Right q  -> pure q
assertMsg "feed mismatch" (quote.feedId == feedId)
...  -- settle at quote.price
```

`quote.price` is a `Decimal` you read directly, and the decode is your schema
gate: it is strict — exactly the three fields, each at its expected type — so a
payload that is not a quote is rejected rather than half-read. The checks below
still apply.

`quote.price` is a reference price with no trade size attached — not what a
trade of your size would fill at. On a thin venue the gap between a small and a
large trade can be tens of percent, so if you value or liquidate positions
against it, read the distributor's documented methodology and size your
margins accordingly. On the push path that methodology is in `metadata`; a
signed quote on the pull path carries none (see
[Reading pulled, signed data](#reading-pulled-signed-data)). `quote.priceTime` is the time of the last market
change the price reflects, so bound its age as well as `publishedAt`'s, each
with its own limit: that check is what catches a pool that still quotes but has
stopped trading. The full consumer is
[`examples/quote-consumer`](../examples/quote-consumer).

`Quote` comes from the codecs package, which is a utility package, so it is not
a serializable type: decode a payload into one, use it, and store whatever your
own templates need.

## Switching distributors, and reading several at once

Reading through an interface means your code never names a distributor's
package. What ties you to a distributor is the data you trust: a
`(distributor, feedId)` pair. Gate on both inside your workflow, and switching
is supplying a different `distributor`. The compiled code does not change.

```daml
v <- exercise dataCid PublishedDataPoint_Fetch with actor = buyer
assertMsg "untrusted distributor" (v.distributor == expectedDistributor)
publishedPair <- required "assetPair" (lookupField "assetPair" v.values)
assertMsg "asset pair mismatch" (publishedPair == assetPair)
```

[`examples/switching-consumer`](../examples/switching-consumer) reads the same
feed from two deliberately different distributors — one storing a price, one
storing a bid and an ask and deriving the mid — and settles against either
unchanged, ignoring the extra `bid`/`ask` fields on the generic path. Its
`CrossCheckOffer` goes further and reads two distributors in one transaction,
settling only when their prices agree within a tolerance: N-of-M agreement out
of the same interface read.

## Reading pulled, signed data

The pull path reads data the distributor signed off-ledger: you obtain the
signed payload through its own channel and authenticate it on demand, in your
own choice, through `canton-data-standard-codecs`. There is no contract per
payload and no verifier interface — one long-lived `DistributorKey` contract
authenticates any number of payloads.

Take `data-dependencies` on the `canton-data-standard-distributor-key-v1` and
`canton-data-standard-codecs` DARs alongside `utils-v1`. You receive a
`SignedDataPoint` record plus a signature; read the disclosed key through
`DistributorKey_Fetch`, check the distributor is one you trust, and call the
library:

```daml
now <- getTime
kv  <- exercise keyCid DistributorKey_Fetch with actor = reader
assertMsg "untrusted distributor" (kv.distributor == expectedDistributor)
case verifyDataPoint kv now payload signature of
  Left err -> abort err
  Right v  -> ...  -- v : VerifiedDataPoint
```

`verifyDataPoint` checks the key's advertised codec id, its declared scheme
(`signMethod` `"secp256k1"` and `hashMethod` `"SHA-256"`, otherwise
`"unsupported sign method"` or `"unsupported hash method"`), the signed validity
window (`"published after expiry"`, `"payload expired"`) and the secp256k1
signature over the signing hash that codec names for the payload, then returns
a `VerifiedDataPoint`: the authenticated payload plus the evidence triple
`canonicalHash`/`signature`/`publicKey`. The codec id chooses the hash the
signature is checked over: `v3-datapoint-hash` signs the root hash under a
domain-separating tag, and `v2-datapoint-hash`, still accepted during the
transition, signs the bare root. Any other codec is refused
(`"unsupported payload codec"`).

Both codecs verify, so domain separation is what the distributor's key
advertises, not something the signature proves on its own. If you require it,
refuse a key that does not advertise v3 before verifying:

```daml
assertMsg "key not domain-separated" (kv.payloadCodec == v3DataPointHashCodecId)
```

`canonicalHash` is the payload's structural root hash under either codec, so
the same payload has the same join key whichever codec signed it. It does not
name the codec, so evidence you keep for re-verifying later stores
`kv.payloadCodec` beside the triple;
`DataStandard.Codecs.Envelope.signingHashOfRoot` then gives the hash the
signature covers. It takes the verified `distributor`
from the key's view rather than from the payload, and returns `Either Text`, so
you decide whether a failure aborts the transaction. Verification runs inside
your transaction and every validating participant re-executes it, exactly as it
would an interface choice — but as library code in an upgradable package, a
defect in it is fixable.

A signed quote arrives the same way: it is a `SignedDataPoint` at the quote
schema, so you verify it with `verifyDataPoint` and then recover the typed value
with `verifiedQuote`, in that order — the decode never runs on values nobody has
authenticated.

```daml
Right v <- pure (verifyDataPoint kv now payload signature)
Right quote <- pure (verifiedQuote v)   -- quote : Quote
```

A signed payload carries no `metadata`: `SignedDataPoint` holds `publishedAt`,
`expiresAt`, `schemaVersion` and `values` only, and `VerifiedDataPoint` leaves
`metadata` out on purpose, because it is not signed. The standard therefore
defines no channel on the pull path for how a quote's `price` is derived. Get the
methodology from the distributor out of band, from its key or feed
documentation, before you value or liquidate positions against the price.

Your own checks — feed, staleness, price bounds — stay yours, as on the push
path; `expiresAt` is the standard's only replay bound, so apply a tighter policy
on top. Calling the library needs no crypto build flag in your package. The full
consumer is
[`examples/distributor-key-consumer`](../examples/distributor-key-consumer).

Paying for pulled data and durable verification receipts are product features of
the distributor you buy from, not part of the standard. The evidence triple is
what such a receipt pins, with the key's codec id, and `canonicalHash` is the
join key — a contract id
will not do, since refreshing a publication changes it.

## Reading at scale

Which reads scale depends on visibility, not on the interfaces.

A query store such as the
[Participant Query Store (PQS)](https://docs.canton.network/sdks-tools/development-tools/pqs)
reads the Ledger API as parties hosted on your participant, and so only ever
projects contracts those parties are stakeholders of. Contracts you hold by
explicit disclosure never enter your active contract set and never appear in
PQS. Pushed publications are therefore queryable only when the distributor
names your party as an observer; if it discloses instead, you learn contract
ids from its channel and use them directly at submission time. Decide this with
your distributor before building a read path around a query store — for a
large audience, disclosure is what the distributor will normally offer.

Where PQS does apply it is the right tool, because it projects and filters by
interface view: one query covers every `PublishedDataPoint` implementation
regardless of distributor. On Canton 3.4 use PQS 3.4.3 or later, which fixes an
interface-view projection bug. If you consume streams directly, interface views
are served on the transaction stream and the ACS, not the transaction tree
stream.

The pull path sidesteps the question: nothing per payload is on the ledger, so
there is nothing to index, and the one `DistributorKey` contract you need is
usable by disclosure alone.

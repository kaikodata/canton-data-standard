# Producer guide

How to publish data that any consumer of the standard can read.

## What you implement

An `interface instance` on a template you sign, and nothing beyond that. Your
package takes `data-dependencies` on the standard's DARs; consumers never
import your package.

```yaml
# daml.yaml
data-dependencies:
  - <path-to>/canton-data-standard-types-v1-0.4.0.dar
  - <path-to>/canton-data-standard-datapoint-v1-0.4.0.dar
  - <path-to>/canton-data-standard-codecs-0.4.0.dar
```

`types-v1` holds the types and nothing else. `insertField`, `emptyMetadata` and
the other helpers that build a payload are in `canton-data-standard-codecs`,
module `DataStandard.Codecs.Values`.

The built DARs are committed under [`dars/`](../dars), and are also attached to
each tagged release. Building from source with `dpm build --all` produces
identical packages, which CI proves on every run. `dars/` holds the current
version only: the DARs of an earlier release, which your contracts published
under it still need, are attached to that
[GitHub release](https://github.com/kaikodata/canton-data-standard/releases).

Every package in your build takes the same `canton-data-standard-codecs`
version: each codecs version defines its own `ToDataValue` and `FromDataValue`
classes, so a `ToDataValue` instance you write against one version is not an
instance of another.

```daml
import qualified DA.TextMap as TM
import DataStandard.Codecs.Values (emptyMetadata, insertField)
import DataStandard.DataPointV1

template PublishedPrice
  with
    oracle    : Party
    assetPair : Text
    price     : Decimal
    at        : Time
  where
    signatory oracle

    interface instance PublishedDataPoint for PublishedPrice where
      view = PublishedDataPointView with
        distributor   = oracle
        publishedAt   = at
        schemaVersion = "1.0.0"
        values        = insertField "assetPair" assetPair
                      $ insertField "price"     price
                        TM.empty
        metadata      = emptyMetadata
```

The full producer is [`examples/datapoint-producer`](../examples/datapoint-producer).

| View field | Meaning |
|---|---|
| `distributor` | You, the party consumers decide to trust. |
| `publishedAt` | When the data was produced, which is not necessarily when the contract was created. Consumers use it for staleness checks. |
| `schemaVersion` | Semantic version of your `values` schema. |
| `values` | The payload: field names to typed values, scalar or structured. |
| `metadata` | Additive annotations under DNS-prefixed keys. |

## The `values` payload

`Values` maps field names to `DataValue`: the scalars `Int`, `Decimal`, `Text`,
`Time`, `Date`, `RelTime`, `Bool`, the identifiers `Party` and `InstrumentId`, a
null (`DVNull`), plus an ordered list and a string-keyed map. Lists and maps
nest, so a structured payload such as an index's constituents is expressible.

Carry a field your source gives as a calendar date, such as a bond's maturity
date or an index level's date, as a `Date` rather than as a `Time` at midnight
UTC: a `Time` asserts a time of day and a zone the source never stated.

Carry a duration, such as a perpetual swap's funding interval or a rate's
tenor, as a `RelTime` rather than as an `Int` count of some unit: the type
states that it is a duration, and a consumer cannot read it in the wrong unit.

`InstrumentId` mirrors the token standard's `Splice.Api.Token.HoldingV2`
`InstrumentId` (`admin : Party`, `id : Text`) field for field, so a payload can
name the instrument it prices the way a lending venue or wallet already does,
without the standard depending on the token-standard packages. Converting
between the two is a record copy:

```daml
let instrument = InstrumentId with admin = holdingId.admin, id = holdingId.id
values = insertField "instrument" instrument
       $ insertField "price" price TM.empty
```

The set is closed because the pull path reconstructs payloads on-ledger to
check a signature, which needs one encoding per value. It lives in
`canton-data-standard-types-v1`, which is never upgraded: widening the set
takes a new types package and a new `PublishedDataPoint` built on it, which
producers and consumers adopt together, since a reader built against an older
version aborts on a constructor it does not know.

### Optional fields: absent or `DVNull`

A field your source was asked for but has no value for, such as a security that
lacks a requested field, can be sent as `DVNull` instead of a sentinel like the
empty text. `insertField` writes an `Optional` value for you: `Some v` as `v`,
`None` as `DVNull`. So a schema can declare a field as `Optional Int`, meaning
it holds a `DVInt` or `DVNull`, and a list can carry gaps:

```daml
values = insertField "bid"    (bid : Optional Decimal)
       $ insertField "series" ([Some 4.51, None, Some 4.53] : [Optional Decimal])
           TM.empty
```

Leaving the key out of the payload and setting it to `DVNull` are two different
payloads, and they hash differently:

```
{ "date": "2026-08-01", "value": 4.51 }
{ "date": "2026-08-01", "value": 4.51, "info": null }
```

A map hashes its entries, so the second payload has one more than the first. If
you sign one form and a consumer rebuilds the payload in the other to check the
signature, verification fails even though neither side is wrong by its own
reading. **For every optional field, your schema must state which of the two
forms it uses**, and you must emit that form every time. Use `DVNull` when the
consumer should know the field was asked for and had no value, and leave the key
out when the field is simply not part of this publication. Changing a field's
form is a type change, so it takes a major `schemaVersion`.

Write each form with its own function. `insertField` on an `Optional` writes
the `DVNull` form; `insertOmittableField` writes the absent form, inserting
`Some v` as `v` and leaving the key out for `None`:

```daml
values = insertField          "bid"  (bid  : Optional Decimal) -- DVNull form
       $ insertOmittableField "info" (info : Optional Text)    -- absent form
           TM.empty
```

An optional field is one level of `Optional`. `DVNull` reads as the outer
`None` of any nesting, so a field declared `Optional (Optional a)`, or a list of
them, cannot carry `Some None`: it is written as `DVNull` and reads back as
`None`. Declare optional fields at `Optional a` for an `a` that is not itself
optional.

Build payloads with `insertField`, which tags native values:

```daml
let constituent symbol weight =
      insertField "symbol" (symbol : Text)
        $ insertField "weight" (weight : Decimal) TM.empty
values = insertField "assetPair" assetPair
       $ insertField "price"     price
       $ insertField "constituents"
           ([constituent "eurc-usd" 0.6, constituent "usdc-usd" 0.4] : [TextMap DataValue])
           TM.empty
```

Document your field names and types per feed, and version that contract with
`schemaVersion`: patch for documentation or semantics clarifications, minor for
added fields (unknown fields read as `None`, so existing consumers are
unaffected), major for a rename, a removal or a type change, including making a
field optional or switching an optional field between absent and `DVNull`.

## Metadata

`metadata` holds machine-readable annotations that are not part of the data:
provenance, methodology notes, links. Prefix keys with the DNS name of the
application defining them (`"exampleoracle.com/source"`), and keep entries
small, since on-ledger data is costly. Publish `emptyMetadata` when you have
nothing to attach. Metadata exists so that an annotation is never a reason to
widen a view.

## Publishing a price quote

A quote is not a separate interface. It is a `PublishedDataPoint` whose payload
carries `feedId`, `price` and `priceTime`, published under the schema
`quote-1`. `DataStandard.Codecs.Quote` gives you the record and the encoder, so
you never spell the three field names out yourself:

```daml
import DataStandard.Codecs.Quote (Quote(..), quoteSchemaVersion, quoteToValues)

interface instance PublishedDataPoint for PriceQuote where
  view = PublishedDataPointView with
    distributor   = oracle
    publishedAt
    schemaVersion = quoteSchemaVersion
    values        = quoteToValues Quote with feedId; price; priceTime
    metadata      = emptyMetadata
```

`price` is a reference price with no trade size attached: it says nothing about
what a trade of a given size would fill at, and on a thin venue the two can be
far apart. Document how you derive it — a mid, a last trade, an index, which
venues — as a `metadata` entry, so a consumer knows what it is valuing against.
On the pull path there is no `metadata` to put it in; see
[The pull path](#the-pull-path).
A price executable at a given size is a different datum and belongs under a
schema of its own.

`priceTime` is the market instant the price is observed for; `publishedAt` is
when you produced the quote, and a quote can be produced after the instant it
prices. For a price you derive from an AMM pool or an order book, `priceTime`
is the time of the last trade or book change the price reflects, not the time
you read it. A pool that stopped trading thirteen hours ago still quotes, and
reading it now gives a correct price for a market that has not moved since;
stamping it with the read time would make it look fresh. Consumers bound the age
of `priceTime`, so the honest timestamp is what lets them reject it. A consumer reads the payload back with `valuesToQuote`, which is strict:
exactly the three fields, each at its expected type, so a payload carrying
anything else is not a quote. If your feed has more to say than a quote's three
fields, publish it under a schema of your own rather than extending this one.
The full producer is [`examples/quote-producer`](../examples/quote-producer).

`Quote` lives in the codecs package, not in `types-v1`, and so is not a
serializable type: it is a value you encode on the way out and decode on the way
in, never a template field. What a template stores is the `Values` payload, or
the fields it builds one from.

## Publication lifecycle

Refresh is archive-and-replace: a consuming choice that creates the replacement
(`UpdatePrice`, `UpdateQuote` in the examples). A consumer holding the old
contract id then fails fast instead of silently reading stale data. Revocation
is the same operation without a replacement.

## Reaching consumers

A consumer can only read a contract it can see, and there are two ways to make
one visible.

**Explicit disclosure.** Hand the consumer the contract's `template_id`,
`contract_id` and `created_event_blob` off-ledger, over your own API or feed,
and it attaches them to its command submission. See
[explicit contract disclosure](https://docs.canton.network/appdev/deep-dives/explicit-contract-disclosure).
Disclosure is tamper-evident, because a contract id is a hash of the contract's
contents, and it costs the same whether one consumer reads a publication or a
thousand do. The consumer reads through the interface's `_Fetch` choice, since
it is not a stakeholder.

**Observers.** Naming consumers as observers makes them stakeholders: they can
`fetch` directly, and the publication reaches their participant's active
contract set, which is what a query store such as PQS indexes. The cost is that
the publication is stored and streamed per observer, so it grows with the
audience. Use it when the audience is small and known, or when consumers need
to discover publications by query rather than be handed contract ids.

## The pull path

Everything above pushes data onto the ledger. The pull path publishes nothing
per payload: you sign the payload off-ledger with an ECDSA key, hand the signed
bytes to consumers over your own channel, and publish a single long-lived
contract implementing `DistributorKey` (from
`canton-data-standard-distributor-key-v1`) that holds your public key, the
`secp256k1`/`SHA-256` method pair, and the codec id your signatures cover.
Write the pair exactly as `"secp256k1"` and `"SHA-256"`: `verifyDataPoint`
refuses a key declaring any other value.
Reads never archive it, so no number of consumers verifying concurrently can
contend.

What you sign is the structural hash of the payload, computed by
`canton-data-standard-codecs`, under the codec id your key advertises. A new key
advertises `v3-datapoint-hash` (`v3DataPointHashCodecId`). There is one
envelope, quotes included: `DataStandard.Codecs.Quote.signedQuote` builds the
`SignedDataPoint` for a quote, and it is signed and verified exactly as any
other payload is. The envelope commits to a validity window (`publishedAt`,
`expiresAt`); `expiresAt` is the only replay bound the standard defines, so a
captured payload and signature stop verifying once it lapses.

The hash you sign is `signingHash v3DataPointHashCodecId payload`: the
envelope's root hash (`hashSignedDataPoint`) wrapped in a variant tagged with
the codec id, `sha256("v3-datapoint-hash|1|<root>")`. The tag is domain
separation. A signature over it cannot be presented as a signature in another
protocol that uses the same key, or the reverse, as long as that protocol never
hashes a string starting with this tag. A consumer can check that you publish
under v3 from the key's advertised codec, which it cannot do for a policy of
keeping the key dedicated. A v2 key signs the bare root and gets no such
protection.

The tag sits in the hash's input, not in the 32 bytes the key signs, so it does
not protect against a protocol that signs any 32-byte digest its caller
supplies: a caller could hand that protocol a v3 signing hash and get back a
valid data point signature. Never let a key published under v3 serve such a
protocol.

An off-ledger signer needs only SHA-256, lowercase hex, string joins and the
scalar rendering rules; the signature itself is ECDSA over the SHA-256 of the
signing hash's decoded bytes. The golden vectors in `tests-codecs` are the
normative record of the scheme.

Each scalar hashes as a variant of one field under its tag,
`sha256("<tag>|1|<h>")`, where `h` is the lowercase-hex SHA-256 of the
scalar's text rendering:

| `DataValue` | Tag | Rendering |
| --- | --- | --- |
| `DVInt` | `int` | Decimal digits, with a leading `-` when negative: `-5` |
| `DVDecimal` | `decimal` | Shortest exact form with at least one fractional digit: `65000.0`, `1.0875` |
| `DVText` | `text` | The text itself, as UTF-8, with no normalisation |
| `DVBool` | `bool` | `true` or `false` |
| `DVTime` | `time` | Integer milliseconds since 1970-01-01T00:00:00Z, truncated toward zero: one microsecond before the epoch renders `0`, not `-1`. Carry no finer timestamp |
| `DVDate` | `date` | Integer days since 1970-01-01: `-1` for 1969-12-31 |
| `DVRelTime` | `relTime` | Integer microseconds, the duration's full precision: `1500000` for 1.5 seconds, `-1` for minus one microsecond |
| `DVParty` | `party` | The full party id, hint and namespace: `Registry::1220ab...` |

A duration keeps its microseconds where a time is truncated to milliseconds: a
duration has no epoch, and the distinct tags already keep the two apart, so
nothing is gained by truncating it. On the ledger API and the JSON API a
`RelTime` is daml-stdlib's record `{ microseconds : Int }`, not a bare
integer, so an off-ledger producer submits the duration as that record. The
same APIs name each `DataValue` by its constructor, as in
`{"tag": "DVText", "value": "BTC"}`. A producer that submitted the `AV*` tags
before 0.4.0 changes them to `DV*`; its hashes do not change.
`DataStandard.Codecs.StructuralHash` documents the compound values,
`DVInstrumentId`, `DVNull`, lists and maps.

Keys published under the previous codec id, `v2-datapoint-hash`
(`v2DataPointHashCodecId`, the value `dataPointHashCodecId` held up to 0.3.0),
sign the bare root hash with no tag. They still verify during the transition,
but a new key should advertise `v3-datapoint-hash`. The codecs package names
each id separately and no longer has a default, so code that publishes a key
states which codec its signer implements: change it only together with the
signer. Moving a key between codecs is a rotation: publish the new key with the
new codec id and archive the old one, since a signer that changed codec under a
published key would have its signatures refused.

A `SignedDataPoint` carries `publishedAt`, `expiresAt`, `schemaVersion` and
`values` only. There is no `metadata`, because it is not signed, so the standard
defines no channel on the pull path for how a price is derived. If you sign
quotes, document the methodology out of band, next to your key or feed
documentation, so a consumer valuing against your `price` knows whether it is a
mid, a last trade or an index.

The standard defines no on-ledger verification choice: a consumer calls
`verifyDataPoint` from its own choice against your disclosed
`DistributorKey`. See
[`examples/distributor-key-producer`](../examples/distributor-key-producer) for
the key publication and rotation, and the [consumer guide](consumer-guide.md)
for the verifying side.

Key rotation is archive-and-replace on the key contract (the example ships a
`RotateKey` choice). Payloads signed under the old key stop verifying once it
is archived, because consumers can no longer read it.

Charging for pulled data and recording durable verification receipts are not
part of the standard. They are product concerns layered on top: a product
template can hold the key, publish the `DistributorKey` view, and settle a fee
in its own choice.

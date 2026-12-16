# Producer guide

How to publish data that any consumer of the standard can read.

## What you implement

One `interface instance` of `DatapointProvider` on a template you sign, and
nothing beyond that. Your package takes `data-dependencies` on the standard's
DARs; consumers never import your package.

```yaml
# daml.yaml
data-dependencies:
  - <path-to>/canton-data-standard-types-v1-0.4.0.dar
  - <path-to>/canton-data-standard-datapoint-v1-0.4.0.dar
  - <path-to>/canton-data-standard-codecs-0.4.0.dar
```

`types-v1` holds the value types and `datapoint-v1` the interface. The codecs
DAR is optional: it is a helper library, not part of the standard. `insertField`,
`emptyMetadata` and the other helpers that build a payload are in its module
`DataStandard.Codecs.Values`, and the reference signature scheme for the pull
path is there too (see [The pull path](#the-pull-path)).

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

The interface has one read choice, `DatapointProvider_Decode`, and its body
calls a method you implement, `datapointProvider_decodeImpl`. That method is
where your delivery model lives:

- **Push.** Your contract holds the data point. The caller passes an empty
  `EncodedDatapoint` and your method returns the view.
- **Pull.** Your contract holds whatever authenticates your payloads, typically
  a public key. The caller passes the payload and its proof of origin in an
  `EncodedDatapoint`, in an encoding you define; your method authenticates it
  and returns the view, or fails.

A push implementation:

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
    expiresAt : Time
  where
    signatory oracle
    ensure expiresAt >= at

    interface instance DatapointProvider for PublishedPrice where
      view = DatapointProviderView with
        distributor = oracle
        datapoint   = Some (priceDatapoint this)
      datapointProvider_decodeImpl _ arg = decodeHeld (priceDatapoint this) arg

priceDatapoint : PublishedPrice -> DatapointView
priceDatapoint p = DatapointView with
  distributor   = p.oracle
  publishedAt   = p.at
  expiresAt     = p.expiresAt
  schemaVersion = "1.0.0"
  values        = insertField "assetPair" p.assetPair
                $ insertField "price"     p.price
                  TM.empty
  metadata      = emptyMetadata

decodeHeld : DatapointView -> DatapointProvider_Decode -> Update DatapointView
decodeHeld dp arg = do
  assertMsg "push data point takes no encoded payload"
    (TM.null arg.encodedDatapoint.encodedValues)
  now <- getTime
  assertMsg "data point expired" (now <= dp.expiresAt)
  pure dp
```

The full producer is [`examples/datapoint-producer`](../examples/datapoint-producer).

| `DatapointView` field | Meaning |
|---|---|
| `distributor` | You, the party consumers decide to trust. Always a party that signs the provider contract, never a value read from a payload: the read choice refuses any other. |
| `publishedAt` | When the data was produced, which is not necessarily when the contract was created. Consumers use it for staleness checks. |
| `expiresAt` | The instant after which the data point is no longer served. Mandatory in both delivery models. |
| `schemaVersion` | Semantic version of your `values` schema. |
| `values` | The payload: field names to typed values, scalar or structured. |
| `metadata` | Additive annotations under DNS-prefixed keys. |

What every implementation owes its consumers, whichever model it uses:

- Fail once ledger time is past `expiresAt`. The boundary instant itself is
  still served. A consumer relies on this and does not re-check expiry.
- Return a signatory of your contract as `distributor`. The read choice
  checks it and fails on any other party, so a provider operated for you
  under another party's signature cannot publish in your name. Nothing in a
  payload may choose it.
- Fail on input you do not understand instead of ignoring it. The reference
  push producer refuses a non-empty `EncodedDatapoint`.
- Keep the choice a read. It runs your code with the reader's authority, which
  consumers accept because they already trust you for the data. Do not use that
  authority for anything the reader did not ask for, and document anything the
  choice does beyond reading.

`DatapointProviderView` is the interface view, the part off-ledger readers see
without exercising a choice. It carries `distributor` and, for a contract that
holds its data point, `datapoint = Some view`. A pull provider publishes
`datapoint = None`.

`DatapointProvider_Decode` also takes `extraArgs : ExtraArgs`, a `context` map
and a `meta` map modelled on the token standard's. It is how a caller hands
your implementation anything further it needs without the interface changing.
The reference implementations read nothing from it. If yours does, document the
keys, and serve the context from your off-ledger API next to the payload.

The context can carry a contract id, as a `DVContractId`, which is how an
implementation reads a contract the caller holds: a subscription or an
entitlement a read is gated on, for instance. A provider contract is shared by
every reader, so who may read it is decided per read, from what the caller
hands over. Your implementation `coerceContractId`s the value to your own
template and `fetch`es it; a contract of another template fails the `fetch`,
and you check that what it records is the reader's (its subscriber is the
choice's `actor`). The caller submits that contract as a disclosed contract
when it is not a stakeholder of it, and your off-ledger API serves the
disclosure next to the context.

## The `values` payload

`Values` maps field names to `DataValue`: the scalars `Int`, `Decimal`, `Text`,
`Time`, `Date`, `RelTime`, `Bool`, the identifiers `Party` and `InstrumentId`, a
contract id (`DVContractId`), a null (`DVNull`), plus an ordered list and a
string-keyed map. Lists and maps nest, so a structured payload such as an
index's constituents is expressible.

A signed payload never carries a contract id. Inside a transaction a contract
id has no text form, so it has no structural hash: hashing a value that holds
one fails, and a pull provider using the library refuses such a payload with
`"a contract id has no structural hash: a signed payload cannot carry one"`.
A contract id belongs in a choice context, which is never signed, or in a data
point a contract holds.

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

The set is closed so that every value has one meaning for every reader, and so
that a distributor signing payloads off-ledger can give each value a single
encoding. It lives in `canton-data-standard-types-v1`, which is never upgraded:
widening the set takes a new types package and a new `DatapointProvider` built
on it, which producers and consumers adopt together, since a reader built
against an older version aborts on a constructor it does not know.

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
you sign one form and serve the other, your own verification fails. **For every
optional field, your schema must state which of the two forms it uses**, and
you must emit that form every time. Use `DVNull` when the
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

A quote is not a separate interface. It is a data point whose payload carries
`feedId`, `price` and `priceTime`, published under the schema `quote-1`.
`DataStandard.Codecs.Quote` gives you the record and the encoder, so you never
spell the three field names out yourself:

```daml
import DataStandard.Codecs.Quote (Quote(..), quoteSchemaVersion, quoteToValues)

DatapointView with
  distributor   = oracle
  publishedAt
  expiresAt
  schemaVersion = quoteSchemaVersion
  values        = quoteToValues Quote with feedId; price; priceTime
  metadata      = emptyMetadata
```

`price` is a reference price with no trade size attached: it says nothing about
what a trade of a given size would fill at, and on a thin venue the two can be
far apart. Document how you derive it — a mid, a last trade, an index, which
venues — as a `metadata` entry, so a consumer knows what it is valuing against.
The reference pull provider returns no `metadata`, because its signed envelope
does not cover one; see [The pull path](#the-pull-path).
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

Every data point has an `expiresAt`, and the read choice refuses it afterwards.
Archive a publication once it has expired: nothing can read it any more, so a
contract left active only costs storage on every participant that holds it.

## Reaching consumers

A consumer can only exercise a choice on a contract it can see, and there are
two ways to make one visible.

**Explicit disclosure.** Hand the consumer the contract's `template_id`,
`contract_id` and `created_event_blob` off-ledger, over your own API or feed,
and it attaches them to its command submission. See
[explicit contract disclosure](https://docs.canton.network/appdev/deep-dives/explicit-contract-disclosure).
Disclosure is tamper-evident, because a contract id is a hash of the contract's
contents, and it costs the same whether one consumer reads a publication or a
thousand do. The consumer reads through `DatapointProvider_Decode`, which it
controls as `actor`, since it is not a stakeholder.

**Observers.** Naming consumers as observers makes them stakeholders: the
publication reaches their participant's active contract set, which is what a
query store such as PQS indexes, with the data point in the interface view. The
cost is that the publication is stored and streamed per observer, so it grows
with the audience. Use it when the audience is small and known, or when
consumers need to discover publications by query instead of being handed
contract ids.

Whichever you choose, serve the consumer the pair it needs to read a data
point: the provider's contract id (with its disclosure) and the
`EncodedDatapoint` to pass, which is empty on the push path.

As the signatory of the provider contract you are an informee of every
`DatapointProvider_Decode` exercised on it: your participant sees the actor,
the choice arguments and the result. On the pull path the arguments include the
payload, so you learn which data point each reader used and when. You do not
see the reader's surrounding transaction.

## The pull path

Everything above pushes data onto the ledger. The pull path publishes nothing
per payload: you sign each payload off-ledger, hand it to consumers over your
own channel, and publish a single long-lived contract implementing
`DatapointProvider` whose decode method authenticates a payload and returns its
view. Reads never archive it, so no number of consumers reading concurrently
can contend.

The standard does not define how you sign. The key, the signature scheme, the
hash and the wire encoding of an `EncodedDatapoint` are yours, inside your
implementation, and you can change them by upgrading your package without any
consumer rebuilding. A consumer sees one thing: the choice returned a view, or
it failed.

What your implementation must get right:

- Authenticate before you return. A payload that does not verify fails the
  choice.
- Bind a validity window into what you sign, and fail once ledger time is past
  `expiresAt`. A signed payload is a bearer token, and `expiresAt` is what stops
  a captured one from being replayed for ever.
- Bind `schemaVersion` into what you sign, so authentic values cannot be
  re-presented under another schema.
- Take `distributor` from your contract, not from the payload.

### The reference implementation

[`examples/signed-datapoint-producer`](../examples/signed-datapoint-producer)
is a complete pull provider built on `canton-data-standard-codecs`. You may use
the library as it is, fork it, or ignore it. Nothing below is part of the
standard.

```daml
import DataStandard.Codecs.Encoded (decodeSignedDataPoint)
import DataStandard.Codecs.Envelope (v3DataPointHashCodecId)
import DataStandard.Codecs.Verify (verifyDataPoint)

interface instance DatapointProvider for SignedDatapointProvider where
  view = DatapointProviderView with distributor; datapoint = None
  datapointProvider_decodeImpl _ arg = decodeSigned distributor publicKey arg

decodeSigned : Party -> Text -> DatapointProvider_Decode -> Update DatapointView
decodeSigned distributor publicKey arg = do
  now <- getTime
  (payload, signature) <- either abort pure
    (decodeSignedDataPoint arg.encodedDatapoint.encodedValues)
  verified <- either abort pure
    (verifyDataPoint distributor publicKey v3DataPointHashCodecId now payload signature)
  pure DatapointView with
    distributor
    publishedAt   = verified.publishedAt
    expiresAt     = verified.expiresAt
    schemaVersion = verified.schemaVersion
    values        = verified.values
    metadata      = emptyMetadata
```

The template holds a secp256k1 public key. Off-ledger you sign a
`SignedDataPoint` (`publishedAt`, `expiresAt`, `schemaVersion`, `values`) and
serve it, with the signature, as the map `encodeSignedDataPoint` produces:

| `encodedValues` key | Value |
|---|---|
| `publishedAt` | `DVTime` |
| `expiresAt` | `DVTime` |
| `schemaVersion` | `DVText` |
| `values` | `DVMap`, the payload |
| `signature` | `DVText`, hex-encoded DER ECDSA |

`decodeSignedDataPoint` is strict: exactly these five keys at these types
(`"missing field: <name>"`, `"wrong type for field: <name>"`,
`"unexpected field: <name>"`), so a payload cannot name its own distributor.
`verifyDataPoint` then fails, in this order, with `"unsupported payload codec"`,
`"published after expiry"`, `"payload expired"` or `"invalid signature"`.

What you sign is the structural hash of the payload under the codec id
`v3-datapoint-hash`: `signingHash v3DataPointHashCodecId payload`, the
envelope's root hash (`hashSignedDataPoint`) wrapped in a variant tagged with
the codec id, `sha256("v3-datapoint-hash|1|<root>")`. A quote is signed the
same way: `DataStandard.Codecs.Quote.signedQuote` builds its `SignedDataPoint`.

The tag is domain separation. A signature over it cannot be presented as a
signature in another protocol that uses the same key, or the reverse, as long
as that protocol never hashes a string starting with this tag. The tag sits in
the hash's input, not in the 32 bytes the key signs, so it does not protect
against a protocol that signs any 32-byte digest its caller supplies: a caller
could hand that protocol a v3 signing hash and get back a valid data point
signature. Never let a key used here serve such a protocol.

An off-ledger signer needs only SHA-256, lowercase hex, string joins and the
scalar rendering rules; the signature itself is ECDSA over the SHA-256 of the
signing hash's decoded bytes. The golden vectors in `tests-codecs` pin the
library's hashes, and `tests-crypto` checks signatures made by signers written
in Python and in Go.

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
`DVInstrumentId`, `DVNull`, lists and maps. `DVContractId` has no tag and no
rendering: it has no hash, and an off-ledger signer refuses to sign a payload
holding one.

The library also still verifies `v2-datapoint-hash`
(`v2DataPointHashCodecId`), which signs the bare root hash with no tag, for
implementations that have signers on it. The reference provider pins v3. An
implementation that moves between codecs does so together with its signer, as
a key rotation.

The reference envelope carries no `metadata`, because it is not signed, so the
reference provider returns an empty one. If you sign quotes this way, document
the methodology out of band, next to your feed documentation, so a consumer
valuing against your `price` knows whether it is a mid, a last trade or an
index. An implementation of your own may sign and return metadata.

Two limits of the reference scheme, both documented in
[SECURITY.md](../SECURITY.md):

- The signed envelope carries no distributor, so nothing binds your key to your
  party. A party that copies your public key into a provider of its own serves
  your payloads under its own name, and its consumers read data you signed as
  if it were its. Your consumers are not affected: they pin your party, and the
  read choice refuses a provider you do not sign. If attribution matters to
  you, sign your party into each payload in an implementation of your own, and
  refuse a payload that names another party.
- A time hashes in milliseconds, and `decodeSignedDataPoint` accepts a finer
  `DVTime`. Whoever submits a payload can therefore change the part of
  `publishedAt`, `expiresAt` or a nested time below the millisecond without
  breaking the signature. A payload stays readable for less than a millisecond
  past the `expiresAt` you signed, and the `EncodedDatapoint` a consumer stores
  can differ from yours below the millisecond. Sign whole milliseconds, as the
  table says.

Key rotation is archive-and-replace on the provider contract (the example ships
a `RotateKey` choice). Payloads signed under the old key stop being readable
once it is archived, and consumers need the new contract id and its disclosure.

Charging for pulled data and recording durable receipts are not part of the
standard. They are product concerns: because the read choice runs your
implementation, a product can check an entitlement or record a receipt inside
it, and it documents for its consumers what the choice does with their
authority.

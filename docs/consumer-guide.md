# Consumer guide

How to read published data through the standard while staying independent of
every distributor's package.

## Depend only on the interface

Your `daml.yaml` takes `data-dependencies` on the standard's two interface DARs
and nothing from any distributor:

```yaml
data-dependencies:
  - <path-to>/canton-data-standard-types-v1-0.4.0.dar
  - <path-to>/canton-data-standard-datapoint-v1-0.4.0.dar
```

`types-v1` holds the value types and `datapoint-v1` the `DatapointProvider`
interface. That is all a consumer needs, for pushed and for pulled data alike:
you never verify a signature yourself, so you import no verification library
and no distributor package.

`canton-data-standard-codecs` is an optional convenience. Its
`DataStandard.Codecs.Values` has `lookupField` and the other helpers that read
a typed field out of a payload, `DataStandard.Codecs.Lookup` has
`lookupFieldEither`, and `DataStandard.Codecs.Quote` decodes a price quote. If
you use it, every package in your build takes the same codecs version: each
version defines its own `ToDataValue` and `FromDataValue` classes, so an
instance written against one version is not an instance of another.

Take the DARs from [`dars/`](../dars) or from a tagged release, or build them
with `dpm build --all`. `dars/` holds the current version only. A data point
published through an earlier release's interface is read with that release's
DARs, attached to its
[GitHub release](https://github.com/kaikodata/canton-data-standard/releases),
because each version of an interface package is its own interface.

## One reference, one read

A data point is the pair `(ContractId DatapointProvider, EncodedDatapoint)`,
whichever way the distributor delivers it:

- **Pushed.** The contract holds the data point. The `EncodedDatapoint` is
  empty.
- **Pulled.** The contract is the distributor's long-lived provider. The
  `EncodedDatapoint` carries the payload and its proof of origin, in the
  distributor's own encoding. You get it from the distributor's channel and
  pass it through untouched.

You read both with the same choice:

```daml
import DataStandard.DataPointV1

choice AcceptTrade : ContractId TradeSettlement
  with
    providerCid      : ContractId DatapointProvider
    encodedDatapoint : EncodedDatapoint
    extraArgs        : ExtraArgs
  controller buyer
  do
    v <- exercise providerCid DatapointProvider_Decode with
      encodedDatapoint
      extraArgs
      actor = buyer
    assertMsg "untrusted distributor" (v.distributor == expectedDistributor)
    ...
```

`v` is a `DatapointView`: `distributor`, `publishedAt`, `expiresAt`,
`schemaVersion`, `values`, `metadata`. If the choice returns, the data point is
authentic and unexpired: a pulled payload that was tampered with or has expired
fails the choice, and so does a pushed one past its `expiresAt`. Its
`distributor` signs the provider contract: the choice checks that itself,
whatever the implementation returns. There is no verification step for you to
call, or to forget.

Take the pair as choice arguments, as above, instead of storing a contract id
in your template. A pushed contract id changes on every refresh and a pulled
payload changes while its provider does not, so code written this way reads
either model without recompiling. The full consumer is
[`examples/datapoint-consumer`](../examples/datapoint-consumer); its one
`AcceptTrade` choice settles off a pushed price and off a signed one, and the
package depends on the two interface DARs only.

Pass `extraArgs` through from the distributor's off-ledger API as well, the way
the token standard's choices take theirs. A distributor whose implementation
needs nothing gives you an empty one (`ChoiceContext` and `Metadata` over empty
maps). A context can name a contract by id (`DVContractId`), such as the
subscription a paid feed is gated on: attach that contract as a disclosed
contract too, when the distributor's API serves a disclosure for it.

Use the choice, not a plain `fetch`. Daml authorizes a `fetch` only when one of
the fetched contract's stakeholders is in the authorizing set; if you hold a
contract by disclosure you are not a stakeholder, and the `fetch` fails.
`DatapointProvider_Decode` is authorized by you, its `actor`. A `fetch` would
also skip the distributor's verification and expiry check.

### What you trust

The choice runs the distributor's implementation with your authority. That is
the price of the single read path, and it is the trust you already place in a
token registry when you call its transfer factory: you trust a distributor's
code as you trust the distributor. Your participant only runs packages it has
vetted, so vet a distributor's package as you would decide to trust its data.

Lend that authority only to code you chose. When your counterparty picks the
provider contract, it picks the code that runs with your authority, inside your
transaction. A provider from any package your participant vetted could then
exercise a choice you control on a contract whose id the counterparty knows,
such as a holding it once delivered to you, and still return a fair data point
so that your trade settles and nothing looks wrong. Vetting is per participant,
so a package one party on your participant needed is vetted for every party on
it. Either choose the provider yourself, or exercise the choice as a party
that holds nothing worth taking. Choosing the provider does not help when the
distributor is your counterparty, as with a market maker quoting its own
prices: there, read as a party without assets.

The reference consumers
[`examples/quote-consumer`](../examples/quote-consumer) and
[`examples/switching-consumer`](../examples/switching-consumer) take the
provider from the seller's offer and read it as the buyer, to keep them short.
Do not copy that into a consumer whose readers hold assets.

The distributor signs the provider contract, so its participant sees each
`DatapointProvider_Decode` you exercise: the actor, the `EncodedDatapoint` you
passed and the view returned. On the pull path that means it learns which data
point you used and when. It does not see the rest of your transaction.

## Getting the contract

A provider contract is visible to you in one of two ways, and the difference
decides what else you can do with it.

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
stakeholder, the contract lands on your participant, and you can query for it.
This costs the distributor storage and streaming per observer, so it is offered
for small, known audiences and not by default.

Neither gives you recency, so check `publishedAt` against your own staleness
policy. Distributors archive stale publications on refresh, so a stale contract
id also fails outright. The choice body is interpreted before the ledger
checks that the contract is still active, so against an archived provider you
may see the implementation's own failure, such as an expiry or a decode
message, instead of a contract-not-found error.

## Checks that are yours, not the standard's

The standard authenticates who published: the choice refuses a `distributor`
that does not sign the provider contract, so no provider can claim another
distributor's name. The distributor's implementation has refused a data point
past its `expiresAt`. Everything else is your decision.

- **Distributor identity.** Confirm `distributor` is a party you trust for this
  feed. The field is authentic, but the provider contract is often chosen by
  your counterparty and not by you, and any party whose package your
  participant vetted can publish under its own name.
- **Who chooses the data point.** When your counterparty supplies the
  provider and the `EncodedDatapoint`, it picks, among every data point your
  gates accept, the one that suits it. With a one-minute age bound and a
  distributor signing every second, that is a choice of about sixty genuine
  prices, all of which verify. Narrow the window to what the trade can bear, or
  agree the pricing instant in the offer and accept only a `publishedAt` in a
  short slot after it. A distributor that publishes on a fixed schedule then
  leaves exactly one data point to choose.
- **Feed identity.** Verify the payload describes the feed you expect. One pull
  provider serves every feed its distributor signs.
- **Staleness.** `expiresAt` is the distributor's bound, not yours. Bound the
  age of `publishedAt`, and for a quote the age of `priceTime` too: a fresh
  publication can carry the price of a market that stopped trading hours ago.
  Give the two ages separate bounds, since you may want a quote published in
  the last minute yet still accept a market that last traded half an hour ago.
  Reject a `publishedAt` in the future and a `priceTime` after `publishedAt`,
  so that a negative age cannot read as fresh. The reference consumers do this
  with `maxQuoteAge` and `maxPriceAge` gates.
- **Schema.** Gate on `schemaVersion`, and handle a field that is absent or at
  another type. With the codecs helpers, `lookupField` returns `None` for a
  field that was not sent, one sent at another type, and one sent as `DVNull`;
  when you need to tell them apart, use `lookupFieldEither` from
  `DataStandard.Codecs.Lookup`, which returns `Missing`, `WrongType` with the
  expected and actual types, or `NoValue`.
- **Optional fields.** Read a field the schema declares optional at an
  `Optional` type: `lookupField "bid" v.values : Optional (Optional Decimal)` is
  `Some (Some p)` for a value, `Some None` for `DVNull`, and `None` for an
  absent key. Absent and `DVNull` are different payloads, and the schema says
  which form each optional field uses. To check the form instead of accepting
  both, read a `DVNull`-form field with `lookupFieldEither` at `Optional a` (an
  absent key is `Missing`) and an absent-form field with
  `lookupOmittableFieldEither` at `a` (a `DVNull` is `NoValue`).

Unknown `values` fields and unknown `metadata` keys are normal; ignoring what
you do not understand is what keeps an old consumer working against a newer
distributor.

Without the codecs library, read a field by matching on its constructor:

```daml
price <- case TM.lookup "price" v.values of
  Some (DVDecimal p) -> pure p
  _ -> abort "published data missing field: price"
```

## Reading a price quote

A price quote is a data point carrying `feedId`, `price` and `priceTime` under
the schema `quote-1`. Instead of reading the three keys yourself, hand the
payload to `valuesToQuote`, from `canton-data-standard-codecs`:

```daml
import DataStandard.Codecs.Quote (Quote(..), quoteSchemaVersion, valuesToQuote)

v <- exercise providerCid DatapointProvider_Decode with
  encodedDatapoint; extraArgs; actor = buyer
assertMsg "not a quote publication" (v.schemaVersion == quoteSchemaVersion)
quote <- case valuesToQuote v.values of
  Left err -> abort ("not a quote payload: " <> err)
  Right q  -> pure q
assertMsg "feed mismatch" (quote.feedId == feedId)
...  -- settle at quote.price
```

`quote.price` is a `Decimal` you read directly, and the decode is your schema
gate: it is strict, exactly the three fields, each at its expected type, so a
payload that is not a quote is rejected and not half-read. The checks above
still apply.

`quote.price` is a reference price with no trade size attached, not what a
trade of your size would fill at. On a thin venue the gap between a small and a
large trade can be tens of percent, so if you value or liquidate positions
against it, read the distributor's documented methodology and size your
margins accordingly. A distributor may publish it in `metadata`; one that does
not, as the reference pull provider cannot, documents it out of band.
`quote.priceTime` is the time of the last market change the price reflects, so
bound its age as well as `publishedAt`'s, each with its own limit: that check is
what catches a pool that still quotes but has stopped trading. The full
consumer is [`examples/quote-consumer`](../examples/quote-consumer).

`Quote` comes from the codecs package, which is a utility package, so it is not
a serializable type: decode a payload into one, use it, and store whatever your
own templates need.

## Switching distributors, and reading several at once

Reading through the interface means your code never names a distributor's
package. What ties you to a distributor is the data you trust: a
`(distributor, feedId)` pair. Gate on both inside your workflow, and switching
is supplying a different `distributor`. The compiled code does not change, and
it does not change either when the new distributor delivers by signature where
the old one pushed contracts.

```daml
v <- exercise providerCid DatapointProvider_Decode with
  encodedDatapoint; extraArgs; actor = buyer
assertMsg "untrusted distributor" (v.distributor == expectedDistributor)
publishedPair <- required "assetPair" (lookupField "assetPair" v.values)
assertMsg "asset pair mismatch" (publishedPair == assetPair)
```

[`examples/switching-consumer`](../examples/switching-consumer) reads the same
feed from two deliberately different distributors, one storing a price, one
storing a bid and an ask and deriving the mid, and settles against either
unchanged, ignoring the extra `bid`/`ask` fields. Its `CrossCheckOffer` goes
further and reads two distributors in one transaction, settling only when their
prices agree within a tolerance: N-of-M agreement out of the same interface
read.

## Keeping evidence

The view is what you act on; the pair you read it from is your evidence. Store
the `EncodedDatapoint` beside the provider's contract id and the view's
`distributor`, `publishedAt` and `expiresAt`, as the reference consumer's
`TradeSettlement` does. For a pulled data point the `EncodedDatapoint` holds
the distributor's signed payload, so a dispute can be settled against the
distributor's own published scheme long after the provider contract was
rotated. Do not rely on the contract id alone: a refresh or a key rotation
archives it. Compare stored times at millisecond precision: the reference
signing scheme hashes a time in milliseconds, so the submitter of a payload can
change what lies below the millisecond without breaking its signature.

Paying for data and durable receipts are product features of the distributor
you buy from, not part of the standard.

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
interface view: one query covers every `DatapointProvider` implementation
regardless of distributor, and a contract that holds its data point carries it
in the view's `datapoint` field. On Canton 3.4 use PQS 3.4.3 or later, which fixes an
interface-view projection bug. If you consume streams directly, interface views
are served on the transaction stream and the ACS, not the transaction tree
stream.

The pull path sidesteps the question: nothing per payload is on the ledger, so
there is nothing to index, and the one provider contract you need is usable by
disclosure alone.

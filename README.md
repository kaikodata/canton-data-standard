# canton-data-standard

Versioned Daml interfaces for publishing and consuming market data on
[Canton](https://docs.canton.network/). A distributor publishes by implementing
a standard interface on its own template; a consumer reads through that
interface. Neither side depends on the other's package.

There is one interface, `DatapointProvider`, with one read choice,
`DatapointProvider_Decode`. It covers two delivery models, and a consumer reads
both the same way.

**Push.** The distributor creates a contract per publication. The contract
holds the data point, and the choice returns it.

**Pull.** The distributor signs payloads off-ledger and delivers them over its
own channel. On-ledger it publishes one long-lived contract. A consumer passes
a payload to the choice as an `EncodedDatapoint`; the distributor's
implementation authenticates it and returns the data point, or fails. Nothing
is on-ledger per payload.

A consumer references a data point as the pair
`(ContractId DatapointProvider, EncodedDatapoint)`, with an empty
`EncodedDatapoint` for a pushed one, and gets back a `DatapointView`:
distributor, publication time, expiry, schema version, key/value payload. It
never verifies anything itself, so it depends on the two interface packages and
on nothing else.

Verification is the distributor's code. The choice body calls an interface
method that each distributor implements in its own package, so the key, the
signature scheme, the hash and the wire encoding are internal to a distributor,
and a verification fix ships when the distributor upgrades its package.
Consumers do not rebuild. The standard does not coordinate any of it across
distributors. The other side of that is trust: the choice runs the
distributor's code with the reader's authority, so a consumer trusts a
distributor's package as it trusts the distributor, the way a token holder
trusts a registry's.

The interface package itself holds types and the choice body: the call into
the implementation, and one check on its result, that the returned
`distributor` signs the provider contract. No implementation can therefore
publish under another distributor's name. A package that defines an interface
can never be smart-contract-upgraded, so any other logic placed there would be
unfixable.

`DatapointView` fixes the shape a consumer reads but not the keys inside the
payload. A consumer and its distributors agree on those out of band, and
`schemaVersion` identifies the agreement.

There is deliberately no second interface for a price quote. A quote is a
payload of three fields, so it travels the same interface as everything else,
under the schema `quote-1`. What it does get is a `Quote` record with
`quoteToValues`/`valuesToQuote` either side of it, in
`canton-data-standard-codecs`: a convenience for the two sides that trade in
quotes, not a type frozen into an interface package for good.

## Packages

| Path | Package | What it is |
|---|---|---|
| `interfaces/canton-data-standard-types-v1` | `canton-data-standard-types-v1` | Shared value types, module `DataStandard.TypesV1`: `DataValue`/`Values`, `InstrumentId` and `Metadata`. Type definitions only. Never upgraded, like the interface package: the views are built from these types, so a new version of this package is a new version of the interface, and a breaking change is a new `-v2` package. Its `Metadata` and `InstrumentId` mirror the Canton Token Standard's types instead of importing them, which keeps the standard free of that dependency. `DataValue` is modelled on the token standard's `Splice.Api.Token.MetadataV1.AnyValue`, and named apart from it so the two can be in scope together, but is its own closed set: it has every `AnyValue` constructor, a contract id included (`DVContractId`, at the marker interface `DataContract`), and adds `DVInstrumentId` and `DVNull`, so converting an `AnyValue` to a `DataValue` is total and the reverse is partial. |
| `interfaces/canton-data-standard-datapoint-v1` | `canton-data-standard-datapoint-v1` | The `DatapointProvider` interface, module `DataStandard.DataPointV1`: the `DatapointProvider_Decode` choice, its `EncodedDatapoint` and `ExtraArgs` arguments, and the `DatapointView` it returns. |
| `interfaces/canton-data-standard-codecs` | `canton-data-standard-codecs` | A utility library, not part of the standard: nothing in it is normative, and a distributor may use it, fork it or ignore it. It holds the payload helpers (`ToDataValue`/`FromDataValue`, `insertField`, `lookupField`, `emptyMetadata`) in `DataStandard.Codecs.Values`, the `Quote` record with its `Values` codec, and the signature scheme the reference pull provider uses: the structural hash, the signed envelope (`v3-datapoint-hash`, and `v2-datapoint-hash`), its encoding as an `EncodedDatapoint` payload and `verifyDataPoint`. No interface package depends on it. Only `verifyDataPoint` touches the alpha crypto builtins; hashing uses the stable `DA.Text.sha256`. |

Those two interface packages are the standard. Everything else in the
repository is reference material.

`examples/` holds the reference implementations: a push producer
(`datapoint-producer`), a pull producer that holds a key and verifies through
the codecs library (`signed-datapoint-producer`), and one consumer
(`datapoint-consumer`) whose single choice reads either and which depends on
the two interface packages only. `quote-*` shows the same interface read
through the quote codec, and `switching-*` is a distributor-switching
demonstration in which one consumer reads two structurally different
distributors unchanged. No consumer there depends on a distributor's package.

`tests/` covers the interface on the push path and is token-free and
crypto-free, so its DAR also runs against a live Canton ledger. The interface
implementations its scripts exercise are in `tests-fixtures/`, a package of its
own: a package that defines templates and also depends on `daml-script` would
carry `daml-script` onto every participant it is uploaded to. `tests-codecs/`
holds the golden vectors that pin the codecs library's structural hash and
builds without the alpha crypto flag. `tests-crypto/` covers the pull path
through the interface, including signatures produced entirely outside Daml, and
runs in-memory only.

The built interface and codecs DARs are committed under `dars/` so they can be
taken straight from the repository; CI proves on every run that they match a
from-source rebuild (`make dars-check`, a package-id comparison). Tagged
releases attach the same files to a GitHub Release.

## Build and test

Requirements: [dpm](https://docs.digitalasset.com/) (the Daml Package Manager)
and a JDK (17+). The packages pin Daml SDK `3.4.11` (`dpm install 3.4.11`).

```bash
make build          # dpm build --all
make test           # run the Daml Script test suites
make validate       # validate the built interface DARs
make lint           # dlint over the Daml sources
make headers-check  # check every Daml file carries the license header
make dars           # refresh the committed DARs in dars/ from a local build
make dars-check     # prove the committed DARs match a from-source rebuild
make clean          # remove build artifacts
make ci             # headers-check, build, validate, test and dars-check
```

## Guides

- [Producer guide](docs/producer-guide.md): implement `DatapointProvider` on
  your own template, and distribute by push or by off-ledger signing.
- [Consumer guide](docs/consumer-guide.md): read a data point through the
  interface, the same way whether it was pushed or pulled.

## Versioning policy

1. The interface version is in the package and module name (`...-datapoint-v1`,
   `DataStandard.DataPointV1`). A breaking change is a new `-v2` package, and
   that is the only ecosystem-wide migration point: `v1` stays available. The
   types package follows the same rule (`...-types-v1`,
   `DataStandard.TypesV1`): it is never smart-contract-upgraded, because the
   interface views are built from its types.
2. The payload schema version is a field on the view (`schemaVersion`, semantic
   versioning). It describes one feed's `values` content and evolves per
   distributor. `quote-1` is the one schema the standard itself names.
3. `metadata` on every data point carries additive evolution: new annotations
   go in as DNS-prefixed entries instead of view-shape changes, and
   `extraArgs` on the read choice does the same for its arguments.
4. The codecs package has no `-v1` suffix, because any two versions of a
   utility package are upgrade-compatible; fixes ship as ordinary version
   bumps. Each codecs version still has its own package id, so the
   `ToDataValue` and `FromDataValue` classes differ between versions: every
   package in one build takes the same codecs version.
5. How a distributor signs is not versioned by the standard. A distributor
   changes its scheme by upgrading its own package, and consumers are
   unaffected as long as the choice still returns the view. The codecs
   library's own scheme is identified by a codec id (`v3-datapoint-hash`),
   which is also the domain-separation tag inside the signed hash's input.

## License

[Apache-2.0](LICENSE)

- **Linux client: `serde_json` 1.0.157 for RUSTSEC-2026-0649, -0650 and
  -0659.** `serde_json` 1.0.151 could let a `RawValue` deserialized from a
  `Map` hold more than one JSON value, could overflow the stack on crafted
  input naming its private `RawValue` token, and could produce a non-UTF-8
  error message for a bool-keyed map. The workspace builds `serde_json`
  without its `raw_value` feature and deserializes no bool-keyed map, and
  the fix needs no API change, so this is a lockfile bump (`linux/Cargo.lock`: `serde_json` 1.0.151 to 1.0.157, and
  `serde`, `serde_core` and `serde_derive` 1.0.229 to 1.0.230, off a yanked
  release) and no source change. The advisories had turned the `cargo deny`
  step of the Linux gate red for any pull request that runs it.

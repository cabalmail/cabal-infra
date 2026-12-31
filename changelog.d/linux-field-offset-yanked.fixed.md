- **Linux client: `field-offset` off a yanked release.** crates.io yanked
  `field-offset` 0.3.6 (and the rest of 0.3.2 through 0.3.7 with it), which
  turned the `cargo deny` step of the Linux gate red for any pull request
  that runs it. 0.3.8 makes `FieldOffset` invariant in both of its types,
  closing a hole that let safe code change a reference's lifetime. The
  client reaches the crate only through `gtk4`, so this is a lockfile bump
  (`linux/Cargo.lock`: 0.3.6 to 0.3.8) and no source change.

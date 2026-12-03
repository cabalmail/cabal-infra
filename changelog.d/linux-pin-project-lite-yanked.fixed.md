- **Linux client: `pin-project-lite` off a yanked release.** crates.io
  yanked `pin-project-lite` 0.2.17 (and 0.2.16 and 0.2.18 with it), which
  turned the `cargo deny` step of the Linux gate red for any pull request
  that runs it. The client reaches the crate only through `tokio` and the
  HTTP stack, so this is a lockfile bump (`linux/Cargo.lock`: 0.2.17 to
  0.2.19) and no source change.
